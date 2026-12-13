package io.github.kailian5922.agy_go.phone

import android.accessibilityservice.AccessibilityServiceInfo
import android.annotation.SuppressLint
import android.app.UiAutomation
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.PixelFormat
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.view.Display
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.Surface
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import androidx.annotation.Keep
import org.json.JSONArray
import org.json.JSONObject
import org.lsposed.hiddenapibypass.HiddenApiBypass
import java.io.ByteArrayOutputStream
import java.io.File
import java.lang.reflect.Method
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.system.exitProcess

/**
 * Privileged Shizuku UserService (runs in shell UID 2000 or root UID 0) adapted from
 * iamr0s/Ruto-GLM (Apache-2.0):
 * - VirtualDisplay creation, live surface re-attachment, release, and PixelCopy / screencap capture
 * - Multi-display IInputManager event injection (click, double-click, long-press, cubic-eased swipe, keys)
 * - Activity launching on arbitrary displayId via `am start --display`
 * - UI hierarchy dump (`uiautomator dump`) & foreground package resolution per displayId
 * - System IME enable/switch (`ime enable/set/disable`) for reliable Unicode/Chinese input
 */
@Keep
@SuppressLint("PrivateApi")
class RutoShizukuUserService : IRutoControlService.Stub {

    private data class ManagedDisplay(
        val displayId: Int,
        val name: String,
        val width: Int,
        val height: Int,
        val densityDpi: Int,
        val virtualDisplay: VirtualDisplay,
        val imageReader: ImageReader,
        @Volatile var activeSurface: Surface,
        @Volatile var hasExternalSurface: Boolean = false,
    )

    private val serviceContext: Context?
    private val uidContext: Context?
    private val managedDisplays = ConcurrentHashMap<Int, ManagedDisplay>()
    private val pixelCopyThread = HandlerThread("agy-ruto-pixelcopy").apply { start() }
    private val pixelCopyHandler = Handler(pixelCopyThread.looper)
    private val uiAutoThread = HandlerThread("agy-ruto-uiauto").apply { start() }
    private val uiAutoLock = Any()
    private val clipboardLock = Any()
    private val clipboardGen = AtomicLong(0L)

    @Volatile private var lastError: String? = null

    @Keep
    constructor(context: Context) : super() {
        initHiddenApiBypass()
        serviceContext = context
        uidContext = resolveUidContext(context)
    }

    @Keep
    constructor() : super() {
        initHiddenApiBypass()
        val fallback = resolveSystemContext()
        serviceContext = fallback
        uidContext = resolveUidContext(fallback)
    }

    override fun getLastError(): String? = lastError

    private fun initHiddenApiBypass() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                HiddenApiBypass.addHiddenApiExemptions("")
            } catch (_: Throwable) {}
        }
    }

    private fun resolveActivityThread(): Any? {
        return try {
            val atClass = Class.forName("android.app.ActivityThread")
            atClass.getMethod("currentActivityThread").invoke(null)
                ?: atClass.getMethod("systemMain").invoke(null)
        } catch (_: Throwable) {
            null
        }
    }

    private fun resolveSystemContext(): Context? {
        return try {
            val at = resolveActivityThread() ?: return null
            at.javaClass.getMethod("getSystemContext").invoke(at) as? Context
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * Resolves a Context whose `packageName` / `opPackageName` matches [Process.myUid]
     * (e.g. `com.android.shell` for Shizuku ADB UID 2000), ported from iamr0s/Ruto-GLM
     * (`NewProcess.getUIDContext`). Without this, `DisplayManager.createVirtualDisplay`
     * fails Android's `AppOpsManager.checkPackage(uid=2000, appPackage)` SecurityException.
     */
    private fun resolveUidContext(rawContext: Context?): Context? {
        val at = resolveActivityThread()
        val sysCtx = (try {
            at?.javaClass?.getMethod("getSystemContext")?.invoke(at) as? Context
        } catch (_: Throwable) {
            null
        }) ?: rawContext ?: return null

        val uid = Process.myUid()
        val uidPackages = try {
            sysCtx.packageManager?.getPackagesForUid(uid)?.toList().orEmpty()
        } catch (_: Throwable) {
            emptyList()
        }
        val targetPkg = uidPackages.firstOrNull()
            ?: (if (uid == Process.SHELL_UID) "com.android.shell" else null)
            ?: return sysCtx

        if (rawContext != null &&
            rawContext.packageName == targetPkg &&
            (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || rawContext.opPackageName == targetPkg)
        ) {
            return rawContext
        }

        // Strategy 1: Exact Ruto-GLM / AndroidAppProcess ContextImpl.createAppContext(at, loadedApk)
        // which initializes both opPackageName and Android 12+ AttributionSource for com.android.shell.
        try {
            val pkgCtx = sysCtx.createPackageContext(
                targetPkg,
                Context.CONTEXT_IGNORE_SECURITY or Context.CONTEXT_INCLUDE_CODE,
            )
            var impl: Context = pkgCtx
            while (impl is android.content.ContextWrapper) {
                impl = impl.baseContext ?: break
            }
            if (at != null) {
                val loadedApk = (try {
                    at.javaClass.getMethod(
                        "peekPackageInfo",
                        String::class.java,
                        Boolean::class.javaPrimitiveType,
                    ).invoke(at, targetPkg, true)
                } catch (_: Throwable) {
                    null
                }) ?: (try {
                    impl.javaClass.getDeclaredField("mPackageInfo").apply { isAccessible = true }.get(impl)
                } catch (_: Throwable) {
                    null
                })
                if (loadedApk != null) {
                    val createAppCtx = impl.javaClass.getDeclaredMethod(
                        "createAppContext",
                        at.javaClass,
                        loadedApk.javaClass,
                    ).apply { isAccessible = true }
                    val appCtx = createAppCtx.invoke(null, at, loadedApk) as? Context
                    if (appCtx != null) return appCtx
                }
            }
            // Strategy 2: PackageContext directly (patch mOpPackageName/mBasePackageName if needed).
            patchContextPackageFields(impl, targetPkg)
            return pkgCtx
        } catch (t: Throwable) {
            lastError = "resolveUidContext($targetPkg) failed: ${t.javaClass.simpleName}: ${t.message}"
        }

        // Strategy 3: Patch opPackageName directly on a cloned package context if possible.
        return try {
            val pkgCtx = sysCtx.createPackageContext(targetPkg, Context.CONTEXT_IGNORE_SECURITY)
            patchContextPackageFields(pkgCtx, targetPkg)
            pkgCtx
        } catch (_: Throwable) {
            sysCtx
        }
    }

    private fun patchContextPackageFields(ctx: Context, targetPkg: String) {
        var impl: Context = ctx
        while (impl is android.content.ContextWrapper) {
            impl = impl.baseContext ?: break
        }
        for (fieldName in arrayOf("mBasePackageName", "mOpPackageName")) {
            try {
                val f = impl.javaClass.getDeclaredField(fieldName)
                f.isAccessible = true
                f.set(impl, targetPkg)
            } catch (_: Throwable) {}
        }
    }

    // ── Hidden framework reflection caches ───────────────────────────────────────────

    private val inputManager: Any? by lazy {
        try {
            val sm = Class.forName("android.os.ServiceManager")
            val binder = sm.getMethod("getService", String::class.java).invoke(null, Context.INPUT_SERVICE) as? IBinder
                ?: return@lazy null
            val stub = Class.forName("android.hardware.input.IInputManager\$Stub")
            stub.getMethod("asInterface", IBinder::class.java).invoke(null, binder)
        } catch (_: Throwable) {
            null
        }
    }

    private val setDisplayIdMethod: Method? by lazy {
        try {
            InputEvent::class.java.getMethod("setDisplayId", Int::class.javaPrimitiveType)
        } catch (_: Throwable) {
            null
        }
    }

    private val injectToTargetMethod: Method? by lazy {
        val mgr = inputManager ?: return@lazy null
        try {
            mgr.javaClass.getMethod(
                "injectInputEventToTarget",
                InputEvent::class.java,
                Int::class.javaPrimitiveType,
                Int::class.javaPrimitiveType,
            )
        } catch (_: Throwable) {
            null
        }
    }

    private val injectLegacyMethod: Method? by lazy {
        val mgr = inputManager ?: return@lazy null
        try {
            mgr.javaClass.getMethod(
                "injectInputEvent",
                InputEvent::class.java,
                Int::class.javaPrimitiveType,
            )
        } catch (_: Throwable) {
            null
        }
    }

    private val displayManagerGlobal: Any? by lazy {
        try {
            val cls = Class.forName("android.hardware.display.DisplayManagerGlobal")
            cls.getMethod("getInstance").invoke(null)
        } catch (_: Throwable) {
            null
        }
    }

    private val windowManager: Any? by lazy {
        try {
            val sm = Class.forName("android.os.ServiceManager")
            val binder = sm.getMethod("getService", String::class.java).invoke(null, Context.WINDOW_SERVICE) as? IBinder
                ?: return@lazy null
            val stub = Class.forName("android.view.IWindowManager\$Stub")
            stub.getMethod("asInterface", IBinder::class.java).invoke(null, binder)
        } catch (_: Throwable) {
            null
        }
    }

    private val setDisplayImePolicyMethod: Method? by lazy {
        val wm = windowManager ?: return@lazy null
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                wm.javaClass.getMethod(
                    "setDisplayImePolicy",
                    Int::class.javaPrimitiveType,
                    Int::class.javaPrimitiveType,
                )
            } else {
                wm.javaClass.getMethod(
                    "setShouldShowIme",
                    Int::class.javaPrimitiveType,
                    Boolean::class.javaPrimitiveType,
                )
            }
        } catch (_: Throwable) {
            null
        }
    }

    private data class DisplayMetricsInfo(
        val displayId: Int,
        val name: String,
        val width: Int,
        val height: Int,
        val densityDpi: Int,
        val physicalId: String?,
    )

    @SuppressLint("PrivateApi")
    private fun queryDisplayInfo(displayId: Int): DisplayMetricsInfo? {
        managedDisplays[displayId]?.let { m ->
            return DisplayMetricsInfo(m.displayId, m.name, m.width, m.height, m.densityDpi, null)
        }
        try {
            val dmg = displayManagerGlobal
            if (dmg != null) {
                val info = dmg.javaClass.getMethod("getDisplayInfo", Int::class.javaPrimitiveType)
                    .invoke(dmg, displayId)
                if (info != null) {
                    val cls = info.javaClass
                    val w = (cls.getField("logicalWidth").get(info) as? Int) ?: 0
                    val h = (cls.getField("logicalHeight").get(info) as? Int) ?: 0
                    val dpi = (cls.getField("logicalDensityDpi").get(info) as? Int) ?: 320
                    val name = (cls.getField("name").get(info) as? String)?.takeIf { it.isNotBlank() }
                        ?: if (displayId == Display.DEFAULT_DISPLAY) "主屏幕" else "屏幕 #$displayId"
                    val physId = extractPhysicalDisplayId(info, displayId)
                    if (w > 0 && h > 0) {
                        return DisplayMetricsInfo(displayId, name, w, h, dpi, physId)
                    }
                }
            }
        } catch (_: Throwable) {}

        // Fallback via public DisplayManager if DisplayManagerGlobal reflection fails.
        try {
            val dm = (uidContext ?: serviceContext)?.getSystemService(DisplayManager::class.java)
            val d = dm?.getDisplay(displayId)
            if (d != null) {
                val mode = d.mode
                @Suppress("DEPRECATION")
                val metrics = android.util.DisplayMetrics().also { d.getRealMetrics(it) }
                val w = if (mode != null && mode.physicalWidth > 0) mode.physicalWidth else metrics.widthPixels
                val h = if (mode != null && mode.physicalHeight > 0) mode.physicalHeight else metrics.heightPixels
                val dpi = metrics.densityDpi.takeIf { it > 0 } ?: 320
                val name = d.name?.takeIf { it.isNotBlank() } ?: "屏幕 #$displayId"
                return DisplayMetricsInfo(displayId, name, w, h, dpi, null)
            }
        } catch (_: Throwable) {}

        return null
    }

    @SuppressLint("PrivateApi")
    private fun extractPhysicalDisplayId(displayInfo: Any, displayId: Int): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return displayId.toString()
        return try {
            val addr = displayInfo.javaClass.getField("address").get(displayInfo) ?: return null
            if (!addr.javaClass.name.endsWith("Physical")) return null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                addr.javaClass.getMethod("getPhysicalDisplayId").invoke(addr)?.toString()
            } else {
                val f = addr.javaClass.getDeclaredField("mPhysicalDisplayId").apply { isAccessible = true }
                f.get(addr)?.toString()
            }
        } catch (_: Throwable) {
            null
        }
    }

    // ── Lifecycle ────────────────────────────────────────────────────────────────────

    override fun destroy() {
        for (entry in managedDisplays.values) {
            try {
                entry.virtualDisplay.release()
            } catch (_: Throwable) {}
            try {
                entry.imageReader.close()
            } catch (_: Throwable) {}
        }
        managedDisplays.clear()
        try {
            pixelCopyThread.quitSafely()
        } catch (_: Throwable) {}
        try {
            uiAutoThread.quitSafely()
        } catch (_: Throwable) {}
        exitProcess(0)
    }

    override fun isAlive(): Boolean = true

    // ── Display management ───────────────────────────────────────────────────────────

    override fun listDisplaysJson(): String {
        val ids = LinkedHashSet<Int>()
        ids.add(Display.DEFAULT_DISPLAY)
        try {
            val dmg = displayManagerGlobal
            if (dmg != null) {
                val raw = dmg.javaClass.getMethod("getDisplayIds").invoke(dmg) as? IntArray
                if (raw != null) {
                    for (id in raw) ids.add(id)
                }
            }
        } catch (_: Throwable) {
            try {
                val dm = (uidContext ?: serviceContext)?.getSystemService(DisplayManager::class.java)
                dm?.displays?.forEach { ids.add(it.displayId) }
            } catch (_: Throwable) {}
        }
        ids.addAll(managedDisplays.keys)

        val arr = JSONArray()
        for (id in ids) {
            val info = queryDisplayInfo(id) ?: continue
            val managed = managedDisplays[id]
            arr.put(
                JSONObject()
                    .put("displayId", id)
                    .put("name", info.name)
                    .put("width", info.width)
                    .put("height", info.height)
                    .put("densityDpi", info.densityDpi)
                    .put("ownedByAgy", managed != null)
                    .put("previewAttached", managed?.hasExternalSurface == true),
            )
        }
        return arr.toString()
    }

    override fun createVirtualDisplay(
        name: String?,
        width: Int,
        height: Int,
        densityDpi: Int,
        surface: Surface?,
    ): Int {
        lastError = null
        val contexts = buildList {
            uidContext?.let { add(it) }
            if (serviceContext != null && serviceContext !== uidContext) {
                add(serviceContext)
            }
        }
        if (contexts.isEmpty()) {
            lastError = "No Context available in Shizuku UserService (uid=${Process.myUid()})"
            return -1
        }
        val base = queryDisplayInfo(Display.DEFAULT_DISPLAY)
        val rawW = (if (width > 0) width else (base?.width ?: 1080)).coerceIn(360, 2560)
        val rawH = (if (height > 0) height else (base?.height ?: 2400)).coerceIn(360, 3200)
        val w = rawW and 1.inv()
        val h = rawH and 1.inv()
        val dpi = (if (densityDpi > 0) densityDpi else (base?.densityDpi ?: 420)).coerceIn(120, 640)
        val displayName = name?.trim()?.takeIf { it.isNotEmpty() }
            ?: "agy-virtual-${System.currentTimeMillis() % 100000}"

        val reader = try {
            ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
        } catch (t: Throwable) {
            lastError = "ImageReader(${w}x$h) failed: ${t.javaClass.simpleName}: ${t.message}"
            return -1
        }
        val targetSurface = surface ?: reader.surface

        // Flag cascade adapted from Genymobile/scrcpy + iamr0s/Ruto-GLM:
        // - Prefer TRUSTED + OWN_DISPLAY_GROUP + ALWAYS_UNLOCKED (+ OWN_FOCUS on API 34+) so the
        //   virtual screen owns independent window focus and honors DISPLAY_IME_POLICY_LOCAL
        //   without popping soft keyboards onto the user's real main screen.
        // - Avoid VIRTUAL_DISPLAY_FLAG_PUBLIC first since Android 12+ enforces MediaProjection /
        //   CAPTURE_VIDEO_OUTPUT on PUBLIC for non-root shell contexts.
        val baseFlags = DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or
            VIRTUAL_DISPLAY_FLAG_SUPPORTS_TOUCH or
            VIRTUAL_DISPLAY_FLAG_ROTATES_WITH_CONTENT or
            VIRTUAL_DISPLAY_FLAG_DESTROY_CONTENT_ON_REMOVAL
        val trustedApi33 = baseFlags or
            VIRTUAL_DISPLAY_FLAG_TRUSTED or
            VIRTUAL_DISPLAY_FLAG_OWN_DISPLAY_GROUP or
            VIRTUAL_DISPLAY_FLAG_ALWAYS_UNLOCKED or
            VIRTUAL_DISPLAY_FLAG_TOUCH_FEEDBACK_DISABLED
        val trustedApi34 = trustedApi33 or
            VIRTUAL_DISPLAY_FLAG_OWN_FOCUS or
            VIRTUAL_DISPLAY_FLAG_DEVICE_DISPLAY_GROUP

        val flagCandidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                add(trustedApi34)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                add(trustedApi33)
            }
            add(DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or VIRTUAL_DISPLAY_FLAG_SUPPORTS_TOUCH or VIRTUAL_DISPLAY_FLAG_TRUSTED)
            add(DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or VIRTUAL_DISPLAY_FLAG_TRUSTED)
            add(DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY)
            add(0)
            add(DisplayManager.VIRTUAL_DISPLAY_FLAG_PUBLIC or DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY)
        }

        var created: VirtualDisplay? = null
        val errors = ArrayList<String>(4)
        outer@ for (ctx in contexts) {
            val dm = try {
                ctx.getSystemService(DisplayManager::class.java)
            } catch (t: Throwable) {
                errors.add("getDisplayManager(${ctx.packageName}): ${t.message}")
                null
            } ?: continue
            for (flags in flagCandidates) {
                try {
                    created = dm.createVirtualDisplay(displayName, w, h, dpi, targetSurface, flags)
                    if (created != null) break@outer
                } catch (t: Throwable) {
                    val cause = t.cause ?: t
                    errors.add("pkg=${ctx.packageName},f=$flags:${cause.javaClass.simpleName}:${cause.message}")
                }
            }
        }
        if (created == null) {
            try {
                reader.close()
            } catch (_: Throwable) {}
            if (surface != null) {
                try {
                    surface.release()
                } catch (_: Throwable) {}
            }
            lastError = "uid=${Process.myUid()} " + errors.distinct().take(3).joinToString(" | ")
            return -1
        }

        val id = created.display.displayId
        managedDisplays[id] = ManagedDisplay(
            displayId = id,
            name = displayName,
            width = w,
            height = h,
            densityDpi = dpi,
            virtualDisplay = created,
            imageReader = reader,
            activeSurface = targetSurface,
            hasExternalSurface = surface != null,
        )
        // Confine IME strictly to the virtual display so focusing text fields in the virtual
        // screen NEVER pops up the soft keyboard on the user's real main screen (display 0).
        setDisplayImePolicy(id, DISPLAY_IME_POLICY_LOCAL)
        return id
    }

    override fun setDisplaySurface(displayId: Int, surface: Surface?): Boolean {
        val managed = managedDisplays[displayId] ?: run {
            if (surface != null) {
                try {
                    surface.release()
                } catch (_: Throwable) {}
            }
            return false
        }
        return synchronized(managed) {
            if (managedDisplays[displayId] !== managed) {
                if (surface != null) {
                    try {
                        surface.release()
                    } catch (_: Throwable) {}
                }
                return@synchronized false
            }
            val prevSurface = managed.activeSurface
            val prevWasExternal = managed.hasExternalSurface
            try {
                val target = surface ?: managed.imageReader.surface
                managed.virtualDisplay.surface = target
                managed.activeSurface = target
                managed.hasExternalSurface = surface != null
                if (prevWasExternal && prevSurface !== target && prevSurface !== managed.imageReader.surface) {
                    try {
                        prevSurface.release()
                    } catch (_: Throwable) {}
                }
                true
            } catch (_: Throwable) {
                if (surface != null && surface !== managed.activeSurface && surface !== managed.imageReader.surface) {
                    try {
                        surface.release()
                    } catch (_: Throwable) {}
                }
                false
            }
        }
    }

    override fun releaseDisplay(displayId: Int): Boolean {
        val managed = managedDisplays.remove(displayId) ?: return false
        synchronized(managed) {
            val prevSurface = managed.activeSurface
            val prevWasExternal = managed.hasExternalSurface
            try {
                managed.virtualDisplay.release()
            } catch (_: Throwable) {}
            if (prevWasExternal && prevSurface !== managed.imageReader.surface) {
                try {
                    prevSurface.release()
                } catch (_: Throwable) {}
            }
            try {
                managed.imageReader.close()
            } catch (_: Throwable) {}
        }
        return true
    }

    override fun isManagedDisplay(displayId: Int): Boolean = managedDisplays.containsKey(displayId)

    // ── Screen observation ───────────────────────────────────────────────────────────

    override fun captureDisplayJpeg(displayId: Int, maxDim: Int, quality: Int): ByteArray? {
        val safeMaxDim = maxDim.coerceIn(320, 2160)
        val safeQuality = quality.coerceIn(35, 95)
        val rawBitmap = captureBitmap(displayId) ?: return null
        var scaled: Bitmap? = null
        return try {
            val scale = minOf(1f, safeMaxDim.toFloat() / maxOf(rawBitmap.width, rawBitmap.height))
            scaled = if (scale < 1f) {
                Bitmap.createScaledBitmap(
                    rawBitmap,
                    (rawBitmap.width * scale).toInt().coerceAtLeast(1),
                    (rawBitmap.height * scale).toInt().coerceAtLeast(1),
                    true,
                )
            } else {
                rawBitmap
            }
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, safeQuality, out)
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            if (scaled != null && scaled !== rawBitmap && !scaled.isRecycled) {
                scaled.recycle()
            }
            if (!rawBitmap.isRecycled) {
                rawBitmap.recycle()
            }
        }
    }

    private fun captureBitmap(displayId: Int): Bitmap? {
        val managed = managedDisplays[displayId]
        if (managed != null) {
            val captured = synchronized(managed) {
                if (managedDisplays[displayId] !== managed) {
                    null
                } else {
                    // 1. PixelCopy directly from the virtual display's active Surface (Ruto-GLM strategy).
                    val copied = pixelCopySurface(managed.activeSurface, managed.width, managed.height)
                    if (copied != null) {
                        copied
                    } else if (!managed.hasExternalSurface) {
                        // 2. Fallback: read latest RGBA image from ImageReader when headless.
                        readImageReaderBitmap(managed.imageReader)
                    } else {
                        null
                    }
                }
            }
            if (captured != null) return captured
        }
        return shellScreencap(displayId)
    }

    private fun pixelCopySurface(surface: Surface, width: Int, height: Int): Bitmap? {
        if (!surface.isValid || width <= 0 || height <= 0) return null
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val latch = CountDownLatch(1)
        val resultCode = AtomicInteger(-1)
        val timedOut = AtomicBoolean(false)
        return try {
            PixelCopy.request(
                surface,
                Rect(0, 0, width, height),
                bitmap,
                { code ->
                    resultCode.set(code)
                    latch.countDown()
                    // If the caller already timed out, safely recycle here on the PixelCopy thread
                    // AFTER RenderThread has finished writing to the bitmap's native memory.
                    if (timedOut.get() && !bitmap.isRecycled) {
                        bitmap.recycle()
                    }
                },
                pixelCopyHandler,
            )
            val done = latch.await(3, TimeUnit.SECONDS)
            if (done && resultCode.get() == PixelCopy.SUCCESS) {
                bitmap
            } else {
                if (done) {
                    if (!bitmap.isRecycled) bitmap.recycle()
                } else {
                    timedOut.set(true)
                    // Handle race where callback finished right before timedOut.set(true).
                    if (latch.count == 0L && !bitmap.isRecycled) {
                        pixelCopyHandler.post {
                            if (!bitmap.isRecycled) bitmap.recycle()
                        }
                    }
                }
                null
            }
        } catch (_: Throwable) {
            if (!bitmap.isRecycled) bitmap.recycle()
            null
        }
    }

    private fun readImageReaderBitmap(reader: ImageReader): Bitmap? {
        val image = try {
            reader.acquireLatestImage()
        } catch (_: Throwable) {
            null
        } ?: return null
        var full: Bitmap? = null
        return try {
            val plane = image.planes[0]
            val buffer = plane.buffer
            val pixelStride = plane.pixelStride
            val rowStride = plane.rowStride
            val width = image.width
            val height = image.height
            val rowPadding = rowStride - pixelStride * width
            val paddedWidth = width + rowPadding / pixelStride
            val neededBytes = paddedWidth.toLong() * height.toLong() * pixelStride.toLong()
            if (rowPadding == 0 || buffer.remaining().toLong() >= neededBytes) {
                full = Bitmap.createBitmap(paddedWidth, height, Bitmap.Config.ARGB_8888)
                full.copyPixelsFromBuffer(buffer)
                if (paddedWidth == width) {
                    val out = full
                    full = null
                    out
                } else {
                    val cropped = Bitmap.createBitmap(full, 0, 0, width, height)
                    full.recycle()
                    full = null
                    cropped
                }
            } else {
                // Tight trailing row: copy row-by-row into a tightly packed RGBA buffer.
                val rowBytes = width * pixelStride
                val packed = ByteArray(rowBytes * height)
                val origPos = buffer.position()
                for (y in 0 until height) {
                    val rowStart = origPos + y * rowStride
                    if (rowStart + rowBytes > buffer.limit()) break
                    buffer.position(rowStart)
                    buffer.get(packed, y * rowBytes, rowBytes)
                }
                val bmp = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                bmp.copyPixelsFromBuffer(java.nio.ByteBuffer.wrap(packed))
                bmp
            }
        } catch (_: Throwable) {
            if (full != null && !full.isRecycled) full.recycle()
            null
        } finally {
            try {
                image.close()
            } catch (_: Throwable) {}
        }
    }

    private fun shellScreencap(displayId: Int): Bitmap? {
        val info = queryDisplayInfo(displayId)
        val physId = info?.physicalId
        val cmdCandidates = buildList {
            if (!physId.isNullOrBlank()) {
                add(listOf("screencap", "-d", physId, "-p"))
            }
            if (displayId > 0) {
                add(listOf("screencap", "-d", displayId.toString(), "-p"))
            }
            if (displayId == Display.DEFAULT_DISPLAY) {
                add(listOf("screencap", "-p"))
            }
        }
        for (cmd in cmdCandidates) {
            val bytes = execBytes(cmd, timeoutSec = 6)
            if (bytes != null && bytes.size > 128) {
                val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (bmp != null) return bmp
            }
        }
        return null
    }

    override fun getForegroundPackage(displayId: Int): String? {
        val acts = execString(listOf("dumpsys", "activity", "activities"), timeoutSec = 4)
        if (!acts.isNullOrBlank()) {
            RutoUiXmlParser.parseForegroundPackageForDisplay(acts, displayId)?.let { return it }
        }
        val wins = execString(listOf("dumpsys", "window", "displays"), timeoutSec = 4)
        if (!wins.isNullOrBlank()) {
            RutoUiXmlParser.parseForegroundPackageForDisplay(wins, displayId)?.let { return it }
        }
        return null
    }

    override fun dumpUiHierarchyXml(displayId: Int): String? {
        // Primary: in-process UiAutomation with FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES so
        // non-default / virtual displays (where stock AOSP `uiautomator dump` lacks `--display-id`)
        // AND Chromium/WebView lazy AXTree windows return full UI hierarchies in ~50–300ms.
        val viaUiAuto = dumpUiHierarchyViaUiAutomation(displayId)
        if (!viaUiAuto.isNullOrBlank() && viaUiAuto.contains("<node ")) {
            return viaUiAuto
        }

        // Fallback: shell `uiautomator dump` (guaranteed on display 0; OEM-dependent on display > 0).
        val unique = UUID.randomUUID().toString().take(8)
        val tmp = File("/data/local/tmp/agy_ui_dump_${displayId}_$unique.xml")
        try {
            tmp.delete()
        } catch (_: Throwable) {}
        val cmd = if (displayId == Display.DEFAULT_DISPLAY) {
            listOf("uiautomator", "dump", tmp.absolutePath)
        } else {
            listOf("uiautomator", "dump", "--display-id", displayId.toString(), tmp.absolutePath)
        }
        execString(cmd, timeoutSec = 8)
        val content = try {
            if (tmp.isFile && tmp.length() > 0L) tmp.readText(Charsets.UTF_8) else null
        } catch (_: Throwable) {
            null
        } finally {
            try {
                tmp.delete()
            } catch (_: Throwable) {}
        }
        return content ?: viaUiAuto
    }

    @SuppressLint("PrivateApi")
    private fun dumpUiHierarchyViaUiAutomation(displayId: Int): String? = synchronized(uiAutoLock) {
        var uiAuto: UiAutomation? = null
        try {
            val connClass = Class.forName("android.app.UiAutomationConnection")
            val iConnClass = Class.forName("android.app.IUiAutomationConnection")
            val conn = connClass.getDeclaredConstructor().newInstance()
            uiAuto = instantiateUiAutomation(iConnClass, conn) ?: return@synchronized null

            // Connect with FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES (1) so AgyAccessibilityService
            // stays alive while we introspect virtual or physical displays.
            try {
                val connectFlags = UiAutomation::class.java.getMethod("connect", Int::class.javaPrimitiveType)
                connectFlags.invoke(uiAuto, UiAutomation.FLAG_DONT_SUPPRESS_ACCESSIBILITY_SERVICES)
            } catch (_: NoSuchMethodException) {
                UiAutomation::class.java.getMethod("connect").invoke(uiAuto)
            }

            try {
                val info = uiAuto.serviceInfo
                if (info != null) {
                    info.flags = info.flags or
                        AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or
                        AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS or
                        AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS
                    uiAuto.serviceInfo = info
                }
            } catch (_: Throwable) {}

            val dims = queryDisplayInfo(displayId)
            val displayBounds = if (dims != null && dims.width > 0 && dims.height > 0) {
                Rect(0, 0, dims.width, dims.height)
            } else {
                null
            }
            val relaxVisibility = displayId != Display.DEFAULT_DISPLAY

            var bestXml: String? = null
            var bestCount = 0

            // Up to 3 passes (0ms, +200ms, +220ms):
            // - Pass 1 triggers initial multi-display window sync + lazy Chromium/WebView AXTree.
            // - Pass 2/3 capture populated DOM/WebView nodes if Pass 1 had < 4 nodes.
            for (attempt in 0 until 3) {
                if (attempt > 0) {
                    try {
                        Thread.sleep(if (attempt == 1) 200L else 220L)
                    } catch (_: InterruptedException) {
                        break
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        try {
                            uiAuto.clearCache()
                        } catch (_: Throwable) {}
                    }
                }

                val roots = collectUiAutoRootsForDisplay(uiAuto, displayId)
                val sb = StringBuilder(4096)
                sb.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<hierarchy rotation=\"0\">\n")
                val emitted = IntArray(1)
                val visited = IntArray(1)
                try {
                    for (r in roots) {
                        appendAccessibilitySubtreeXml(
                            node = r,
                            out = sb,
                            emitted = emitted,
                            visited = visited,
                            depth = 0,
                            relaxVisibility = relaxVisibility,
                            displayBounds = displayBounds,
                        )
                        if (emitted[0] >= 360) break
                    }
                    if (emitted[0] == 0 && !relaxVisibility && roots.isNotEmpty()) {
                        val fallbackVisited = IntArray(1)
                        for (r in roots) {
                            appendAccessibilitySubtreeXml(
                                node = r,
                                out = sb,
                                emitted = emitted,
                                visited = fallbackVisited,
                                depth = 0,
                                relaxVisibility = true,
                                displayBounds = displayBounds,
                            )
                            if (emitted[0] >= 360) break
                        }
                    }
                } finally {
                    for (r in roots) {
                        try {
                            @Suppress("DEPRECATION")
                            r.recycle()
                        } catch (_: Throwable) {}
                    }
                }
                sb.append("</hierarchy>\n")

                if (emitted[0] > bestCount) {
                    bestCount = emitted[0]
                    bestXml = sb.toString()
                }
                if (bestCount >= 4) break
            }
            bestXml
        } catch (t: Throwable) {
            val cause = t.cause ?: t
            lastError = "UiAutomation dump(display=$displayId) failed: ${cause.javaClass.simpleName}: ${cause.message}"
            null
        } finally {
            if (uiAuto != null) {
                try {
                    UiAutomation::class.java.getMethod("disconnect").invoke(uiAuto)
                } catch (_: Throwable) {}
            }
        }
    }

    @SuppressLint("PrivateApi")
    private fun instantiateUiAutomation(iConnClass: Class<*>, conn: Any): UiAutomation? {
        // Android 8–16: try (Looper, IUiAutomationConnection) first, then API 34+ (Context, IUiAutomationConnection).
        try {
            val ctor = UiAutomation::class.java.getDeclaredConstructor(Looper::class.java, iConnClass)
            ctor.isAccessible = true
            return ctor.newInstance(uiAutoThread.looper, conn)
        } catch (_: Throwable) {}

        val ctx = uidContext ?: serviceContext
        if (ctx != null) {
            try {
                val ctor = UiAutomation::class.java.getDeclaredConstructor(Context::class.java, iConnClass)
                ctor.isAccessible = true
                return ctor.newInstance(ctx, conn)
            } catch (_: Throwable) {}
        }
        return null
    }

    private fun collectUiAutoRootsForDisplay(uiAuto: UiAutomation, displayId: Int): List<AccessibilityNodeInfo> {
        val roots = ArrayList<AccessibilityNodeInfo>(4)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val allDisplays = uiAuto.windowsOnAllDisplays
                val list = allDisplays.get(displayId)
                if (!list.isNullOrEmpty()) {
                    val ordered = list.sortedWith(
                        compareBy<AccessibilityWindowInfo>(
                            {
                                when (it.type) {
                                    AccessibilityWindowInfo.TYPE_APPLICATION -> 0
                                    AccessibilityWindowInfo.TYPE_INPUT_METHOD -> 1
                                    else -> 2
                                }
                            },
                            { -it.layer },
                        ),
                    )
                    for (win in ordered) {
                        val r = try {
                            win.root
                        } catch (_: Throwable) {
                            null
                        }
                        if (r != null) roots.add(r)
                    }
                    for (win in list) {
                        try {
                            @Suppress("DEPRECATION")
                            win.recycle()
                        } catch (_: Throwable) {}
                    }
                }
            } catch (_: Throwable) {}
        }
        if (roots.isEmpty() && displayId == Display.DEFAULT_DISPLAY) {
            try {
                val wins = uiAuto.windows
                if (!wins.isNullOrEmpty()) {
                    val ordered = wins.sortedByDescending { it.layer }
                    for (win in ordered) {
                        val r = try {
                            win.root
                        } catch (_: Throwable) {
                            null
                        }
                        if (r != null) roots.add(r)
                    }
                    for (win in wins) {
                        try {
                            @Suppress("DEPRECATION")
                            win.recycle()
                        } catch (_: Throwable) {}
                    }
                }
            } catch (_: Throwable) {}
        }
        if (roots.isEmpty() && displayId == Display.DEFAULT_DISPLAY) {
            try {
                uiAuto.rootInActiveWindow?.let { roots.add(it) }
            } catch (_: Throwable) {}
        }
        return roots
    }

    private fun appendAccessibilitySubtreeXml(
        node: AccessibilityNodeInfo,
        out: StringBuilder,
        emitted: IntArray,
        visited: IntArray,
        depth: Int,
        relaxVisibility: Boolean,
        displayBounds: Rect?,
    ) {
        if (depth > 48 || visited[0] >= 2500 || emitted[0] >= 360) return
        visited[0]++

        val isPwd = node.isPassword
        val text = if (isPwd) "" else node.text?.toString()?.trim().orEmpty()
        val rawDesc = node.contentDescription?.toString()?.trim().orEmpty()
        val desc = if (rawDesc.isNotEmpty()) {
            rawDesc
        } else if (text.isEmpty() && !isPwd && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            node.hintText?.toString()?.trim().orEmpty()
        } else {
            ""
        }
        val resId = node.viewIdResourceName.orEmpty()
        val cls = node.className?.toString().orEmpty().ifEmpty { "android.view.View" }
        val pkg = node.packageName?.toString().orEmpty()
        val interactive = node.isClickable || node.isEditable || node.isCheckable || node.isScrollable

        if ((node.isVisibleToUser || relaxVisibility) && (text.isNotEmpty() || desc.isNotEmpty() || interactive || isPwd)) {
            val rect = Rect()
            node.getBoundsInScreen(rect)
            val withinDisplay = displayBounds == null ||
                (rect.right > 0 && rect.bottom > 0 && rect.left < displayBounds.right && rect.top < displayBounds.bottom)
            if (rect.width() > 0 && rect.height() > 0 && withinDisplay) {
                RutoUiXmlParser.appendNodeXml(
                    out = out,
                    packageName = pkg,
                    className = cls,
                    text = text.take(180),
                    contentDesc = desc.take(180),
                    resourceId = resId,
                    left = rect.left,
                    top = rect.top,
                    right = rect.right,
                    bottom = rect.bottom,
                    clickable = node.isClickable,
                    scrollable = node.isScrollable,
                    focused = node.isFocused,
                    checkable = node.isCheckable,
                    editable = node.isEditable,
                    password = isPwd,
                )
                emitted[0]++
            }
        }

        val childCount = node.childCount
        for (i in 0 until childCount) {
            if (visited[0] >= 2500 || emitted[0] >= 360) break
            val child = try {
                node.getChild(i)
            } catch (_: Throwable) {
                null
            } ?: continue
            try {
                appendAccessibilitySubtreeXml(
                    node = child,
                    out = out,
                    emitted = emitted,
                    visited = visited,
                    depth = depth + 1,
                    relaxVisibility = relaxVisibility,
                    displayBounds = displayBounds,
                )
            } finally {
                try {
                    @Suppress("DEPRECATION")
                    child.recycle()
                } catch (_: Throwable) {}
            }
        }
    }

    // ── Input injection (ported from Ruto-GLM InputManagerService) ───────────────────

    private fun injectEvent(event: InputEvent, displayId: Int): Boolean {
        if (displayId != Display.DEFAULT_DISPLAY) {
            try {
                setDisplayIdMethod?.invoke(event, displayId)
            } catch (_: Throwable) {}
        }
        val mgr = inputManager ?: return false
        return try {
            val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && injectToTargetMethod != null) {
                injectToTargetMethod!!.invoke(mgr, event, INJECT_MODE_WAIT_FOR_FINISH, Process.INVALID_UID) as? Boolean
            } else if (injectLegacyMethod != null) {
                injectLegacyMethod!!.invoke(mgr, event, INJECT_MODE_WAIT_FOR_FINISH) as? Boolean
            } else {
                false
            }
            ok == true
        } catch (_: Throwable) {
            false
        }
    }

    private fun sendTouch(x: Float, y: Float, action: Int, displayId: Int, downTime: Long): Boolean {
        val now = SystemClock.uptimeMillis()
        val ev = MotionEvent.obtain(downTime, now, action, x, y, 0)
        ev.source = InputDevice.SOURCE_TOUCHSCREEN
        return try {
            injectEvent(ev, displayId)
        } finally {
            ev.recycle()
        }
    }

    override fun injectTouchMotion(
        x: Float,
        y: Float,
        action: Int,
        downTime: Long,
        displayId: Int,
    ): Boolean {
        if (!x.isFinite() || !y.isFinite() || x < 0f || y < 0f) return false
        val effectiveDown = if (downTime > 0L) downTime else SystemClock.uptimeMillis()
        return sendTouch(x, y, action, displayId, effectiveDown)
    }

    override fun tap(x: Float, y: Float, durationMs: Long, displayId: Int): Boolean {
        if (!x.isFinite() || !y.isFinite() || x < 0f || y < 0f) return false
        val hold = durationMs.coerceIn(20L, 2000L)
        val downTime = SystemClock.uptimeMillis()
        if (sendTouch(x, y, MotionEvent.ACTION_DOWN, displayId, downTime)) {
            SystemClock.sleep(hold)
            return sendTouch(x, y, MotionEvent.ACTION_UP, displayId, downTime)
        }
        return execExitZero(buildInputCmd(displayId, "tap", x.toInt().toString(), y.toInt().toString()))
    }

    override fun doubleTap(x: Float, y: Float, displayId: Int): Boolean {
        if (!tap(x, y, 60L, displayId)) return false
        SystemClock.sleep(90L)
        return tap(x, y, 60L, displayId)
    }

    override fun longPress(x: Float, y: Float, durationMs: Long, displayId: Int): Boolean {
        val hold = durationMs.coerceIn(450L, 3000L)
        return tap(x, y, hold, displayId)
    }

    override fun swipe(
        x1: Float,
        y1: Float,
        x2: Float,
        y2: Float,
        durationMs: Long,
        displayId: Int,
    ): Boolean {
        if (!x1.isFinite() || !y1.isFinite() || !x2.isFinite() || !y2.isFinite() ||
            x1 < 0f || y1 < 0f || x2 < 0f || y2 < 0f
        ) {
            return false
        }
        val dur = durationMs.coerceIn(80L, 3000L)
        val downTime = SystemClock.uptimeMillis()
        if (sendTouch(x1, y1, MotionEvent.ACTION_DOWN, displayId, downTime)) {
            // Smooth cubic-eased trajectory adapted from Ruto-GLM InputManagerService.swipe.
            val rampDuration = (dur * 9.0 / 11.0).coerceAtLeast(40.0)
            val stepMs = 12L
            while (true) {
                val elapsed = SystemClock.uptimeMillis() - downTime
                if (elapsed >= dur) break
                val progress = (elapsed.toDouble() / rampDuration).coerceIn(0.0, 1.0)
                val eased = RutoUiXmlParser.cubicEase(progress)
                val curX = x1 + (x2 - x1) * eased.toFloat()
                val curY = y1 + (y2 - y1) * eased.toFloat()
                sendTouch(curX, curY, MotionEvent.ACTION_MOVE, displayId, downTime)
                SystemClock.sleep(stepMs)
            }
            sendTouch(x2, y2, MotionEvent.ACTION_MOVE, displayId, downTime)
            return sendTouch(x2, y2, MotionEvent.ACTION_UP, displayId, downTime)
        }
        return execExitZero(
            buildInputCmd(
                displayId,
                "swipe",
                x1.toInt().toString(),
                y1.toInt().toString(),
                x2.toInt().toString(),
                y2.toInt().toString(),
                dur.toString(),
            ),
        )
    }

    override fun pressKey(keyCode: Int, displayId: Int): Boolean {
        if (keyCode <= 0) return false
        val downTime = SystemClock.uptimeMillis()
        val down = KeyEvent(downTime, downTime, KeyEvent.ACTION_DOWN, keyCode, 0).apply {
            source = InputDevice.SOURCE_KEYBOARD
        }
        val up = KeyEvent(downTime, downTime + 40L, KeyEvent.ACTION_UP, keyCode, 0).apply {
            source = InputDevice.SOURCE_KEYBOARD
        }
        if (injectEvent(down, displayId)) {
            SystemClock.sleep(40L)
            return injectEvent(up, displayId)
        }
        return execExitZero(buildInputCmd(displayId, "keyevent", keyCode.toString()))
    }

    // ── App launching & IME / status bar ─────────────────────────────────────────────

    override fun launchActivityOnDisplay(componentName: String?, displayId: Int): Boolean {
        val clean = componentName?.trim().orEmpty()
        if (clean.isEmpty()) return false
        val primary = buildList {
            add("am")
            add("start")
            add("--display")
            add(displayId.toString())
            add("-a")
            add("android.intent.action.MAIN")
            add("-c")
            add("android.intent.category.LAUNCHER")
            add("-f")
            add("0x10200000") // FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
            add("-n")
            add(clean)
        }
        if (execExitZero(primary, timeoutSec = 6)) return true
        // Retry without launcher category for non-standard exported activities.
        val fallback = listOf("am", "start", "--display", displayId.toString(), "-n", clean)
        return execExitZero(fallback, timeoutSec = 6)
    }

    override fun getDefaultIme(): String? {
        return execString(listOf("settings", "get", "secure", "default_input_method"), timeoutSec = 3)
            ?.trim()
            ?.takeIf { it.isNotEmpty() && it != "null" }
    }

    override fun setImeEnabled(imeId: String?, enabled: Boolean): Boolean {
        val clean = imeId?.trim().orEmpty()
        if (clean.isEmpty()) return false
        return execExitZero(listOf("ime", if (enabled) "enable" else "disable", clean), timeoutSec = 3)
    }

    override fun switchIme(imeId: String?): Boolean {
        val clean = imeId?.trim().orEmpty()
        if (clean.isEmpty()) return false
        return execExitZero(listOf("ime", "set", clean), timeoutSec = 3)
    }

    override fun inputAsciiText(text: String?, displayId: Int): Boolean {
        val safeText = text.orEmpty()
        if (safeText.isEmpty()) return true
        // `input text` accepts %s for spaces and ASCII chars only.
        val encoded = safeText.replace(" ", "%s")
        return execExitZero(buildInputCmd(displayId, "text", encoded), timeoutSec = 5)
    }

    override fun expandStatusBar(quickSettings: Boolean): Boolean {
        val sub = if (quickSettings) "expand-settings" else "expand-notifications"
        return execExitZero(listOf("cmd", "statusbar", sub), timeoutSec = 3)
    }

    override fun setDisplayImePolicy(displayId: Int, imePolicy: Int): Boolean {
        if (displayId <= Display.DEFAULT_DISPLAY) return false
        val wm = windowManager ?: return false
        val method = setDisplayImePolicyMethod ?: return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                method.invoke(wm, displayId, imePolicy)
            } else {
                if (imePolicy == DISPLAY_IME_POLICY_HIDE) return false
                method.invoke(wm, displayId, imePolicy == DISPLAY_IME_POLICY_LOCAL)
            }
            true
        } catch (t: Throwable) {
            val cause = t.cause ?: t
            lastError = "setDisplayImePolicy($displayId,$imePolicy): ${cause.javaClass.simpleName}: ${cause.message}"
            false
        }
    }

    override fun pasteTextViaClipboard(text: String?, clearFirst: Boolean, displayId: Int): Boolean =
        synchronized(clipboardLock) {
            val safeText = text.orEmpty()
            val clearHelper: () -> Boolean = {
                val now = SystemClock.uptimeMillis()
                val ctrlMeta = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON
                val selDown = KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_A, 0, ctrlMeta).apply {
                    source = InputDevice.SOURCE_KEYBOARD
                }
                val selUp = KeyEvent(now, now + 30L, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_A, 0, ctrlMeta).apply {
                    source = InputDevice.SOURCE_KEYBOARD
                }
                if (injectEvent(selDown, displayId)) {
                    SystemClock.sleep(30L)
                    injectEvent(selUp, displayId)
                    SystemClock.sleep(40L)
                    val deleted = pressKey(KeyEvent.KEYCODE_DEL, displayId)
                    SystemClock.sleep(40L)
                    deleted
                } else {
                    false
                }
            }

            // When clearing only (empty text), bypass clipboard entirely and return real clear status.
            if (safeText.isEmpty()) {
                return@synchronized if (clearFirst) clearHelper() else true
            }

            val ctx = uidContext ?: serviceContext ?: return@synchronized false
            val myGen = clipboardGen.incrementAndGet()
            val latch = CountDownLatch(1)
            val clipSet = AtomicBoolean(false)
            val previousClip = AtomicReference<ClipData?>(null)
            pixelCopyHandler.post {
                try {
                    val cm = ctx.getSystemService(ClipboardManager::class.java)
                    if (cm != null) {
                        try {
                            previousClip.set(cm.primaryClip)
                        } catch (_: Throwable) {}
                        cm.setPrimaryClip(ClipData.newPlainText("agy_input", safeText))
                        clipSet.set(true)
                    }
                } catch (_: Throwable) {
                    clipSet.set(false)
                } finally {
                    latch.countDown()
                }
            }
            latch.await(2, TimeUnit.SECONDS)
            if (!clipSet.get()) return@synchronized false

            try {
                if (clearFirst) {
                    clearHelper()
                }
                val pasted = pressKey(KeyEvent.KEYCODE_PASTE, displayId)
                SystemClock.sleep(120L)
                pasted
            } finally {
                val prev = previousClip.get()
                pixelCopyHandler.postDelayed({
                    if (clipboardGen.get() != myGen) return@postDelayed
                    try {
                        val cm = ctx.getSystemService(ClipboardManager::class.java) ?: return@postDelayed
                        if (prev != null) {
                            cm.setPrimaryClip(prev)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            cm.clearPrimaryClip()
                        }
                    } catch (_: Throwable) {}
                }, 250L)
            }
        }

    // ── Subprocess helpers ───────────────────────────────────────────────────────────

    private fun buildInputCmd(displayId: Int, vararg args: String): List<String> = buildList {
        add("input")
        if (displayId != Display.DEFAULT_DISPLAY) {
            add("-d")
            add(displayId.toString())
        }
        addAll(args)
    }

    private fun execExitZero(cmd: List<String>, timeoutSec: Long = 5): Boolean {
        var proc: java.lang.Process? = null
        return try {
            val started = ProcessBuilder(cmd).redirectErrorStream(true).start()
            proc = started
            runCatching { started.outputStream.close() }
            val drain = Thread {
                try {
                    val buf = ByteArray(4096)
                    while (started.inputStream.read(buf) >= 0) {
                        // Discard output so the child cannot deadlock on a full pipe buffer.
                    }
                } catch (_: Throwable) {}
            }.apply {
                isDaemon = true
                start()
            }
            val finished = started.waitFor(timeoutSec, TimeUnit.SECONDS)
            if (!finished) {
                started.destroyForcibly()
                runCatching { started.inputStream.close() }
                drain.join(500)
                return false
            }
            drain.join(500)
            started.exitValue() == 0
        } catch (_: Throwable) {
            runCatching { proc?.destroyForcibly() }
            false
        } finally {
            proc?.let { p ->
                runCatching { p.inputStream.close() }
                runCatching { p.errorStream.close() }
                runCatching { p.outputStream.close() }
            }
        }
    }

    override fun applyPackageKeepAlive(
        packageName: String?,
        appUid: Int,
        disablePhantomProcKiller: Boolean,
    ): String {
        val pkg = packageName?.trim().orEmpty()
        if (!SAFE_PACKAGE_REGEX.matches(pkg)) {
            return JSONObject().put("ok", false).put("error", "Invalid package name").toString()
        }
        val steps = org.json.JSONArray()

        fun runStep(id: String, label: String, cmd: List<String>, fallbackCmd: List<String>? = null) {
            var out = execString(cmd, timeoutSec = 6)
            if (out == null && fallbackCmd != null) {
                out = execString(fallbackCmd, timeoutSec = 6)
            }
            val ok = out != null
            steps.put(
                JSONObject()
                    .put("id", id)
                    .put("label", label)
                    .put("ok", ok)
                    .put("detail", (out ?: "").trim().take(160)),
            )
        }

        runStep(
            "doze_whitelist",
            "Doze 电池优化白名单",
            listOf("dumpsys", "deviceidle", "whitelist", "+$pkg"),
            fallbackCmd = listOf("cmd", "deviceidle", "whitelist", "+$pkg"),
        )
        runStep(
            "appops_bg",
            "允许后台运行 (RUN_IN_BACKGROUND)",
            listOf("cmd", "appops", "set", pkg, "RUN_IN_BACKGROUND", "allow"),
        )
        runStep(
            "appops_any_bg",
            "解除后台限制 (RUN_ANY_IN_BACKGROUND)",
            listOf("cmd", "appops", "set", pkg, "RUN_ANY_IN_BACKGROUND", "allow"),
        )
        runStep(
            "appops_wakelock",
            "放行后台唤醒锁 (WAKE_LOCK)",
            listOf("cmd", "appops", "set", pkg, "WAKE_LOCK", "allow"),
        )
        runStep(
            "appops_fgs",
            "放行前台保活服务 (START_FOREGROUND)",
            listOf("cmd", "appops", "set", pkg, "START_FOREGROUND", "allow"),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            runStep(
                "appops_power_exempt",
                "豁免缓存冻结与后台限电 (POWER_RESTRICTIONS)",
                listOf("cmd", "appops", "set", pkg, "SYSTEM_EXEMPT_FROM_POWER_RESTRICTIONS", "allow"),
            )
            runStep(
                "appops_hibernation_exempt",
                "豁免应用休眠 (HIBERNATION)",
                listOf("cmd", "appops", "set", pkg, "SYSTEM_EXEMPT_FROM_HIBERNATION", "allow"),
            )
            runStep(
                "appops_bg_start_exempt",
                "放行后台组件启动 (BG_START_RESTRICTION)",
                listOf("cmd", "appops", "set", pkg, "SYSTEM_EXEMPT_FROM_ACTIVITY_BG_START_RESTRICTION", "allow"),
            )
        }
        runStep(
            "am_active",
            "取消非活跃冻结标记 (am set-inactive false)",
            listOf("am", "set-inactive", pkg, "false"),
        )
        runStep(
            "standby_exempted",
            "设为最高待机豁免桶 (standby-bucket exempted)",
            listOf("am", "set-standby-bucket", pkg, "exempted"),
            fallbackCmd = listOf("am", "set-standby-bucket", pkg, "active"),
        )
        if (appUid > 10000) {
            runStep(
                "netpolicy_whitelist",
                "后台联网白名单 (netpolicy)",
                listOf("cmd", "netpolicy", "add", "restrict-background-whitelist", appUid.toString()),
            )
        }
        if (disablePhantomProcKiller) {
            runStep(
                "phantom_sync_lock",
                "锁定 device_config 防止云端重置子进程上限",
                listOf("device_config", "set_sync_disabled_for_tests", "persistent"),
            )
            runStep(
                "phantom_max_procs",
                "解除幽灵子进程数量上限 (max_phantom_processes)",
                listOf("device_config", "put", "activity_manager", "max_phantom_processes", "2147483647"),
            )
            runStep(
                "phantom_procs",
                "停用子进程限制（防杀 agy / Appine 子进程）",
                listOf("settings", "put", "global", "settings_enable_monitor_phantom_procs", "false"),
            )
        }

        var passed = 0
        for (i in 0 until steps.length()) {
            if (steps.getJSONObject(i).optBoolean("ok")) passed++
        }
        return JSONObject()
            .put("ok", passed > 0)
            .put("passedCount", passed)
            .put("totalCount", steps.length())
            .put("steps", steps)
            .toString()
    }

    private fun execString(cmd: List<String>, timeoutSec: Long = 5): String? {
        val bytes = execBytes(cmd, timeoutSec) ?: return null
        return String(bytes, Charsets.UTF_8)
    }

    private fun execBytes(cmd: List<String>, timeoutSec: Long = 5): ByteArray? {
        var proc: java.lang.Process? = null
        return try {
            val started = ProcessBuilder(cmd).start()
            proc = started
            runCatching { started.outputStream.close() }
            val out = ByteArrayOutputStream()
            val reader = Thread {
                try {
                    started.inputStream.copyTo(out)
                } catch (_: Throwable) {}
            }.apply {
                isDaemon = true
                start()
            }
            val errDrain = Thread {
                try {
                    val buf = ByteArray(2048)
                    while (started.errorStream.read(buf) >= 0) {
                        // Drain stderr to avoid child pipe deadlock.
                    }
                } catch (_: Throwable) {}
            }.apply {
                isDaemon = true
                start()
            }
            val finished = started.waitFor(timeoutSec, TimeUnit.SECONDS)
            if (!finished) {
                started.destroyForcibly()
                runCatching { started.inputStream.close() }
                runCatching { started.errorStream.close() }
                reader.join(500)
                errDrain.join(500)
                return null
            }
            reader.join(1500)
            errDrain.join(500)
            if (reader.isAlive) {
                runCatching { started.inputStream.close() }
                reader.join(500)
                if (reader.isAlive) return null
            }
            if (started.exitValue() == 0) out.toByteArray() else null
        } catch (_: Throwable) {
            runCatching { proc?.destroyForcibly() }
            null
        } finally {
            proc?.let { p ->
                runCatching { p.inputStream.close() }
                runCatching { p.errorStream.close() }
                runCatching { p.outputStream.close() }
            }
        }
    }

    companion object {
        private val SAFE_PACKAGE_REGEX = Regex("^[a-zA-Z][a-zA-Z0-9_.]*$")
        private const val INJECT_MODE_WAIT_FOR_FINISH = 2
        private const val VIRTUAL_DISPLAY_FLAG_SUPPORTS_TOUCH = 1 shl 6
        private const val VIRTUAL_DISPLAY_FLAG_ROTATES_WITH_CONTENT = 1 shl 7
        private const val VIRTUAL_DISPLAY_FLAG_DESTROY_CONTENT_ON_REMOVAL = 1 shl 8
        private const val VIRTUAL_DISPLAY_FLAG_TRUSTED = 1 shl 10
        private const val VIRTUAL_DISPLAY_FLAG_OWN_DISPLAY_GROUP = 1 shl 11
        private const val VIRTUAL_DISPLAY_FLAG_ALWAYS_UNLOCKED = 1 shl 12
        private const val VIRTUAL_DISPLAY_FLAG_TOUCH_FEEDBACK_DISABLED = 1 shl 13
        private const val VIRTUAL_DISPLAY_FLAG_OWN_FOCUS = 1 shl 14
        private const val VIRTUAL_DISPLAY_FLAG_DEVICE_DISPLAY_GROUP = 1 shl 15

        const val DISPLAY_IME_POLICY_LOCAL = 0
        const val DISPLAY_IME_POLICY_FALLBACK_DISPLAY = 1
        const val DISPLAY_IME_POLICY_HIDE = 2
    }
}
