package io.github.kailian5922.agy_go.phone

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.os.SystemClock
import android.view.MotionEvent
import android.view.Surface
import android.view.TextureView
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.abs

/**
 * Flutter PlatformView factory (`agy/virtual_display_view`) adapted from iamr0s/Ruto-GLM's
 * live virtual display preview (`MultiTaskPreviewScreen.kt`):
 *
 * Uses a hardware-accelerated [TextureView] with an explicit `setDefaultBufferSize(logicalWidth,
 * logicalHeight)` and an aspect-preserving center-fit [Matrix] so the entire virtual screen
 * renders completely without right/bottom cropping regardless of the preview container bounds,
 * and maps touch events 1:1 from the fitted content rect onto the virtual display coordinates.
 */
class VirtualDisplayViewFactory(
    private val bridgeProvider: () -> ShizukuPhoneBridge,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        val displayId = (params?.get("displayId") as? Number)?.toInt() ?: -1
        val width = (params?.get("width") as? Number)?.toInt() ?: 1080
        val height = (params?.get("height") as? Number)?.toInt() ?: 2400
        return VirtualDisplayPlatformView(
            context = context,
            bridge = bridgeProvider(),
            displayId = displayId,
            logicalWidth = width.coerceAtLeast(1),
            logicalHeight = height.coerceAtLeast(1),
        )
    }

    companion object {
        const val VIEW_TYPE = "agy/virtual_display_view"
    }
}

@SuppressLint("ClickableViewAccessibility")
private class VirtualDisplayPlatformView(
    context: Context,
    private val bridge: ShizukuPhoneBridge,
    private val displayId: Int,
    private val logicalWidth: Int,
    private val logicalHeight: Int,
) : PlatformView, TextureView.SurfaceTextureListener {

    private val touchExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "agy-vdisplay-touch").apply { isDaemon = true }
    }

    @Volatile private var disposed: Boolean = false
    @Volatile private var gestureDownTime: Long = 0L
    @Volatile private var boundSurface: Surface? = null
    @Volatile private var contentLeft: Float = 0f
    @Volatile private var contentTop: Float = 0f
    @Volatile private var contentWidth: Float = 0f
    @Volatile private var contentHeight: Float = 0f

    private val textureView = TextureView(context).apply {
        isOpaque = true
        surfaceTextureListener = this@VirtualDisplayPlatformView
        setOnTouchListener { view, event ->
            if (disposed) return@setOnTouchListener false
            view.parent?.requestDisallowInterceptTouchEvent(true)
            handleTouch(view, event)
            true
        }
    }

    private fun runOnTouchExecutor(task: () -> Unit): Boolean {
        if (touchExecutor.isShutdown) return false
        return try {
            touchExecutor.execute(task)
            true
        } catch (_: RejectedExecutionException) {
            false
        }
    }

    private fun updateTransformMatrix(viewW: Int, viewH: Int) {
        if (viewW <= 0 || viewH <= 0) return
        val vw = viewW.toFloat()
        val vh = viewH.toFloat()
        val lw = logicalWidth.toFloat()
        val lh = logicalHeight.toFloat()
        val viewAspect = vw / vh
        val bufferAspect = lw / lh
        if (abs(viewAspect - bufferAspect) < 0.002f) {
            contentLeft = 0f
            contentTop = 0f
            contentWidth = vw
            contentHeight = vh
            textureView.setTransform(null)
            return
        }
        val fitScale = minOf(vw / lw, vh / lh)
        val drawW = lw * fitScale
        val drawH = lh * fitScale
        val dx = (vw - drawW) / 2f
        val dy = (vh - drawH) / 2f
        contentLeft = dx
        contentTop = dy
        contentWidth = drawW
        contentHeight = drawH
        val matrix = Matrix().apply {
            setScale(drawW / vw, drawH / vh)
            postTranslate(dx, dy)
        }
        textureView.setTransform(matrix)
    }

    private fun handleTouch(view: View, event: MotionEvent) {
        if (disposed || displayId <= 0 || view.width <= 0 || view.height <= 0) return
        val action = event.actionMasked
        if (action != MotionEvent.ACTION_DOWN &&
            action != MotionEvent.ACTION_MOVE &&
            action != MotionEvent.ACTION_UP &&
            action != MotionEvent.ACTION_CANCEL
        ) {
            return
        }
        val cw = if (contentWidth > 1f) contentWidth else view.width.toFloat()
        val ch = if (contentHeight > 1f) contentHeight else view.height.toFloat()
        val nx = ((event.x - contentLeft) / cw).coerceIn(0f, 1f)
        val ny = ((event.y - contentTop) / ch).coerceIn(0f, 1f)
        val scaledX = nx * logicalWidth.toFloat()
        val scaledY = ny * logicalHeight.toFloat()
        if (action == MotionEvent.ACTION_DOWN) {
            gestureDownTime = SystemClock.uptimeMillis()
        }
        val downTime = gestureDownTime
        runOnTouchExecutor {
            if (!disposed) {
                bridge.injectTouchMotion(scaledX, scaledY, action, downTime, displayId)
            }
        }
    }

    override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
        if (disposed) return
        st.setDefaultBufferSize(logicalWidth, logicalHeight)
        updateTransformMatrix(width, height)
        if (displayId <= 0) return
        val surface = Surface(st)
        val old = boundSurface
        boundSurface = surface
        val scheduled = runOnTouchExecutor {
            if (!disposed) {
                bridge.setDisplaySurface(displayId, surface)
            } else {
                try {
                    surface.release()
                } catch (_: Throwable) {}
            }
            try {
                old?.release()
            } catch (_: Throwable) {}
        }
        if (!scheduled) {
            boundSurface = null
            runCatching { surface.release() }
            runCatching { old?.release() }
        }
    }

    override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, width: Int, height: Int) {
        if (disposed) return
        // Android's TextureView resets the SurfaceTexture buffer size on layout changes;
        // re-assert the full logical virtual display resolution so frames never crop.
        st.setDefaultBufferSize(logicalWidth, logicalHeight)
        updateTransformMatrix(width, height)
    }

    override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean {
        val old = boundSurface
        boundSurface = null
        if (displayId > 0 && old != null) {
            val scheduled = runOnTouchExecutor {
                bridge.setDisplaySurface(displayId, null)
                try {
                    old.release()
                } catch (_: Throwable) {}
                try {
                    st.release()
                } catch (_: Throwable) {}
            }
            if (scheduled) {
                // We release the SurfaceTexture ourselves after VirtualDisplay detaches it.
                return false
            }
        }
        try {
            old?.release()
        } catch (_: Throwable) {}
        return true
    }

    override fun onSurfaceTextureUpdated(st: SurfaceTexture) {
        if (!disposed) {
            st.setDefaultBufferSize(logicalWidth, logicalHeight)
        }
    }

    override fun getView(): View = textureView

    override fun dispose() {
        disposed = true
        textureView.setOnTouchListener(null)
        textureView.surfaceTextureListener = null
        val old = boundSurface
        boundSurface = null
        if (displayId > 0 && old != null) {
            val scheduled = runOnTouchExecutor {
                bridge.setDisplaySurface(displayId, null)
                try {
                    old.release()
                } catch (_: Throwable) {}
            }
            if (!scheduled) {
                runCatching { old.release() }
            }
        } else {
            runCatching { old?.release() }
        }
        touchExecutor.shutdown()
    }
}
