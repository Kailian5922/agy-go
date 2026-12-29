package io.github.kailian5922.agy_go.pet

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.view.Display
import android.view.Gravity
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.animation.OvershootInterpolator
import android.view.inputmethod.InputMethodManager
import io.github.kailian5922.agy_go.MainActivity
import io.github.kailian5922.agy_go.i18n.AppLocale
import io.github.kailian5922.agy_go.phone.AgyAccessibilityService
import io.github.kailian5922.agy_go.phone.PhoneController
import io.github.kailian5922.agy_go.system.HapticMotorPolicy
import java.lang.ref.WeakReference
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * out-of-app floating 极其喵 pixel-art pet + floating input bar ("问一句")
 * + inline approval/reply bubbles rendered over other apps via `TYPE_APPLICATION_OVERLAY`
 * (or `TYPE_ACCESSIBILITY_OVERLAY` when Phone Control Accessibility Service is already active,
 * requiring zero extra overlay permission).
 *
 * - Single tap pet: opens [FloatingAskBarView] right above the current app with soft keyboard focus.
 * - Long press pet: opens [FloatingMenuView] (问一句 / 打开 AGY Go / 紧急停止 / 隐藏悬浮球).
 * - Drag pet: lifts 极其喵 (`drag` mood), glides smoothly to left/right edge on release,
 *   and cleanly resumes the live underlying agent mood via [PetOverlayMoodMachine].
 * - Auto-hides while AGY Go is in foreground when `onlyOutsideApp` is enabled (default).
 */
class PetOverlayService : Service() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val moodMachine = PetOverlayMoodMachine(clockMs = { SystemClock.uptimeMillis() })
    private var lastFrameTickMs: Long = 0L

    private var hostContext: Context? = null
    private var hostWindowType: Int = WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
    private var hostA11yRef: WeakReference<AgyAccessibilityService>? = null
    private var windowManager: WindowManager? = null

    private var petView: StarlingOverlayView? = null
    private var petParams: WindowManager.LayoutParams? = null

    private var askView: FloatingAskBarView? = null
    private var askParams: WindowManager.LayoutParams? = null
    private var askRestY: Int = 0
    private var askFresh: Boolean = false
    private var askSessionId: String? = null
    private var askCurrentLine: String? = null
    private var askFreshLine: String = ""
    private var askRequestSeq: Long = 0L
    private var askDismissedAtMs: Long = 0L

    private var menuView: FloatingMenuView? = null
    private var bubbleView: FloatingBubbleView? = null
    private var dismissTargetView: DismissTargetView? = null
    private var activeBubbleKey: String? = null
    private var bubbleAutoDismiss: Runnable? = null

    private var dockedRight: Boolean = PetOverlayMoodMachine.DEFAULT_DOCK_RIGHT
    private var dockYFraction: Float = PetOverlayMoodMachine.DEFAULT_DOCK_Y_FRACTION
    private var isPeekingEdge: Boolean = false
    private var askDraft: String = ""
    private var longPressRunnable: Runnable? = null
    private var glideRunnable: Runnable? = null
    private var screenInteractive: Boolean = true
    private var powerSaveMode: Boolean = false
    private var screenReceiverRegistered: Boolean = false
    private var destroying: Boolean = false

    private val saveDraftRunnable = Runnable {
        getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(K_ASK_DRAFT, askDraft)
            .apply()
    }

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    screenInteractive = false
                    updateTickerState()
                }
                Intent.ACTION_SCREEN_ON -> {
                    screenInteractive = true
                    updateTickerState()
                }
                PowerManager.ACTION_POWER_SAVE_MODE_CHANGED -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                    powerSaveMode = pm?.isPowerSaveMode == true
                    updateTickerState()
                }
            }
        }
    }

    private val a11yListener: () -> Unit = {
        mainHandler.post {
            if (!destroying) {
                syncVisibility()
                notifyStatusChanged()
            }
        }
    }

    private fun hasActiveNoticeWindow(): Boolean =
        askView != null || menuView != null || bubbleView != null || pendingApprovalCount > 0

    private fun syncIdleDimAlpha(view: StarlingOverlayView?): Boolean {
        val activeNotice = hasActiveNoticeWindow()
        val dimmed = moodMachine.shouldDimIdle(hasActiveNotice = activeNotice)
        val targetAlpha = if (dimmed) PetOverlayMoodMachine.IDLE_DIM_ALPHA else 1.0f
        if (view != null && view.alpha != targetAlpha) {
            view.alpha = targetAlpha
        }
        val wantPeek = moodMachine.shouldPeekEdge(hasActiveNotice = activeNotice)
        if (wantPeek != isPeekingEdge) {
            isPeekingEdge = wantPeek
            applyPeekPositionIfDocked(wantPeek)
        }
        return dimmed
    }

    private fun applyPeekPositionIfDocked(peeking: Boolean) {
        val ctx = hostContext ?: return
        val view = petView ?: return
        val lp = petParams ?: return
        if (moodMachine.isDragging || moodMachine.isGlidingToEdge) return
        val density = ctx.resources.displayMetrics.density
        val sizePx = lp.width.coerceAtLeast((48 * density).roundToInt())
        val margin = (8 * density).toInt()
        val (screenW, _) = screenSize(ctx)
        val targetX = PetOverlayMoodMachine.dockedX(
            screenWidth = screenW,
            petSizePx = sizePx,
            marginPx = margin,
            dockedRight = dockedRight,
            peeking = peeking,
        )
        if (lp.x != targetX) {
            lp.x = targetX
            safeUpdateView(view, lp)
        }
    }

    private val ticker = object : Runnable {
        override fun run() {
            if (!shouldTickAnimation()) return
            val now = SystemClock.uptimeMillis()
            val dtMs = if (lastFrameTickMs == 0L) 32L else (now - lastFrameTickMs).coerceIn(1L, 400L)
            lastFrameTickMs = now
            val effective = moodMachine.effectiveMood()
            val view = petView
            val dimmed = syncIdleDimAlpha(view)
            if (view != null) {
                view.applyMoodState(effective, moodMachine.isPrism)
                // Keep subtle idle motion alive while dimmed instead of freezing stiff (DSH Go v2.0.0).
                view.advanceClock(dtMs)
            }
            val nextDelay = if (dimmed) {
                PetOverlayMoodMachine.DIMMED_IDLE_FRAME_MS
            } else {
                computeNextFrameDelayMs(effective, view)
            }
            mainHandler.postDelayed(this, nextDelay)
        }
    }

    private fun computeNextFrameDelayMs(mood: OverlayMood, view: StarlingOverlayView?): Long {
        if (moodMachine.isPrism || view?.hasFastTransientFx() == true) {
            return 40L
        }
        return mood.frameMs.coerceIn(80L, 260L)
    }

    private fun shouldTickAnimation(): Boolean {
        return !destroying && petView != null && screenInteractive && !powerSaveMode
    }

    private fun updateTickerState() {
        mainHandler.removeCallbacks(ticker)
        val effective = moodMachine.effectiveMood()
        val view = petView
        view?.applyMoodState(effective, moodMachine.isPrism)
        syncIdleDimAlpha(view)
        if (shouldTickAnimation()) {
            lastFrameTickMs = SystemClock.uptimeMillis()
            mainHandler.post(ticker)
        } else {
            lastFrameTickMs = 0L
            view?.invalidate()
        }
    }

    private fun cancelEdgeGlide() {
        glideRunnable?.let { mainHandler.removeCallbacks(it) }
        glideRunnable = null
    }

    private fun startEdgeGlide(
        view: StarlingOverlayView,
        lp: WindowManager.LayoutParams,
        targetX: Int,
        targetY: Int,
    ) {
        cancelEdgeGlide()
        val startX = lp.x
        val startY = lp.y
        if (abs(targetX - startX) <= 2 && abs(targetY - startY) <= 2) {
            lp.x = targetX
            lp.y = targetY
            safeUpdateView(view, lp)
            val resumed = moodMachine.finishGlide()
            view.triggerLandingSquash()
            view.applyMoodState(resumed, moodMachine.isPrism)
            updateTickerState()
            repositionSubWindows()
            return
        }

        val startMs = SystemClock.uptimeMillis()
        val durationMs = PetOverlayMoodMachine.GLIDE_DURATION_MS
        val step = object : Runnable {
            override fun run() {
                if (destroying || petView !== view || petParams !== lp) {
                    glideRunnable = null
                    return
                }
                val elapsed = (SystemClock.uptimeMillis() - startMs).coerceAtLeast(0L)
                val frac = (elapsed.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
                lp.x = PetOverlayMoodMachine.interpolateCoord(startX, targetX, frac)
                lp.y = PetOverlayMoodMachine.interpolateCoord(startY, targetY, frac)
                safeUpdateView(view, lp)
                if (frac < 1f) {
                    mainHandler.postDelayed(this, 16L)
                } else {
                    glideRunnable = null
                    val resumed = moodMachine.finishGlide()
                    view.triggerLandingSquash()
                    view.applyMoodState(resumed, moodMachine.isPrism)
                    updateTickerState()
                    repositionSubWindows()
                }
            }
        }
        glideRunnable = step
        mainHandler.post(step)
    }

    private fun syncOrbSizeIfNeeded() {
        val ctx = hostContext ?: return
        val view = petView ?: return
        val lp = petParams ?: return
        val density = ctx.resources.displayMetrics.density
        val targetPx = (moodMachine.sizeDp * density).roundToInt().coerceAtLeast((48 * density).roundToInt())
        if (lp.width == targetPx && lp.height == targetPx) return
        val margin = (8 * density).toInt()
        val (screenW, screenH) = screenSize(ctx)
        lp.width = targetPx
        lp.height = targetPx
        if (!moodMachine.isDragging && !moodMachine.isGlidingToEdge) {
            lp.x = if (dockedRight) screenW - targetPx - margin else margin
            lp.y = (screenH * dockYFraction).toInt()
                .coerceIn(margin * 4, (screenH - targetPx - margin * 6).coerceAtLeast(margin * 4))
        }
        safeUpdateView(view, lp)
        repositionSubWindows()
    }

    private fun screenSize(ctx: Context): Pair<Int, Int> {
        val wm = windowManager ?: ctx.getSystemService(WINDOW_SERVICE) as? WindowManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && wm != null) {
            try {
                val bounds = wm.currentWindowMetrics.bounds
                if (bounds.width() > 0 && bounds.height() > 0) {
                    return bounds.width() to bounds.height()
                }
            } catch (_: Throwable) {}
        }
        val dm = ctx.resources.displayMetrics
        return dm.widthPixels to dm.heightPixels
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        AppLocale.syncFromPrefs(this)
        askFreshLine = AppLocale.tr("新对话", "New chat", this)
        activeInstance = this
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        dockedRight = prefs.getBoolean(K_DOCK_RIGHT, PetOverlayMoodMachine.DEFAULT_DOCK_RIGHT)
        dockYFraction = prefs.getFloat(K_DOCK_Y, PetOverlayMoodMachine.DEFAULT_DOCK_Y_FRACTION).coerceIn(0.12f, 0.84f)
        askDraft = prefs.getString(K_ASK_DRAFT, "").orEmpty()
        moodMachine.updateBaseMood(currentMood)
        moodMachine.updateAppearance(isPrism = currentIsPrism, sizeDp = currentSizeDp)
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
        screenInteractive = pm?.isInteractive != false
        powerSaveMode = pm?.isPowerSaveMode == true
        try {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                registerReceiver(screenReceiver, filter)
            }
            screenReceiverRegistered = true
        } catch (_: Throwable) {}
        AgyAccessibilityService.addStateListener(a11yListener)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        cancelEdgeGlide()
        moodMachine.cancelTransient()
        val ctx = hostContext ?: return
        val view = petView ?: return
        val lp = petParams ?: return
        val density = ctx.resources.displayMetrics.density
        val sizePx = (moodMachine.sizeDp * density).roundToInt().coerceAtLeast((48 * density).roundToInt())
        val margin = (8 * density).toInt()
        val (screenW, screenH) = screenSize(ctx)
        lp.width = sizePx
        lp.height = sizePx
        lp.x = if (dockedRight) screenW - sizePx - margin else margin
        lp.y = (screenH * dockYFraction).toInt()
            .coerceIn(margin * 4, (screenH - sizePx - margin * 6).coerceAtLeast(margin * 4))
        safeUpdateView(view, lp)
        updateTickerState()
        repositionSubWindows()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            if (!enabled) {
                stopSelf()
                return START_NOT_STICKY
            }
            syncVisibility()
            return START_NOT_STICKY
        }
        when (intent.action) {
            ACTION_HIDE -> {
                enabled = false
                removeAllWindows()
                notifyStatusChanged()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_SYNC -> {
                syncVisibility()
                return START_NOT_STICKY
            }
            ACTION_OPEN_ASK -> {
                syncVisibility()
                mainHandler.post {
                    if (!destroying) openAskBar(fresh = intent.getBooleanExtra(EXTRA_FRESH, false))
                }
                return START_NOT_STICKY
            }
        }
        val mood = intent.getStringExtra(EXTRA_MOOD)
        if (mood != null) {
            currentMood = mood
            moodMachine.updateBaseMood(mood)
        }
        if (intent.hasExtra(EXTRA_IS_PRISM)) {
            currentIsPrism = intent.getBooleanExtra(EXTRA_IS_PRISM, false)
            moodMachine.updateAppearance(isPrism = currentIsPrism)
        }
        if (intent.hasExtra(EXTRA_SIZE_DP)) {
            val dp = intent.getIntExtra(EXTRA_SIZE_DP, PetOverlayMoodMachine.DEFAULT_SIZE_DP)
                .coerceIn(PetOverlayMoodMachine.MIN_SIZE_DP, PetOverlayMoodMachine.MAX_SIZE_DP)
            currentSizeDp = dp
            moodMachine.updateAppearance(sizeDp = dp)
        }
        enabled = true
        syncVisibility()
        syncOrbSizeIfNeeded()
        updateTickerState()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        destroying = true
        if (screenReceiverRegistered) {
            try {
                unregisterReceiver(screenReceiver)
            } catch (_: Throwable) {}
            screenReceiverRegistered = false
        }
        AgyAccessibilityService.removeStateListener(a11yListener)
        mainHandler.removeCallbacksAndMessages(null)
        removeAllWindows(immediate = true)
        hostContext = null
        hostA11yRef = null
        windowManager = null
        if (activeInstance === this) activeInstance = null
        isShowing = false
        notifyStatusChanged()
        super.onDestroy()
    }

    private fun shouldDisplayNow(): Boolean {
        if (!enabled) return false
        if (onlyOutsideApp && appInForeground) return false
        return resolveOverlayHost() != null
    }

    private fun resolveOverlayHost(): Pair<Context, Int>? {
        if (Settings.canDrawOverlays(this)) {
            val ctx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                try {
                    val dm = getSystemService(DisplayManager::class.java)
                    val display = dm?.getDisplay(Display.DEFAULT_DISPLAY)
                    if (display != null) {
                        createDisplayContext(display)
                            .createWindowContext(WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, null)
                    } else {
                        this
                    }
                } catch (_: Throwable) {
                    this
                }
            } else {
                this
            }
            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }
            return ctx to type
        }
        val a11y = AgyAccessibilityService.instance
        if (a11y != null) {
            return a11y.overlayWindowContext() to WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY
        }
        return null
    }

    private fun syncVisibility() {
        val want = shouldDisplayNow()
        if (!want) {
            removeAllWindows()
            isShowing = false
            notifyStatusChanged()
            return
        }
        val resolved = resolveOverlayHost() ?: run {
            removeAllWindows()
            isShowing = false
            notifyStatusChanged()
            return
        }
        val a11yHostChanged = hostWindowType == WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY &&
            hostA11yRef?.get() !== AgyAccessibilityService.instance
        if (petView != null && (hostWindowType != resolved.second || a11yHostChanged)) {
            removeAllWindows(immediate = true)
        }
        if (petView == null) {
            attachOrb(resolved.first, resolved.second)
        } else {
            moodMachine.updateBaseMood(currentMood)
            moodMachine.updateAppearance(isPrism = currentIsPrism, sizeDp = currentSizeDp)
            syncOrbSizeIfNeeded()
            petView?.applyMoodState(moodMachine.effectiveMood(), moodMachine.isPrism)
            petView?.setBadgeCount(pendingApprovalCount)
            updateTickerState()
        }
        syncBubbleIfNeeded()
        notifyStatusChanged()
    }

    private fun attachOrb(ctx: Context, winType: Int) {
        val wm = ctx.getSystemService(WINDOW_SERVICE) as? WindowManager ?: return
        hostContext = ctx
        hostWindowType = winType
        hostA11yRef = if (winType == WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY) {
            AgyAccessibilityService.instance?.let(::WeakReference)
        } else {
            null
        }
        windowManager = wm

        moodMachine.updateBaseMood(currentMood)
        moodMachine.updateAppearance(isPrism = currentIsPrism, sizeDp = currentSizeDp)

        val density = ctx.resources.displayMetrics.density
        val sizePx = (moodMachine.sizeDp * density).roundToInt().coerceAtLeast((48 * density).roundToInt())
        val (screenW, screenH) = screenSize(ctx)
        val margin = (8 * density).toInt()
        val touchSlop = ViewConfiguration.get(ctx).scaledTouchSlop.coerceAtLeast((6 * density).toInt())

        val lp = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            winType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = if (dockedRight) screenW - sizePx - margin else margin
            y = (screenH * dockYFraction).toInt().coerceIn(margin * 4, (screenH - sizePx - margin * 6).coerceAtLeast(margin * 4))
        }
        petParams = lp

        val view = StarlingOverlayView(ctx).apply {
            applyMoodState(moodMachine.effectiveMood(), moodMachine.isPrism)
            setBadgeCount(pendingApprovalCount)
        }

        var startX = 0
        var startY = 0
        var touchX = 0f
        var touchY = 0f
        var moved = false
        var longPressed = false
        var overDismiss = false
        var velocityTracker: VelocityTracker? = null
        val dismissSizePx = (52 * density).roundToInt()
        val dismissBottomGapPx = (48 * density).roundToInt()
        val dismissHitRadiusPx = (46 * density).roundToInt()
        val lpRunnable = Runnable {
            if (!moved && !destroying) {
                longPressed = true
                moodMachine.recordUserInteraction()
                updateTickerState()
                openQuickMenu()
            }
        }
        longPressRunnable = lpRunnable

        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    cancelEdgeGlide()
                    if (moodMachine.isGlidingToEdge) {
                        moodMachine.finishGlide()
                    }
                    moodMachine.recordUserInteraction()
                    updateTickerState()
                    velocityTracker?.recycle()
                    velocityTracker = VelocityTracker.obtain().apply { addMovement(event) }
                    startX = lp.x
                    startY = lp.y
                    touchX = event.rawX
                    touchY = event.rawY
                    moved = false
                    longPressed = false
                    overDismiss = false
                    mainHandler.postDelayed(lpRunnable, 430L)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    velocityTracker?.addMovement(event)
                    val dx = (event.rawX - touchX).toInt()
                    val dy = (event.rawY - touchY).toInt()
                    if (abs(dx) > touchSlop || abs(dy) > touchSlop) {
                        if (!moved) {
                            moved = true
                            mainHandler.removeCallbacks(lpRunnable)
                            dismissMenu()
                            val dragMood = moodMachine.beginDrag()
                            view.applyMoodState(dragMood, moodMachine.isPrism)
                            showDismissTarget(ctx, dismissSizePx, dismissBottomGapPx)
                            updateTickerState()
                        }
                    }
                    if (moved) {
                        val (curScreenW, curScreenH) = screenSize(ctx)
                        val curSizePx = lp.width.coerceAtLeast((48 * density).roundToInt())
                        lp.x = (startX + dx).coerceIn(0, (curScreenW - curSizePx).coerceAtLeast(0))
                        lp.y = (startY + dy).coerceIn(0, (curScreenH - curSizePx).coerceAtLeast(0))
                        safeUpdateView(view, lp)
                        val (cx, cy) = PetOverlayMoodMachine.dismissTargetCenter(
                            screenWidth = curScreenW,
                            screenHeight = curScreenH,
                            targetSizePx = dismissSizePx,
                            bottomGapPx = dismissBottomGapPx,
                        )
                        val nextOver = PetOverlayMoodMachine.isOverDismissTarget(
                            petX = lp.x,
                            petY = lp.y,
                            petW = curSizePx,
                            petH = curSizePx,
                            targetCenterX = cx,
                            targetCenterY = cy,
                            hitRadiusPx = dismissHitRadiusPx,
                        )
                        if (nextOver != overDismiss) {
                            overDismiss = nextOver
                            dismissTargetView?.setHighlighted(nextOver)
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    mainHandler.removeCallbacks(lpRunnable)
                    val velocityX = velocityTracker?.let { vt ->
                        vt.addMovement(event)
                        vt.computeCurrentVelocity(1000)
                        vt.xVelocity
                    } ?: 0f
                    velocityTracker?.recycle()
                    velocityTracker = null
                    hideDismissTarget()
                    val curSizePx = lp.width.coerceAtLeast((48 * density).roundToInt())
                    if (moved && overDismiss && event.actionMasked == MotionEvent.ACTION_UP) {
                        // Dropped onto bottom-center 「×」 target: hide cleanly.
                        enabled = false
                        removeAllWindows()
                        callDart("overlayHiddenByUser", null) { _ -> }
                        notifyStatusChanged()
                        stopSelf()
                    } else if (moved) {
                        val (curScreenW, curScreenH) = screenSize(ctx)
                        dockedRight = PetOverlayMoodMachine.resolveDockSide(
                            x = lp.x,
                            width = curSizePx,
                            screenWidth = curScreenW,
                            velocityX = if (event.actionMasked == MotionEvent.ACTION_UP) velocityX else 0f,
                        )
                        val targetX = if (dockedRight) curScreenW - curSizePx - margin else margin
                        val targetY = lp.y.coerceIn(
                            margin * 4,
                            (curScreenH - curSizePx - margin * 6).coerceAtLeast(margin * 4),
                        )
                        dockYFraction = (targetY.toFloat() / curScreenH.coerceAtLeast(1)).coerceIn(0.12f, 0.84f)
                        getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                            .edit()
                            .putBoolean(K_DOCK_RIGHT, dockedRight)
                            .putFloat(K_DOCK_Y, dockYFraction)
                            .apply()
                        val glideMood = moodMachine.endDrag(glidingToEdge = true)
                        view.applyMoodState(glideMood, moodMachine.isPrism)
                        startEdgeGlide(view, lp, targetX, targetY)
                    } else if (event.actionMasked == MotionEvent.ACTION_CANCEL) {
                        val restored = moodMachine.cancelTransient()
                        view.applyMoodState(restored, moodMachine.isPrism)
                        updateTickerState()
                    } else if (!longPressed && event.actionMasked == MotionEvent.ACTION_UP) {
                        moodMachine.recordUserInteraction()
                        updateTickerState()
                        if (askView != null) {
                            dismissAskBar()
                        } else if (SystemClock.uptimeMillis() - askDismissedAtMs >= 250L) {
                            openAskBar(fresh = false)
                        }
                    }
                    true
                }
                else -> false
            }
        }

        try {
            wm.addView(view, lp)
            petView = view
            isShowing = true
            updateTickerState()
        } catch (_: Throwable) {
            petView = null
            petParams = null
            isShowing = false
        }
    }

    // ---- Floating Ask Bar ("问一句") ------------------------------------------------------------

    private fun openAskBar(fresh: Boolean) {
        val ctx = hostContext ?: return
        val wm = windowManager ?: return
        val orb = petParams ?: return
        dismissMenu()
        dismissBubble()
        dismissAskBar(recordDismiss = false)

        askFresh = fresh
        askSessionId = null
        askCurrentLine = null
        askFreshLine = AppLocale.tr("新对话 · AGY Go", "New chat · AGY Go", this)

        val (screenW, screenH) = screenSize(ctx)
        val gap = ctx.dpPx(8f)
        val margin = ctx.dpPx(10f)
        val barW = FloatingAskPlace.barWidth(
            screenWidth = screenW,
            orbLeft = orb.x,
            orbRight = orb.x + orb.width,
            dockedRight = dockedRight,
            gap = gap,
            margin = margin,
            minWidth = ctx.dpPx(250f),
            maxWidth = ctx.dpPx(360f),
        )

        val view = FloatingAskBarView(
            ctx,
            object : FloatingAskBarView.Listener {
                override fun onSend(text: String) = sendAskFromBar(text)
                override fun onToggleFresh() {
                    askFresh = !askFresh
                    updateAskTargetHeader()
                }
                override fun onStopTurn() {
                    callDart("askStop", null) { _ ->
                        askView?.setStatus(AppLocale.tr("已发送停止请求", "Stop request sent", this@PetOverlayService))
                        askView?.setInteractionState(problem = false, isSending = false, canStop = false)
                    }
                }
                override fun onOpenApp() {
                    dismissAskBar()
                    bringAppToFront(prefill = null)
                }
                override fun onDraftChanged(text: String) {
                    askDraft = text
                    mainHandler.removeCallbacks(saveDraftRunnable)
                    mainHandler.postDelayed(saveDraftRunnable, 500L)
                }
                override fun onClose() = dismissAskBar()
                override fun onImeInsets(overlapBottom: Int, visible: Boolean) {
                    liftAskBar(overlapBottom, visible)
                }
            },
        )
        view.input.setText(askDraft)
        view.input.setSelection(view.input.length())
        view.setTarget(
            line = if (fresh) askFreshLine else AppLocale.tr("读取对话中…", "Loading conversation…", this),
            canSwitch = false,
            isFresh = fresh,
        )

        val (_, barH) = view.measureForWidth(barW)
        val pos = FloatingAskPlace.barPosition(
            screenWidth = screenW,
            screenHeight = screenH,
            orbLeft = orb.x,
            orbRight = orb.x + orb.width,
            orbCenterY = orb.y + orb.height / 2,
            dockedRight = dockedRight,
            barWidth = barW,
            barHeight = barH,
            gap = gap,
            margin = margin,
            topInset = ctx.dpPx(34f),
            bottomInset = ctx.dpPx(24f),
        )

        val lp = WindowManager.LayoutParams(
            barW,
            WindowManager.LayoutParams.WRAP_CONTENT,
            hostWindowType,
            WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING
            x = pos.x
            y = pos.y
        }

        try {
            wm.addView(view, lp)
        } catch (_: Throwable) {
            return
        }
        askView = view
        askParams = lp
        askRestY = pos.y

        view.input.requestFocus()
        view.post {
            if (askView === view) {
                val imm = view.context.getSystemService(InputMethodManager::class.java)
                imm?.showSoftInput(view.input, InputMethodManager.SHOW_IMPLICIT)
            }
        }

        val reqId = ++askRequestSeq
        callDart("askTarget", mapOf("fresh" to fresh)) { raw ->
            if (reqId != askRequestSeq || askView !== view) return@callDart
            val map = raw as? Map<*, *>
            if (map == null) {
                view.setTarget(
                    AppLocale.tr("新对话 · 将在 AGY Go 中发送", "New chat · Will send in AGY Go", this),
                    canSwitch = false,
                    isFresh = true,
                )
                view.setStatus(
                    AppLocale.tr(
                        "应用后台未连接，发送时将自动拉起 AGY Go",
                        "App not connected in background; sending will open AGY Go",
                        this,
                    ),
                )
                view.setInteractionState(problem = false, isSending = false, canStop = false)
                return@callDart
            }
            val currentMap = map["current"] as? Map<*, *>
            val freshMap = map["fresh"] as? Map<*, *>
            askSessionId = currentMap?.get("sessionId") as? String
            askCurrentLine = currentMap?.get("line") as? String
            askFreshLine = (freshMap?.get("line") as? String) ?: AppLocale.tr("新对话 · AGY Go", "New chat · AGY Go", this)
            val problem = map["problem"] as? String
            val isBusy = map["isBusy"] == true
            val statusText = map["statusText"] as? String
            val recentRaw = map["recent"] as? List<*>
            val recentLines = recentRaw.orEmpty().mapNotNull { item ->
                val row = item as? Map<*, *> ?: return@mapNotNull null
                val role = row["role"] as? String ?: return@mapNotNull null
                val text = (row["text"] as? String)?.trim()?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                (role == "user") to text
            }
            view.setRecentPreview(recentLines)
            updateAskTargetHeader()
            view.setStatus(problem ?: statusText, isError = problem != null)
            view.setInteractionState(problem = problem != null, isSending = false, canStop = isBusy)
        }
    }

    private fun updateAskTargetHeader() {
        val view = askView ?: return
        val canSwitch = !askSessionId.isNullOrBlank() && !askCurrentLine.isNullOrBlank()
        val effectiveFresh = askFresh || !canSwitch
        val label = if (effectiveFresh) askFreshLine else (askCurrentLine ?: askFreshLine)
        view.setTarget(line = label, canSwitch = canSwitch, isFresh = effectiveFresh)
    }

    private fun liftAskBar(overlapBottom: Int, visible: Boolean) {
        val view = askView ?: return
        val lp = askParams ?: return
        val ctx = hostContext ?: return
        val loc = IntArray(2)
        view.getLocationOnScreen(loc)
        val nextY = when {
            overlapBottom > 0 -> FloatingAskPlace.liftForIme(
                restY = askRestY,
                currentScreenY = loc[1],
                imeOverlap = overlapBottom,
                gap = ctx.dpPx(8f),
                minY = ctx.dpPx(34f),
            )
            visible -> lp.y
            else -> askRestY
        }
        if (nextY != lp.y) {
            lp.y = nextY
            safeUpdateView(view, lp)
        }
    }

    private fun sendAskFromBar(text: String) {
        val view = askView ?: return
        val reqId = askRequestSeq
        val useFresh = askFresh || askSessionId.isNullOrBlank()
        view.setInteractionState(problem = false, isSending = true, canStop = false)
        view.setStatus(AppLocale.tr("正在发送…", "Sending…", this), isError = false)
        val args = mapOf(
            "text" to text,
            "fresh" to useFresh,
            "sessionId" to if (useFresh) null else askSessionId,
        )
        callDart("askSend", args) { raw ->
            val current = reqId == askRequestSeq && askView === view
            val map = raw as? Map<*, *>
            when {
                map?.get("sent") == true -> {
                    askDraft = ""
                    getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(K_ASK_DRAFT).apply()
                    if (current) {
                        view.input.setText("")
                        dismissAskBar()
                    }
                    showStatusBubble(
                        key = "sent_${System.currentTimeMillis()}",
                        title = if (useFresh) {
                            AppLocale.tr("已发往新对话", "Sent to new chat", this)
                        } else {
                            AppLocale.tr("已发送到当前对话", "Sent to current chat", this)
                        },
                        body = text.take(80),
                        autoDismissMs = 3_000L,
                    )
                }
                map != null -> {
                    if (current) {
                        view.setInteractionState(problem = false, isSending = false, canStop = false)
                        view.setStatus(
                            (map["problem"] as? String) ?: AppLocale.tr("发送失败，请重试", "Failed to send, please retry", this),
                            isError = true,
                        )
                    }
                }
                else -> {
                    // Flutter engine unreachable: hand text straight to MainActivity composer so nothing is lost.
                    if (current) dismissAskBar()
                    bringAppToFront(prefill = text)
                }
            }
        }
    }

    private fun dismissAskBar(immediate: Boolean = false, recordDismiss: Boolean = true) {
        askRequestSeq++
        mainHandler.removeCallbacks(saveDraftRunnable)
        val view = askView
        if (view != null) {
            if (recordDismiss) {
                askDismissedAtMs = SystemClock.uptimeMillis()
            }
            askDraft = view.input.text?.toString() ?: askDraft
            getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(K_ASK_DRAFT, askDraft)
                .apply()
            try {
                val imm = view.context.getSystemService(InputMethodManager::class.java)
                imm?.hideSoftInputFromWindow(view.windowToken, 0)
            } catch (_: Throwable) {}
            safeRemoveView(view, immediate)
        }
        askView = null
        askParams = null
    }

    // ---- Long-press Quick Menu ------------------------------------------------------------------

    private fun openQuickMenu() {
        val ctx = hostContext ?: return
        val wm = windowManager ?: return
        val orb = petParams ?: return
        dismissAskBar()
        dismissBubble()
        dismissMenu()

        val items = mutableListOf<Pair<String, () -> Unit>>(
            AppLocale.tr("问一句（悬浮输入）", "Quick ask (floating)", this) to { openAskBar(fresh = false) },
            AppLocale.tr("新对话（悬浮输入）", "New chat (floating)", this) to { openAskBar(fresh = true) },
            AppLocale.tr("打开 AGY Go", "Open AGY Go", this) to { bringAppToFront(prefill = null) },
        )
        if (PhoneController.get(this).enabled) {
            items.add(
                AppLocale.tr("紧急停止手机操控", "Emergency stop phone control", this) to {
                    PhoneController.get(applicationContext).emergencyStopAsync {}
                },
            )
        }
        items.add(
            AppLocale.tr("隐藏悬浮球", "Hide floating orb", this) to {
                enabled = false
                removeAllWindows()
                callDart("overlayHiddenByUser", null) { _ -> }
                notifyStatusChanged()
                stopSelf()
            },
        )

        val view = FloatingMenuView(ctx, items) { dismissMenu() }
        val menuW = ctx.dpPx(176f)
        val (_, menuH) = view.measureForWidth(menuW)
        val (screenW, screenH) = screenSize(ctx)
        val pos = FloatingAskPlace.barPosition(
            screenWidth = screenW,
            screenHeight = screenH,
            orbLeft = orb.x,
            orbRight = orb.x + orb.width,
            orbCenterY = orb.y + orb.height / 2,
            dockedRight = dockedRight,
            barWidth = menuW,
            barHeight = menuH,
            gap = ctx.dpPx(8f),
            margin = ctx.dpPx(10f),
            topInset = ctx.dpPx(34f),
            bottomInset = ctx.dpPx(24f),
        )
        val lp = WindowManager.LayoutParams(
            menuW,
            WindowManager.LayoutParams.WRAP_CONTENT,
            hostWindowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = pos.x
            y = pos.y
        }
        try {
            wm.addView(view, lp)
            menuView = view
        } catch (_: Throwable) {}
    }

    private fun dismissMenu(immediate: Boolean = false) {
        menuView?.let { v -> safeRemoveView(v, immediate) }
        menuView = null
    }

    // ---- Approval & Reply Bubbles ---------------------------------------------------------------

    private fun syncBubbleIfNeeded() {
        if (askView != null || menuView != null || petView == null) return
        val approval = pendingPhoneApproval
        if (approval != null) {
            val key = "approval:${approval.id}"
            if (activeBubbleKey == key && bubbleView != null) return
            moodMachine.recordUserInteraction()
            syncIdleDimAlpha(petView)
            showApprovalBubble(approval)
            return
        }
        val notice = pendingReplyBubble
        if (notice != null && notice.id != lastShownReplyBubbleId) {
            lastShownReplyBubbleId = notice.id
            moodMachine.recordUserInteraction()
            syncIdleDimAlpha(petView)
            val isError = moodMachine.baseMood == OverlayMood.ERROR ||
                notice.title.contains(AppLocale.tr("出错", "error", this), ignoreCase = true) ||
                notice.title.contains(AppLocale.tr("失败", "fail", this), ignoreCase = true) ||
                notice.title.contains(AppLocale.tr("异常", "exception", this), ignoreCase = true)
            showStatusBubble(
                key = "reply:${notice.id}",
                title = notice.title,
                body = notice.body,
                autoDismissMs = PetOverlayMoodMachine.RESULT_BUBBLE_DISMISS_MS,
                isError = isError,
            )
        }
    }

    private fun showApprovalBubble(approval: PendingApprovalBanner) {
        val ctx = hostContext ?: return
        val wm = windowManager ?: return
        val orb = petParams ?: return
        dismissBubble()

        val view = FloatingBubbleView(
            context = ctx,
            title = if (approval.highRisk) {
                AppLocale.tr("高风险操作确认 · ${approval.tool}", "High-risk action approval · ${approval.tool}", this)
            } else {
                AppLocale.tr("手机操控确认 · ${approval.tool}", "Phone control approval · ${approval.tool}", this)
            },
            body = approval.summary,
            isApproval = true,
            isHighRisk = approval.highRisk,
            onTapBody = { bringAppToFront(prefill = null) },
            onDismiss = { dismissBubble() },
            onApprove = {
                pendingPhoneApproval = null
                pendingApprovalCount = 0
                petView?.setBadgeCount(0)
                dismissBubble()
                PhoneController.get(this).resolveApproval(approval.id, approved = true)
                callDart("resolvePhoneApproval", mapOf("id" to approval.id, "approved" to true)) { _ -> }
            },
            onDeny = {
                pendingPhoneApproval = null
                pendingApprovalCount = 0
                petView?.setBadgeCount(0)
                dismissBubble()
                PhoneController.get(this).resolveApproval(approval.id, approved = false)
                callDart("resolvePhoneApproval", mapOf("id" to approval.id, "approved" to false)) { _ -> }
            },
        )
        attachBubbleView(ctx, wm, orb, view, key = "approval:${approval.id}", autoDismissMs = null)
        HapticMotorPolicy.playOutcomeFeedback(ctx, if (approval.highRisk) "error" else "success")
    }

    private fun showStatusBubble(
        key: String,
        title: String,
        body: String,
        autoDismissMs: Long,
        isError: Boolean = false,
    ) {
        val ctx = hostContext ?: return
        val wm = windowManager ?: return
        val orb = petParams ?: return
        dismissBubble()

        val view = FloatingBubbleView(
            context = ctx,
            title = title,
            body = body,
            isApproval = false,
            isHighRisk = isError,
            onTapBody = {
                dismissBubble()
                openAskBar(fresh = false)
            },
            onDismiss = { dismissBubble() },
        )
        attachBubbleView(ctx, wm, orb, view, key = key, autoDismissMs = autoDismissMs)
        HapticMotorPolicy.playOutcomeFeedback(ctx, if (isError) "error" else "success")
    }

    private fun attachBubbleView(
        ctx: Context,
        wm: WindowManager,
        orb: WindowManager.LayoutParams,
        view: FloatingBubbleView,
        key: String,
        autoDismissMs: Long?,
    ) {
        val (screenW, screenH) = screenSize(ctx)
        val bubbleW = FloatingAskPlace.barWidth(
            screenWidth = screenW,
            orbLeft = orb.x,
            orbRight = orb.x + orb.width,
            dockedRight = dockedRight,
            gap = ctx.dpPx(8f),
            margin = ctx.dpPx(10f),
            minWidth = ctx.dpPx(210f),
            maxWidth = ctx.dpPx(280f),
        )
        val (_, bubbleH) = view.measureForWidth(bubbleW)
        val pos = FloatingAskPlace.barPosition(
            screenWidth = screenW,
            screenHeight = screenH,
            orbLeft = orb.x,
            orbRight = orb.x + orb.width,
            orbCenterY = orb.y + orb.height / 2,
            dockedRight = dockedRight,
            barWidth = bubbleW,
            barHeight = bubbleH,
            gap = ctx.dpPx(8f),
            margin = ctx.dpPx(10f),
            topInset = ctx.dpPx(34f),
            bottomInset = ctx.dpPx(24f),
        )
        val lp = WindowManager.LayoutParams(
            bubbleW,
            WindowManager.LayoutParams.WRAP_CONTENT,
            hostWindowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = pos.x
            y = pos.y
        }
        try {
            view.alpha = 0f
            view.scaleX = 0.90f
            view.scaleY = 0.90f
            wm.addView(view, lp)
            view.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(260L)
                .setInterpolator(OvershootInterpolator(1.35f))
                .start()
            bubbleView = view
            activeBubbleKey = key
            if (autoDismissMs != null) {
                val r = Runnable {
                    if (activeBubbleKey == key) dismissBubble()
                }
                bubbleAutoDismiss = r
                mainHandler.postDelayed(r, autoDismissMs)
            }
        } catch (_: Throwable) {}
    }

    private fun dismissBubble(immediate: Boolean = false) {
        bubbleAutoDismiss?.let { mainHandler.removeCallbacks(it) }
        bubbleAutoDismiss = null
        bubbleView?.let { v -> safeRemoveView(v, immediate) }
        bubbleView = null
        activeBubbleKey = null
    }

    private fun repositionSubWindows() {
        val currentAsk = askView
        val currentLp = askParams
        val ctx = hostContext
        val orb = petParams
        if (currentAsk != null && currentLp != null && ctx != null && orb != null) {
            val (screenW, screenH) = screenSize(ctx)
            val gap = ctx.dpPx(8f)
            val margin = ctx.dpPx(10f)
            val barW = FloatingAskPlace.barWidth(
                screenWidth = screenW,
                orbLeft = orb.x,
                orbRight = orb.x + orb.width,
                dockedRight = dockedRight,
                gap = gap,
                margin = margin,
                minWidth = ctx.dpPx(250f),
                maxWidth = ctx.dpPx(360f),
            )
            val (_, barH) = currentAsk.measureForWidth(barW)
            val pos = FloatingAskPlace.barPosition(
                screenWidth = screenW,
                screenHeight = screenH,
                orbLeft = orb.x,
                orbRight = orb.x + orb.width,
                orbCenterY = orb.y + orb.height / 2,
                dockedRight = dockedRight,
                barWidth = barW,
                barHeight = barH,
                gap = gap,
                margin = margin,
                topInset = ctx.dpPx(34f),
                bottomInset = ctx.dpPx(24f),
            )
            currentLp.width = barW
            currentLp.x = pos.x
            currentLp.y = pos.y
            askRestY = pos.y
            safeUpdateView(currentAsk, currentLp)
        } else if (bubbleView != null) {
            val prevKey = activeBubbleKey
            dismissBubble()
            if (prevKey?.startsWith("approval:") == true) {
                syncBubbleIfNeeded()
            }
        }
    }

    private fun bringAppToFront(prefill: String?) {
        val open = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!prefill.isNullOrBlank()) {
                putExtra(MainActivity.EXTRA_PREFILL_TEXT, prefill)
                putExtra(MainActivity.EXTRA_INTERNAL_NONCE, MainActivity.INTERNAL_INTENT_NONCE)
            }
        }
        startActivity(open)
    }

    private fun showDismissTarget(ctx: Context, sizePx: Int, bottomGapPx: Int) {
        if (dismissTargetView != null) return
        val wm = windowManager ?: return
        val (screenW, screenH) = screenSize(ctx)
        val (cx, cy) = PetOverlayMoodMachine.dismissTargetCenter(
            screenWidth = screenW,
            screenHeight = screenH,
            targetSizePx = sizePx,
            bottomGapPx = bottomGapPx,
        )
        val view = DismissTargetView(ctx)
        val lp = WindowManager.LayoutParams(
            sizePx,
            sizePx,
            hostWindowType,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = cx - sizePx / 2
            y = cy - sizePx / 2
        }
        try {
            wm.addView(view, lp)
            dismissTargetView = view
        } catch (_: Throwable) {}
    }

    private fun hideDismissTarget(immediate: Boolean = false) {
        dismissTargetView?.let { v -> safeRemoveView(v, immediate) }
        dismissTargetView = null
    }

    private fun removeAllWindows(immediate: Boolean = false) {
        mainHandler.removeCallbacks(ticker)
        cancelEdgeGlide()
        moodMachine.cancelTransient()
        longPressRunnable?.let { mainHandler.removeCallbacks(it) }
        longPressRunnable = null
        mainHandler.removeCallbacks(saveDraftRunnable)
        hideDismissTarget(immediate = immediate)
        dismissAskBar(immediate = immediate, recordDismiss = false)
        dismissMenu(immediate = immediate)
        dismissBubble(immediate = immediate)
        petView?.let { v -> safeRemoveView(v, immediate) }
        petView = null
        petParams = null
        hostA11yRef = null
        isShowing = false
    }

    private class DismissTargetView(context: Context) : View(context) {
        private val density = context.resources.displayMetrics.density
        private var highlighted = false

        private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
        }
        private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1.5f * density
        }
        private val crossPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 2.2f * density
            strokeCap = Paint.Cap.ROUND
            color = Color.WHITE
        }

        fun setHighlighted(active: Boolean) {
            if (highlighted != active) {
                highlighted = active
                invalidate()
            }
        }

        override fun onDraw(canvas: Canvas) {
            val cx = width / 2f
            val cy = height / 2f
            val baseR = min(width, height) * (if (highlighted) 0.46f else 0.40f)
            bgPaint.color = if (highlighted) {
                Color.argb(220, 239, 68, 68)
            } else {
                Color.argb(170, 24, 28, 38)
            }
            strokePaint.color = if (highlighted) {
                Color.argb(230, 255, 255, 255)
            } else {
                Color.argb(140, 255, 255, 255)
            }
            canvas.drawCircle(cx, cy, baseR, bgPaint)
            canvas.drawCircle(cx, cy, baseR, strokePaint)
            val arm = baseR * 0.34f
            canvas.drawLine(cx - arm, cy - arm, cx + arm, cy + arm, crossPaint)
            canvas.drawLine(cx + arm, cy - arm, cx - arm, cy + arm, crossPaint)
        }
    }

    private fun safeUpdateView(view: View, lp: WindowManager.LayoutParams) {
        try {
            windowManager?.updateViewLayout(view, lp)
        } catch (_: Throwable) {}
    }

    private fun safeRemoveView(view: View, immediate: Boolean = false) {
        try {
            if (immediate) {
                windowManager?.removeViewImmediate(view)
            } else {
                windowManager?.removeView(view)
            }
        } catch (_: Throwable) {}
    }

    private class StarlingOverlayView(context: Context) : View(context) {
        private val appContext: Context = context.applicationContext ?: context
        private val density: Float = context.resources.displayMetrics.density

        private var mood: OverlayMood = OverlayMood.IDLE
        private var isPrism: Boolean = false
        private var badgeCount: Int = 0
        private var seqStep: Int = 0
        private var frameAccumMs: Long = 0L
        private var elapsedSec: Float = 0f
        private var morphFlash: Float = 0f
        private var landSquash: Float = 0f

        private val srcRect = Rect()
        private val dstRect = RectF()
        private val shadowRect = RectF()

        private val spritePaint = Paint().apply {
            isFilterBitmap = false
            isDither = false
            isAntiAlias = false
        }
        private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val starPaint = Paint().apply {
            isAntiAlias = false
            style = Paint.Style.FILL
        }
        private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 2f * density
        }
        private val badgeBgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(239, 68, 68)
            style = Paint.Style.FILL
        }
        private val badgeBorderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.STROKE
            strokeWidth = 1.5f * density
        }
        private val exclusionRect = Rect()
        private val exclusionList = listOf(exclusionRect)

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            super.onLayout(changed, left, top, right, bottom)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                exclusionRect.set(0, 0, right - left, bottom - top)
                systemGestureExclusionRects = exclusionList
            }
        }

        fun applyMoodState(nextMood: OverlayMood, nextPrism: Boolean) {
            var dirty = false
            if (mood != nextMood) {
                mood = nextMood
                seqStep = 0
                frameAccumMs = 0L
                dirty = true
            }
            if (isPrism != nextPrism) {
                isPrism = nextPrism
                morphFlash = 1.0f
                dirty = true
            }
            if (dirty) invalidate()
        }

        fun setBadgeCount(count: Int) {
            if (badgeCount != count) {
                badgeCount = count
                invalidate()
            }
        }

        fun triggerLandingSquash() {
            landSquash = 1.0f
            invalidate()
        }

        fun hasFastTransientFx(): Boolean = morphFlash > 0.01f || landSquash > 0.01f

        fun advanceClock(dtMs: Long) {
            val dtSec = dtMs / 1000f
            elapsedSec += dtSec
            var dirty = isPrism
            if (morphFlash > 0f) {
                morphFlash = max(0f, morphFlash - dtSec * 2.4f)
                dirty = true
            }
            if (landSquash > 0f) {
                landSquash = max(0f, landSquash - dtSec * 4.2f)
                dirty = true
            }
            frameAccumMs += dtMs
            val stepMs = mood.frameMs.coerceAtLeast(50L)
            if (frameAccumMs >= stepMs) {
                val advance = (frameAccumMs / stepMs).toInt()
                frameAccumMs -= advance * stepMs
                seqStep = (seqStep + advance) % mood.frameSequence.size.coerceAtLeast(1)
                dirty = true
            }
            if (dirty) invalidate()
        }

        private fun drawPixelStar(
            canvas: Canvas,
            cx: Float,
            cy: Float,
            radiusPx: Float,
            color: Int,
            alpha: Float,
        ) {
            val r = max(1f, radiusPx.roundToInt().toFloat())
            val x = cx.roundToInt().toFloat()
            val y = cy.roundToInt().toFloat()
            val a = (alpha * 255f).roundToInt().coerceIn(0, 255)
            starPaint.color = Color.argb(a, Color.red(color), Color.green(color), Color.blue(color))
            canvas.drawRect(x - r, y, x + r + 1f, y + 1f, starPaint)
            canvas.drawRect(x, y - r, x + 1f, y + r + 1f, starPaint)
            starPaint.color = Color.argb(a, 255, 255, 255)
            canvas.drawRect(x, y, x + 1f, y + 1f, starPaint)
        }

        override fun onDraw(canvas: Canvas) {
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return
            val sz = min(w, h)
            val cx = w / 2f
            val bottomY = h - max(2f, sz * 0.04f)

            // Soft ground shadow
            val shadowRx = when (mood) {
                OverlayMood.SLEEPING -> sz * 0.34f
                OverlayMood.DRAG -> sz * 0.16f
                else -> sz * 0.24f
            }
            val shadowRy = max(2f, sz * 0.052f)
            shadowRect.set(cx - shadowRx, bottomY - shadowRy, cx + shadowRx, bottomY + shadowRy)
            shadowPaint.color = if (isPrism) {
                Color.argb(56, 56, 189, 248)
            } else {
                Color.argb(40, 79, 70, 229)
            }
            canvas.drawOval(shadowRect, shadowPaint)

            // Orbiting 4-pt pixel Gemini stars in Prism mode
            if (isPrism) {
                val orbitCy = h * 0.50f
                val orbitRx = sz * 0.45f
                val orbitRy = sz * 0.16f
                val starR = max(2f, density * 1.4f)
                val colors = intArrayOf(
                    Color.rgb(103, 232, 249),
                    Color.rgb(244, 114, 182),
                    Color.rgb(253, 224, 71),
                )
                for (k in 0..2) {
                    val ang = elapsedSec * 1.65 + (k * Math.PI * 2.0 / 3.0)
                    val ox = cx + cos(ang).toFloat() * orbitRx
                    val oy = orbitCy + sin(ang).toFloat() * orbitRy
                    drawPixelStar(canvas, ox, oy, starR, colors[k], 0.88f)
                }
            }

            val atlas = loadAtlas(appContext, isPrism)
            if (atlas != null && !atlas.isRecycled) {
                val col = mood.columnAt(seqStep)
                val row = mood.atlasRow
                val cell = OverlayMood.CELL_PX
                srcRect.set(col * cell, row * cell, (col + 1) * cell, (row + 1) * cell)

                val sx = 1f + landSquash * 0.16f
                val sy = 1f - landSquash * 0.14f
                canvas.save()
                canvas.translate(cx, bottomY)
                canvas.scale(sx, sy)
                dstRect.set(-sz / 2f, -sz, sz / 2f, 0f)
                canvas.drawBitmap(atlas, srcRect, dstRect, spritePaint)
                canvas.restore()
            } else {
                val fallbackColor = if (isPrism) Color.rgb(56, 189, 248) else Color.rgb(99, 102, 241)
                drawPixelStar(canvas, cx, h * 0.52f, max(6f, sz * 0.18f), fallbackColor, 0.92f)
            }

            if (morphFlash > 0.01f) {
                val ringR = sz * (0.28f + (1f - morphFlash) * 0.28f)
                val ringColor = if (isPrism) Color.rgb(103, 232, 249) else Color.rgb(165, 180, 252)
                val alpha = (morphFlash * 190f).roundToInt().coerceIn(0, 255)
                ringPaint.color = Color.argb(alpha, Color.red(ringColor), Color.green(ringColor), Color.blue(ringColor))
                canvas.drawCircle(cx, h * 0.52f, ringR, ringPaint)
            }

            if (badgeCount > 0) {
                val br = max(5f * density, sz * 0.10f)
                val bx = w - br - 2f * density
                val by = br + 2f * density
                canvas.drawCircle(bx, by, br, badgeBgPaint)
                canvas.drawCircle(bx, by, br, badgeBorderPaint)
            }
        }
    }

    data class PendingApprovalBanner(
        val id: String,
        val tool: String,
        val summary: String,
        val highRisk: Boolean,
    )

    data class ReplyBubbleNotice(
        val id: String,
        val title: String,
        val body: String,
    )

    interface DartBridge {
        fun call(method: String, args: Any?, reply: (Any?) -> Unit)
        fun onStatusChanged(status: Map<String, Any?>)
    }

    companion object {
        private const val PREFS = "agy_pet_overlay"
        private const val K_DOCK_RIGHT = "dock_right"
        private const val K_DOCK_Y = "dock_y"
        private const val K_ASK_DRAFT = "ask_draft"
        private const val ASSET_NORMAL_ATLAS = "pet/gemini_normal_atlas.png"
        private const val ASSET_PRISM_ATLAS = "pet/gemini_prism_atlas.png"

        const val EXTRA_MOOD = "mood"
        const val EXTRA_IS_PRISM = "is_prism"
        const val EXTRA_SIZE_DP = "size_dp"
        const val EXTRA_FRESH = "fresh"
        private const val ACTION_HIDE = "io.github.kailian5922.agy_go.PET_HIDE"
        private const val ACTION_SYNC = "io.github.kailian5922.agy_go.PET_SYNC"
        private const val ACTION_OPEN_ASK = "io.github.kailian5922.agy_go.PET_OPEN_ASK"

        @Volatile private var normalAtlasBitmap: Bitmap? = null
        @Volatile private var prismAtlasBitmap: Bitmap? = null

        @Volatile private var activeInstance: PetOverlayService? = null
        @Volatile private var dartBridge: DartBridge? = null
        @Volatile var enabled: Boolean = false
            private set
        @Volatile var onlyOutsideApp: Boolean = true
            private set
        @Volatile var appInForeground: Boolean = true
            private set
        @Volatile var isShowing: Boolean = false
            private set
        @Volatile var currentMood: String = "idle"
            private set
        @Volatile var currentIsPrism: Boolean = false
            private set
        @Volatile var currentSizeDp: Int = PetOverlayMoodMachine.DEFAULT_SIZE_DP
            private set
        @Volatile private var pendingApprovalCount: Int = 0
        @Volatile private var pendingPhoneApproval: PendingApprovalBanner? = null
        @Volatile private var pendingReplyBubble: ReplyBubbleNotice? = null
        @Volatile private var lastShownReplyBubbleId: String? = null

        private fun loadAtlas(context: Context, prism: Boolean): Bitmap? {
            val cached = if (prism) prismAtlasBitmap else normalAtlasBitmap
            if (cached != null && !cached.isRecycled) return cached
            val path = if (prism) ASSET_PRISM_ATLAS else ASSET_NORMAL_ATLAS
            val decoded = try {
                val opts = BitmapFactory.Options().apply {
                    inScaled = false
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                }
                context.assets.open(path).use { stream ->
                    BitmapFactory.decodeStream(stream, null, opts)
                }
            } catch (_: Throwable) {
                null
            }
            if (decoded != null) {
                if (prism) prismAtlasBitmap = decoded else normalAtlasBitmap = decoded
            }
            return decoded
        }

        fun attachBridge(bridge: DartBridge?) {
            dartBridge = bridge
        }

        fun detachBridge(bridge: DartBridge) {
            if (dartBridge === bridge) {
                dartBridge = null
            }
        }

        fun canHostOverlay(context: Context): Boolean =
            Settings.canDrawOverlays(context) || AgyAccessibilityService.isRunning()

        fun permissionMode(context: Context): String = when {
            Settings.canDrawOverlays(context) -> "overlay"
            AgyAccessibilityService.isRunning() -> "accessibility"
            else -> "none"
        }

        fun statusSnapshot(context: Context): Map<String, Any?> = mapOf(
            "enabled" to enabled,
            "showing" to isShowing,
            "onlyOutsideApp" to onlyOutsideApp,
            "canDrawOverlays" to Settings.canDrawOverlays(context),
            "canUseAccessibilityOverlay" to AgyAccessibilityService.isRunning(),
            "permissionMode" to permissionMode(context),
        )

        fun setAppForeground(context: Context, foreground: Boolean) {
            appInForeground = foreground
            if (enabled) {
                val svc = activeInstance
                if (svc != null) {
                    svc.mainHandler.post { svc.syncVisibility() }
                } else if (!foreground && canHostOverlay(context)) {
                    show(context, currentMood, isPrism = currentIsPrism, sizeDp = currentSizeDp)
                }
            }
        }

        fun setOnlyOutsideApp(context: Context, outsideOnly: Boolean) {
            onlyOutsideApp = outsideOnly
            if (enabled) {
                val svc = activeInstance
                if (svc != null) {
                    svc.mainHandler.post { svc.syncVisibility() }
                } else {
                    show(context, currentMood, isPrism = currentIsPrism, sizeDp = currentSizeDp)
                }
            }
            notifyStatusChanged(context)
        }

        fun show(
            context: Context,
            mood: String,
            isPrism: Boolean? = null,
            sizeDp: Int? = null,
        ) {
            enabled = true
            currentMood = mood
            if (isPrism != null) currentIsPrism = isPrism
            if (sizeDp != null) {
                currentSizeDp = sizeDp.coerceIn(
                    PetOverlayMoodMachine.MIN_SIZE_DP,
                    PetOverlayMoodMachine.MAX_SIZE_DP,
                )
            }
            val intent = Intent(context, PetOverlayService::class.java).apply {
                putExtra(EXTRA_MOOD, mood)
                putExtra(EXTRA_IS_PRISM, currentIsPrism)
                putExtra(EXTRA_SIZE_DP, currentSizeDp)
            }
            try {
                context.startService(intent)
            } catch (_: Throwable) {}
            notifyStatusChanged(context)
        }

        fun openAskNow(context: Context, fresh: Boolean = false) {
            if (!canHostOverlay(context)) return
            enabled = true
            val svc = activeInstance
            if (svc != null) {
                svc.mainHandler.post {
                    svc.syncVisibility()
                    svc.openAskBar(fresh = fresh)
                }
            } else {
                val intent = Intent(context, PetOverlayService::class.java).apply {
                    action = ACTION_OPEN_ASK
                    putExtra(EXTRA_FRESH, fresh)
                }
                try {
                    context.startService(intent)
                } catch (_: Throwable) {}
            }
        }

        fun pushState(
            context: Context,
            mood: String,
            approval: PendingApprovalBanner?,
            replyBubble: ReplyBubbleNotice?,
            isPrism: Boolean? = null,
            sizeDp: Int? = null,
        ) {
            currentMood = mood
            if (isPrism != null) currentIsPrism = isPrism
            if (sizeDp != null) {
                currentSizeDp = sizeDp.coerceIn(
                    PetOverlayMoodMachine.MIN_SIZE_DP,
                    PetOverlayMoodMachine.MAX_SIZE_DP,
                )
            }
            pendingPhoneApproval = approval
            pendingApprovalCount = if (approval != null) 1 else 0
            pendingReplyBubble = replyBubble
            val svc = activeInstance
            if (svc != null) {
                svc.mainHandler.post {
                    svc.moodMachine.updateBaseMood(mood)
                    svc.moodMachine.updateAppearance(isPrism = currentIsPrism, sizeDp = currentSizeDp)
                    svc.syncOrbSizeIfNeeded()
                    svc.petView?.applyMoodState(svc.moodMachine.effectiveMood(), svc.moodMachine.isPrism)
                    svc.petView?.setBadgeCount(pendingApprovalCount)
                    svc.updateTickerState()
                    if (approval == null && svc.activeBubbleKey?.startsWith("approval:") == true) {
                        svc.dismissBubble()
                    }
                    svc.syncBubbleIfNeeded()
                }
            } else if (enabled && (!onlyOutsideApp || !appInForeground) && canHostOverlay(context)) {
                show(context, mood, isPrism = currentIsPrism, sizeDp = currentSizeDp)
            }
        }

        fun updateMood(
            context: Context,
            mood: String,
            isPrism: Boolean? = null,
            sizeDp: Int? = null,
        ) {
            currentMood = mood
            if (isPrism != null) currentIsPrism = isPrism
            if (sizeDp != null) {
                currentSizeDp = sizeDp.coerceIn(
                    PetOverlayMoodMachine.MIN_SIZE_DP,
                    PetOverlayMoodMachine.MAX_SIZE_DP,
                )
            }
            activeInstance?.let { svc ->
                svc.mainHandler.post {
                    svc.moodMachine.updateBaseMood(mood)
                    svc.moodMachine.updateAppearance(isPrism = currentIsPrism, sizeDp = currentSizeDp)
                    svc.syncOrbSizeIfNeeded()
                    svc.petView?.applyMoodState(svc.moodMachine.effectiveMood(), svc.moodMachine.isPrism)
                    svc.updateTickerState()
                }
            }
        }

        fun hide(context: Context) {
            enabled = false
            isShowing = false
            context.stopService(Intent(context, PetOverlayService::class.java))
            notifyStatusChanged(context)
        }

        private fun callDart(method: String, args: Any?, reply: (Any?) -> Unit) {
            val bridge = dartBridge
            if (bridge == null) {
                reply(null)
                return
            }
            bridge.call(method, args, reply)
        }

        private fun notifyStatusChanged(context: Context? = activeInstance) {
            val ctx = context ?: return
            dartBridge?.onStatusChanged(statusSnapshot(ctx))
        }
    }
}
