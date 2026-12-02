package io.github.kailian5922.agy_go.phone

import android.annotation.SuppressLint
import android.content.Context
import android.os.SystemClock
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.Executors

/**
 * Flutter PlatformView factory (`agy/virtual_display_view`) adapted from iamr0s/Ruto-GLM's
 * live virtual display preview: binds a native hardware [SurfaceView] directly to the Shizuku
 * VirtualDisplay via [ShizukuPhoneBridge.setDisplaySurface] and forwards user touch gestures
 * cleanly onto that background virtual display.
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
) : PlatformView, SurfaceHolder.Callback {

    private val touchExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "agy-vdisplay-touch").apply { isDaemon = true }
    }

    @Volatile private var gestureDownTime: Long = 0L

    private val surfaceView = SurfaceView(context).apply {
        holder.addCallback(this@VirtualDisplayPlatformView)
        setOnTouchListener { view, event ->
            handleTouch(view, event)
            true
        }
    }

    private fun handleTouch(view: View, event: MotionEvent) {
        if (displayId <= 0 || view.width <= 0 || view.height <= 0) return
        val action = event.actionMasked
        if (action != MotionEvent.ACTION_DOWN &&
            action != MotionEvent.ACTION_MOVE &&
            action != MotionEvent.ACTION_UP &&
            action != MotionEvent.ACTION_CANCEL
        ) {
            return
        }
        val scaledX = (event.x / view.width.toFloat()).coerceIn(0f, 1f) * logicalWidth.toFloat()
        val scaledY = (event.y / view.height.toFloat()).coerceIn(0f, 1f) * logicalHeight.toFloat()
        if (action == MotionEvent.ACTION_DOWN) {
            gestureDownTime = SystemClock.uptimeMillis()
        }
        val downTime = gestureDownTime
        touchExecutor.execute {
            bridge.injectTouchMotion(scaledX, scaledY, action, downTime, displayId)
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        if (displayId <= 0) return
        val surface = holder.surface
        touchExecutor.execute {
            bridge.setDisplaySurface(displayId, surface)
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (displayId <= 0) return
        val surface = holder.surface
        touchExecutor.execute {
            bridge.setDisplaySurface(displayId, surface)
        }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        if (displayId <= 0) return
        touchExecutor.execute {
            bridge.setDisplaySurface(displayId, null)
        }
    }

    override fun getView(): View = surfaceView

    override fun dispose() {
        surfaceView.holder.removeCallback(this)
        if (displayId > 0) {
            touchExecutor.execute {
                bridge.setDisplaySurface(displayId, null)
            }
        }
        touchExecutor.shutdown()
    }
}
