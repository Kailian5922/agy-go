package io.github.kailian5922.agy_go.runtime

import android.content.Context
import android.net.Uri
import android.os.SystemClock
import android.provider.DocumentsContract
import io.github.kailian5922.agy_go.storage.AgyDocumentsProvider
import io.github.kailian5922.agy_go.storage.AndroidSafFsBackend
import io.github.kailian5922.agy_go.storage.SafBridgeServer
import io.github.kailian5922.agy_go.storage.SafMountStore
import org.json.JSONObject
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.File
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Single source of truth for the on-device Antigravity CLI lifecycle on Android.
 *
 * Flutter mirrors events emitted here; all process/installer transitions run on a dedicated worker.
 */
class RuntimeController private constructor(private val context: Context) {

    interface EventListener {
        fun onEvent(event: Map<String, Any?>)
    }

    private val installer = AgyInstaller(context)
    val safMountStore = SafMountStore(context)
    val safBackend = AndroidSafFsBackend(context, safMountStore)
    val safBridgeServer = SafBridgeServer(safBackend)
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "agy-runtime-ctrl") }
    private val restartScheduler = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "agy-auto-restart").apply { isDaemon = true }
    }
    private val quotaWorker = Executors.newSingleThreadExecutor { r -> Thread(r, "agy-quota-worker") }
    private val hubWorker = Executors.newSingleThreadExecutor { r -> Thread(r, "agy-hub-ctrl") }
    private val hubMintWorker = Executors.newSingleThreadExecutor { r -> Thread(r, "agy-hub-mint") }
    private val pluginWorker = Executors.newSingleThreadExecutor { r -> Thread(r, "agy-plugin-worker") }
    private val pluginReadWorker = Executors.newSingleThreadExecutor { r -> Thread(r, "agy-plugin-read") }
    private val activePluginProcesses = ConcurrentHashMap<String, Process>()
    private val cancelledPluginOps = ConcurrentHashMap<String, Boolean>()
    private val listeners = CopyOnWriteArraySet<EventListener>()
    private val logRing = ArrayDeque<String>(MAX_LOG_LINES)
    private val lock = Any()

    @Volatile private var phase: String = "notInstalled"
    @Volatile private var installedVersion: String? = null
    @Volatile private var preferredBackend: RuntimeBackend = loadInitialBackend()
    @Volatile private var executionMode: String = preferredBackend.wireValue
    @Volatile private var port: Int? = null
    @Volatile private var token: String? = null
    @Volatile private var lastError: String? = null
    @Volatile private var authConfig: AgyAuthHelper.AuthConfig = AgyAuthHelper.AuthConfig()
    @Volatile private var executionPolicy: AgyAuthHelper.ExecutionPolicy = AgyAuthHelper.ExecutionPolicy(
        agentMode = prefs.getString(K_AGENT_MODE, "") ?: "",
        toolPermission = prefs.getString(K_TOOL_PERMISSION, "request-review") ?: "request-review",
        artifactReviewPolicy = prefs.getString(K_ARTIFACT_REVIEW, "asks-for-review") ?: "asks-for-review",
        allowNonWorkspaceAccess = prefs.getBoolean(K_ALLOW_NON_WS, false),
        queuedMessages = prefs.getString(K_QUEUED_MESSAGES, "queue") ?: "queue",
        activeMainAgent = AgyAuthHelper.sanitizeMainAgentName(prefs.getString(K_ACTIVE_MAIN_AGENT, "")),
    )
    @Volatile private var phoneStorageEnabled: Boolean = prefs.getBoolean(K_PHONE_STORAGE, false)
    @Volatile private var maintenanceModeEnabled: Boolean = prefs.getBoolean(K_MAINTENANCE_MODE, false)
    @Volatile private var phoneControlEnabled: Boolean = false
    @Volatile private var extraWorkspaceBinds: List<String> = emptyList()
    @Volatile private var preferredWorkingDir: String? = null
    @Volatile private var process: AgyProcess? = null
    private var runGen: Long = 0L
    private var stopGen: Long = 0L
    private var readyAtElapsedMs: Long? = null
    private val autoRestarts = ArrayList<Long>(4)
    private var pendingAutoRestart: ScheduledFuture<*>? = null

    // On-device headless Remote Control daemon (`agy remote-control serve`), if active.
    @Volatile private var remoteControlPhase: String = "stopped"
    @Volatile private var remoteControlConfirmed: Boolean = false
    @Volatile private var remoteControlDeviceName: String? = null
    @Volatile private var remoteControlUrl: String? = null
    @Volatile private var remoteControlError: String? = null
    @Volatile private var remoteControlWarning: String? = null
    @Volatile private var remoteControlProcess: AgyRemoteControlProcess? = null
    @Volatile private var lastRcLogEmitMs: Long = 0L
    private val remoteControlLogRing = ArrayDeque<String>(MAX_RC_LOG_LINES)

    // On-device local official Web UI (`agy --hub --hub-port <port>`), if active.
    @Volatile private var hubPhase: String = "stopped"
    @Volatile private var hubPort: Int? = null
    @Volatile private var hubUrl: String? = null
    @Volatile private var hubError: String? = null
    @Volatile private var hubWarning: String? = null
    @Volatile private var hubProcess: AgyHubProcess? = null
    @Volatile private var lastHubLogEmitMs: Long = 0L
    private var nextHubPreferredPort: Int = AgyHubProcess.DEFAULT_HUB_PORT
    private val hubLogRing = ArrayDeque<String>(MAX_RC_LOG_LINES)

    // Interactive OAuth login helper process (`agy acp --login`), if active.
    private val loginLock = Any()
    @Volatile private var loginProcess: Process? = null
    @Volatile private var loginStdin: BufferedWriter? = null

    // Authoritative live OAuth status from `agy login --status` (null => fall back to disk files).
    @Volatile private var probedOAuthLoggedIn: Boolean? = null
    @Volatile private var lastOAuthProbeAtMs: Long = 0L
    private val oauthProbeInFlight = AtomicBoolean(false)

    private fun loadInitialBackend(): RuntimeBackend {
        RuntimeBackend.fromWireOrNull(prefs.getString(K_RUNTIME_BACKEND, null))?.let { return it }
        if (prefs.contains(K_PREFER_PROOT)) {
            return if (prefs.getBoolean(K_PREFER_PROOT, false)) {
                RuntimeBackend.PROOT
            } else {
                RuntimeBackend.NATIVE_BIONIC
            }
        }
        return AppineRuntime.defaultBackendForDevice(
            appineSupported = installer.isAppineSupportedOnDevice(),
            nativeSupported = installer.nativePlatformForDevice() != null,
            prootSupported = installer.isProotSupportedOnDevice(),
        )
    }

    private fun persistBackendLocked(backend: RuntimeBackend) {
        preferredBackend = backend
        prefs.edit()
            .putString(K_RUNTIME_BACKEND, backend.wireValue)
            .putBoolean(K_PREFER_PROOT, backend == RuntimeBackend.PROOT)
            .apply()
    }

    private fun activeBackendLocked(): RuntimeBackend = when (preferredBackend) {
        RuntimeBackend.APPINE -> if (installer.isAppineInstalled()) RuntimeBackend.APPINE else RuntimeBackend.NATIVE_BIONIC
        RuntimeBackend.PROOT -> if (installer.isProotInstalled()) RuntimeBackend.PROOT else RuntimeBackend.NATIVE_BIONIC
        RuntimeBackend.NATIVE_BIONIC -> RuntimeBackend.NATIVE_BIONIC
    }

    init {
        installer.ensureDirectories()
        refreshInstalledStateLocked()
        remoteControlDeviceName = AgyRemoteControlProcess.readRemoteControlHostname(installer.homeDir)
        val granted = PhoneStorage.isGranted(context)
        if (installer.isInstalled(activeBackendLocked())) {
            scheduleNonBlockingOAuthProbe()
        }
        PhoneStorage.syncShortcuts(installer.homeDir, installer.prootRootfsDir, phoneStorageEnabled && granted)
        val initialBackend = activeBackendLocked()
        val initialStorageOn = phoneStorageEnabled
        val initialPhoneCtrl = phoneControlEnabled
        worker.execute {
            GuestWorkspaceSetup.syncCliPluginBinaries(installer.homeDir)
            GuestWorkspaceSetup.writeInstructions(
                homeDir = installer.homeDir,
                workspaceDir = installer.workspaceDir,
                backend = initialBackend,
                phoneStorageMounted = initialStorageOn && PhoneStorage.isGranted(context),
                phoneControlEnabled = initialPhoneCtrl,
                safMounts = safMountStore.listMounts(),
            )
            if (installer.isAppineSupportedOnDevice() || safMountStore.listMounts().isNotEmpty()) {
                ensureSafBridgeReady()
            }
            emitStatus()
        }
    }

    private fun ensureSafBridgeReady(): Pair<Int, String>? {
        return try {
            val bridgePort = safBridgeServer.ensureStarted()
            bridgePort to safBridgeServer.authToken
        } catch (t: Throwable) {
            appendLog("[saf] failed to start bridge server: ${t.message}", "error")
            null
        }
    }

    fun listSafMounts(): List<Map<String, Any?>> = safMountStore.listMounts().map { it.toMap() }

    fun ensureSafBridgeAsync(callback: (Result<Map<String, Any?>>) -> Unit) {
        worker.execute {
            val pair = ensureSafBridgeReady()
            if (pair != null) {
                emitStatus()
                callback(Result.success(mapOf("port" to pair.first, "token" to pair.second)))
            } else {
                callback(Result.failure(IllegalStateException("无法启动本机 SAF 文件桥接服务")))
            }
        }
    }

    fun registerSafTree(
        treeUri: Uri,
        intentFlags: Int,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        worker.execute {
            try {
                val mount = safMountStore.registerTreeUri(treeUri, intentFlags)
                safBackend.invalidateAllCaches()
                ensureSafBridgeReady()
                val (storageOn, activeBackend, phoneCtrl) = synchronized(lock) {
                    Triple(phoneStorageEnabled, activeBackendLocked(), phoneControlEnabled)
                }
                val mounted = storageOn && PhoneStorage.isGranted(context)
                GuestWorkspaceSetup.writeInstructions(
                    homeDir = installer.homeDir,
                    workspaceDir = installer.workspaceDir,
                    backend = activeBackend,
                    phoneStorageMounted = mounted,
                    phoneControlEnabled = phoneCtrl,
                    safMounts = safMountStore.listMounts(),
                )
                appendLog("[saf] mounted ${mount.displayName} (${mount.authority}) -> ${mount.guestPath}", "system")
                emitStatus()
                callback(Result.success(mount.toMap()))
            } catch (t: Throwable) {
                appendLog("[saf] register failed: ${t.message}", "error")
                callback(Result.failure(t))
            }
        }
    }

    fun removeSafMount(id: String, callback: (Result<Boolean>) -> Unit) {
        worker.execute {
            try {
                val removed = safMountStore.removeMount(id)
                safBackend.invalidateAllCaches()
                if (removed) {
                    val (storageOn, activeBackend, phoneCtrl) = synchronized(lock) {
                        Triple(phoneStorageEnabled, activeBackendLocked(), phoneControlEnabled)
                    }
                    val mounted = storageOn && PhoneStorage.isGranted(context)
                    GuestWorkspaceSetup.writeInstructions(
                        homeDir = installer.homeDir,
                        workspaceDir = installer.workspaceDir,
                        backend = activeBackend,
                        phoneStorageMounted = mounted,
                        phoneControlEnabled = phoneCtrl,
                        safMounts = safMountStore.listMounts(),
                    )
                    appendLog("[saf] unmounted ${SafMountStore.GUEST_ROOT}/$id", "system")
                    emitStatus()
                }
                callback(Result.success(removed))
            } catch (t: Throwable) {
                callback(Result.failure(t))
            }
        }
    }

    fun addListener(listener: EventListener) {
        listeners.add(listener)
    }

    fun removeListener(listener: EventListener) {
        listeners.remove(listener)
    }

    fun statusSnapshot(): Map<String, Any?> = synchronized(lock) {
        val storageGranted = PhoneStorage.isGranted(context)
        val appineInfo = installer.installedInfo(RuntimeBackend.APPINE)
        val nativeInfo = installer.installedInfo(RuntimeBackend.NATIVE_BIONIC)
        val prootInfo = installer.installedInfo(RuntimeBackend.PROOT)
        val rcLogs = synchronized(remoteControlLogRing) { remoteControlLogRing.toList() }
        val hubLogs = synchronized(hubLogRing) { hubLogRing.toList() }
        val rcDeviceName = remoteControlDeviceName
            ?: AgyRemoteControlProcess.readRemoteControlHostname(installer.homeDir)
        val safPort = if (safBridgeServer.isRunning) safBridgeServer.port else null
        val safToken = if (safBridgeServer.isRunning) safBridgeServer.authToken else null
        val hubAlive = hubProcess?.isAlive() == true
        val effectiveHubPhase = if (hubPhase == "running" && !hubAlive) "stopped" else hubPhase
        val effectiveHubPort = if (effectiveHubPhase == "running") hubPort else null
        val effectiveHubUrl = if (effectiveHubPhase == "running") hubUrl else null
        mapOf(
            "phase" to phase,
            "abi" to installer.primaryAbi(),
            "appineSupported" to installer.isAppineSupportedOnDevice(),
            "appineBundled" to installer.isAppineBundledInApk(),
            "appineRootfsBundled" to installer.isAppineRootfsBundledInApk(),
            "appineInstalled" to (appineInfo != null),
            "appineVersion" to appineInfo?.version,
            "appineBinPath" to installer.resolveAppineExecutable()?.absolutePath,
            "appineStorePath" to installer.appineStoreDir.absolutePath,
            "nativeSupported" to (installer.nativePlatformForDevice() != null),
            "nativeInstalled" to (nativeInfo != null),
            "nativeVersion" to nativeInfo?.version,
            "prootSupported" to installer.isProotSupportedOnDevice(),
            "prootBundled" to installer.isProotBundledInApk(),
            "prootInstalled" to (prootInfo != null),
            "prootAvailable" to (prootInfo != null),
            "prootVersion" to prootInfo?.version,
            "preferredBackend" to preferredBackend.wireValue,
            "preferProot" to (preferredBackend == RuntimeBackend.PROOT),
            "executionMode" to executionMode,
            "installedVersion" to installedVersion,
            "workspacePath" to installer.workspaceDir.absolutePath,
            "homePath" to installer.homeDir.absolutePath,
            "binPath" to installer.binDir.absolutePath,
            "prootBinPath" to installer.resolveProotExecutable()?.absolutePath,
            "prootLoaderPath" to installer.resolveProotLoader()?.absolutePath,
            "prootLoader32Path" to installer.resolveProotLoader32()?.absolutePath,
            "prootLibPath" to installer.prootLibDir.absolutePath,
            "prootRootfsPath" to installer.prootRootfsDir.absolutePath,
            "phoneStorageEnabled" to phoneStorageEnabled,
            "maintenanceModeEnabled" to maintenanceModeEnabled,
            "phoneStorageGranted" to storageGranted,
            "phoneStorageMounted" to (phoneStorageEnabled && storageGranted),
            "phoneStoragePath" to PhoneStorage.hostRoot(),
            "safBridgePort" to safPort,
            "safBridgeToken" to safToken,
            "safMounts" to safMountStore.listMounts().map { it.toMap() },
            "port" to port,
            "token" to token,
            "error" to lastError,
            "authMode" to authConfig.mode,
            "oauthLoggedIn" to (probedOAuthLoggedIn ?: AgyAuthHelper.hasOAuthCredentials(installer.homeDir)),
            "activeMainAgent" to executionPolicy.sanitizedMainAgent,
            "remoteControlPhase" to remoteControlPhase,
            "remoteControlConfirmed" to remoteControlConfirmed,
            "remoteControlDeviceName" to rcDeviceName,
            "remoteControlUrl" to remoteControlUrl,
            "remoteControlError" to remoteControlError,
            "remoteControlWarning" to remoteControlWarning,
            "remoteControlLogs" to rcLogs,
            "hubPhase" to effectiveHubPhase,
            "hubPort" to effectiveHubPort,
            "hubUrl" to effectiveHubUrl,
            "hubError" to hubError,
            "hubWarning" to hubWarning,
            "hubLogs" to hubLogs,
        )
    }

    fun recentLogs(): List<String> = synchronized(logRing) { logRing.toList() }

    fun setAuthConfig(mode: String, apiKey: String, baseUrl: String) {
        val cfg: AgyAuthHelper.AuthConfig
        val pol: AgyAuthHelper.ExecutionPolicy
        synchronized(lock) {
            cfg = AgyAuthHelper.AuthConfig(mode = mode, apiKey = apiKey, baseUrl = baseUrl)
            authConfig = cfg
            pol = executionPolicy
        }
        worker.execute {
            runCatching { AgyAuthHelper.applySettings(installer.homeDir, cfg, pol) }
            emitStatus()
            if (cfg.mode == AgyAuthHelper.MODE_OAUTH) {
                probeOAuthStatusAsync(force = true)
            }
        }
        emitStatus()
    }

    fun setExecutionPolicy(
        agentMode: String,
        toolPermission: String,
        artifactReviewPolicy: String,
        allowNonWorkspaceAccess: Boolean,
        queuedMessages: String,
        activeMainAgent: String = "",
    ) {
        val safeAgent = AgyAuthHelper.sanitizeMainAgentName(activeMainAgent)
        val pol: AgyAuthHelper.ExecutionPolicy
        synchronized(lock) {
            pol = AgyAuthHelper.ExecutionPolicy(
                agentMode = agentMode,
                toolPermission = toolPermission,
                artifactReviewPolicy = artifactReviewPolicy,
                allowNonWorkspaceAccess = allowNonWorkspaceAccess,
                queuedMessages = queuedMessages,
                activeMainAgent = safeAgent,
            )
            executionPolicy = pol
            prefs.edit()
                .putString(K_AGENT_MODE, agentMode)
                .putString(K_TOOL_PERMISSION, toolPermission)
                .putString(K_ARTIFACT_REVIEW, artifactReviewPolicy)
                .putBoolean(K_ALLOW_NON_WS, allowNonWorkspaceAccess)
                .putString(K_QUEUED_MESSAGES, queuedMessages)
                .putString(K_ACTIVE_MAIN_AGENT, safeAgent)
                .apply()
        }
        worker.execute {
            runCatching { AgyAuthHelper.applyExecutionPolicy(installer.homeDir, pol) }
            emitStatus()
        }
        emitStatus()
    }

    fun setPreferProot(enabled: Boolean) {
        setRuntimeBackend(if (enabled) RuntimeBackend.PROOT else RuntimeBackend.NATIVE_BIONIC)
    }

    fun setRuntimeBackend(backend: RuntimeBackend) {
        val prevProc: AgyProcess?
        val prevRcProc: AgyRemoteControlProcess?
        val prevHubProc: AgyHubProcess?
        val storageOn: Boolean
        val phoneCtrl: Boolean
        val effectiveBackend: RuntimeBackend
        synchronized(lock) {
            if (preferredBackend == backend) {
                val curBackend = activeBackendLocked()
                val curStorageOn = phoneStorageEnabled
                val curPhoneCtrl = phoneControlEnabled
                worker.execute {
                    GuestWorkspaceSetup.syncCliPluginBinaries(installer.homeDir)
                    GuestWorkspaceSetup.writeInstructions(
                        homeDir = installer.homeDir,
                        workspaceDir = installer.workspaceDir,
                        backend = curBackend,
                        phoneStorageMounted = curStorageOn && PhoneStorage.isGranted(context),
                        phoneControlEnabled = curPhoneCtrl,
                        safMounts = safMountStore.listMounts(),
                    )
                    emitStatus()
                }
                emitStatus()
                return
            }
            if (phase == "installing") {
                persistBackendLocked(backend)
                emitStatus()
                return
            }
            prevProc = if (process?.isAlive() == true || phase == "running" || phase == "starting") {
                detachProcessLocked()
            } else {
                null
            }
            prevRcProc = detachRemoteControlLocked()
            prevHubProc = detachHubLocked()
            persistBackendLocked(backend)
            lastError = null
            refreshInstalledStateLocked()
            effectiveBackend = activeBackendLocked()
            storageOn = phoneStorageEnabled
            phoneCtrl = phoneControlEnabled
        }
        emitStatus()
        worker.execute {
            if (prevHubProc != null) {
                prevHubProc.stop()
                AgyService.setHubActive(context, false)
            }
            if (prevRcProc != null) {
                prevRcProc.stop()
                AgyService.setRemoteControlActive(context, false)
            }
            if (prevProc != null) {
                prevProc.stop()
                AgyService.stopService(context)
            }
            if (effectiveBackend == RuntimeBackend.APPINE) {
                ensureSafBridgeReady()
            }
            GuestWorkspaceSetup.syncCliPluginBinaries(installer.homeDir)
            val mounted = storageOn && PhoneStorage.isGranted(context)
            GuestWorkspaceSetup.writeInstructions(
                homeDir = installer.homeDir,
                workspaceDir = installer.workspaceDir,
                backend = effectiveBackend,
                phoneStorageMounted = mounted,
                phoneControlEnabled = phoneCtrl,
                safMounts = safMountStore.listMounts(),
            )
            emitStatus()
        }
    }

    fun setPhoneStorage(enabled: Boolean) {
        val activeBackend: RuntimeBackend
        val phoneCtrl: Boolean
        synchronized(lock) {
            phoneStorageEnabled = enabled
            prefs.edit().putBoolean(K_PHONE_STORAGE, enabled).apply()
            activeBackend = activeBackendLocked()
            phoneCtrl = phoneControlEnabled
        }
        worker.execute {
            val mounted = enabled && PhoneStorage.isGranted(context)
            PhoneStorage.syncShortcuts(installer.homeDir, installer.prootRootfsDir, mounted)
            GuestWorkspaceSetup.writeInstructions(
                homeDir = installer.homeDir,
                workspaceDir = installer.workspaceDir,
                backend = activeBackend,
                phoneStorageMounted = mounted,
                phoneControlEnabled = phoneCtrl,
                safMounts = safMountStore.listMounts(),
            )
            emitStatus()
        }
        emitStatus()
    }

    fun setWorkspaceBinds(paths: List<String>) {
        synchronized(lock) {
            extraWorkspaceBinds = paths.filter { it.startsWith("/") && !it.contains(':') }.distinct()
        }
    }

    fun setPhoneControlEnabled(enabled: Boolean) {
        val storageOn: Boolean
        val activeBackend: RuntimeBackend
        synchronized(lock) {
            phoneControlEnabled = enabled
            storageOn = phoneStorageEnabled
            activeBackend = activeBackendLocked()
        }
        worker.execute {
            val mounted = storageOn && PhoneStorage.isGranted(context)
            GuestWorkspaceSetup.writeInstructions(
                homeDir = installer.homeDir,
                workspaceDir = installer.workspaceDir,
                backend = activeBackend,
                phoneStorageMounted = mounted,
                phoneControlEnabled = enabled,
                safMounts = safMountStore.listMounts(),
            )
        }
    }

    fun installOrUpdate(forProot: Boolean?) {
        val backend = forProot?.let { if (it) RuntimeBackend.PROOT else RuntimeBackend.NATIVE_BIONIC }
        installOrUpdate(backend = backend)
    }

    fun installOrUpdate(backend: RuntimeBackend? = null) {
        worker.execute {
            val targetBackend: RuntimeBackend
            val prevProc: AgyProcess?
            val prevRcProc: AgyRemoteControlProcess?
            val prevHubProc: AgyHubProcess?
            synchronized(lock) {
                if (phase == "installing") return@execute
                prevProc = if (phase == "running" || phase == "starting") detachProcessLocked() else null
                prevRcProc = detachRemoteControlLocked()
                prevHubProc = detachHubLocked()
                if (backend != null) {
                    persistBackendLocked(backend)
                }
                targetBackend = preferredBackend
                executionMode = targetBackend.wireValue
                phase = "installing"
                lastError = null
            }
            if (prevHubProc != null) {
                prevHubProc.stop()
                AgyService.setHubActive(context, false)
            }
            if (prevRcProc != null) {
                prevRcProc.stop()
                AgyService.setRemoteControlActive(context, false)
            }
            if (prevProc != null) {
                prevProc.stop()
                AgyService.stopService(context)
            }
            emitStatus()

            try {
                val info = installer.installOrUpdate(
                    object : AgyInstaller.ProgressListener {
                        override fun onProgress(stage: String, fraction: Double, detail: String) {
                            emit(
                                mapOf(
                                    "type" to "progress",
                                    "stage" to stage,
                                    "fraction" to fraction,
                                    "detail" to detail,
                                ),
                            )
                        }

                        override fun onLog(line: String) {
                            appendLog(line, "installer")
                        }
                    },
                    backend = targetBackend,
                )
                val storageOn: Boolean
                val phoneCtrl: Boolean
                synchronized(lock) {
                    executionMode = targetBackend.wireValue
                    installedVersion = info.version
                    phase = "installed"
                    lastError = null
                    storageOn = phoneStorageEnabled
                    phoneCtrl = phoneControlEnabled
                }
                if (targetBackend == RuntimeBackend.APPINE) {
                    ensureSafBridgeReady()
                }
                GuestWorkspaceSetup.syncCliPluginBinaries(installer.homeDir)
                GuestWorkspaceSetup.writeInstructions(
                    homeDir = installer.homeDir,
                    workspaceDir = installer.workspaceDir,
                    backend = targetBackend,
                    phoneStorageMounted = storageOn && PhoneStorage.isGranted(context),
                    phoneControlEnabled = phoneCtrl,
                    safMounts = safMountStore.listMounts(),
                )
            } catch (e: Throwable) {
                val msg = e.message ?: e.javaClass.simpleName
                appendLog("[installer] failed: $msg", "error")
                synchronized(lock) {
                    refreshInstalledStateLocked()
                    lastError = msg
                    if (installedVersion == null) phase = "error"
                }
            }
            emitStatus()
        }
    }

    fun checkLatestVersion(callback: (Result<Map<String, Any?>>) -> Unit) {
        worker.execute {
            try {
                val platform = when (preferredBackend) {
                    RuntimeBackend.APPINE -> installer.appinePlatformForDevice() ?: "linux_arm64"
                    RuntimeBackend.PROOT -> installer.prootPlatformForDevice() ?: "linux_arm64"
                    RuntimeBackend.NATIVE_BIONIC -> installer.nativePlatformForDevice() ?: "android_arm64"
                }
                val manifest = installer.fetchManifest(platform)
                callback(
                    Result.success(
                        mapOf(
                            "latestVersion" to manifest.version,
                            "installedVersion" to installedVersion,
                            "platform" to manifest.platform,
                            "updateAvailable" to (installedVersion != null && installedVersion != manifest.version),
                        ),
                    ),
                )
            } catch (e: Throwable) {
                callback(Result.failure(e))
            }
        }
    }

    fun start(
        phoneStorage: Boolean? = null,
        extraBinds: List<String>? = null,
        workingDir: String? = null,
    ) {
        startInternal(
            phoneStorage = phoneStorage,
            extraBinds = extraBinds,
            workingDir = workingDir,
            autoRestartGen = null,
        )
    }

    private fun startInternal(
        phoneStorage: Boolean? = null,
        extraBinds: List<String>? = null,
        workingDir: String? = null,
        autoRestartGen: Long? = null,
    ) {
        worker.execute {
            val targetBackend: RuntimeBackend
            val currentAuth: AgyAuthHelper.AuthConfig
            val currentPolicy: AgyAuthHelper.ExecutionPolicy
            val mountStorage: Boolean
            val binds: List<String>
            val startDir: String?
            val currentGen: Long
            synchronized(lock) {
                if (autoRestartGen != null) {
                    if (runGen != autoRestartGen ||
                        stopGen >= autoRestartGen ||
                        phase != "starting" ||
                        process != null ||
                        maintenanceModeEnabled
                    ) {
                        return@execute
                    }
                } else {
                    if (phoneStorage != null) {
                        phoneStorageEnabled = phoneStorage
                        prefs.edit().putBoolean(K_PHONE_STORAGE, phoneStorage).apply()
                    }
                    if (extraBinds != null) {
                        extraWorkspaceBinds = extraBinds.filter { it.startsWith("/") && !it.contains(':') }.distinct()
                    }
                    if (!workingDir.isNullOrBlank()) {
                        preferredWorkingDir = workingDir.trim()
                    }
                    if (maintenanceModeEnabled) {
                        lastError = "维护模式已开启，请先关闭维护模式后再启动本机引擎。"
                        emitStatus()
                        return@execute
                    }
                    if (phase == "running" && process?.isAlive() == true) {
                        emitStatus()
                        return@execute
                    }
                    if (phase == "installing" || phase == "starting") return@execute
                }
                pendingAutoRestart?.cancel(false)
                pendingAutoRestart = null
                refreshInstalledStateLocked()
                if (installedVersion == null) {
                    lastError = when (preferredBackend) {
                        RuntimeBackend.APPINE -> "Appine Debian 13 环境尚未安装，请先点击安装。"
                        RuntimeBackend.PROOT -> "PRoot Ubuntu 环境尚未安装，请先点击安装。"
                        RuntimeBackend.NATIVE_BIONIC -> "Antigravity CLI 尚未安装。"
                    }
                    phase = "notInstalled"
                    emitStatus()
                    return@execute
                }
                currentGen = ++runGen
                readyAtElapsedMs = null
                phase = "starting"
                lastError = null
                port = null
                token = null
                targetBackend = activeBackendLocked()
                currentAuth = authConfig
                currentPolicy = executionPolicy
                mountStorage = phoneStorageEnabled && PhoneStorage.isGranted(context)
                binds = extraWorkspaceBinds
                startDir = preferredWorkingDir
            }
            // Prepare PhoneController OUTSIDE RuntimeController.lock to avoid AB-BA deadlock.
            val phoneCtrl = io.github.kailian5922.agy_go.phone.PhoneController.get(context).prepareForEngineLaunch()
            val stillStarting = synchronized(lock) {
                phoneControlEnabled = phoneCtrl
                runGen == currentGen &&
                    stopGen < currentGen &&
                    !maintenanceModeEnabled &&
                    phase == "starting" &&
                    targetBackend == activeBackendLocked()
            }
            if (!stillStarting) {
                emitStatus()
                return@execute
            }
            if (phoneStorageEnabled && !mountStorage) {
                appendLog("[runtime] phone storage requested but permission not granted", "system")
            }
            val safBridge = if (targetBackend == RuntimeBackend.APPINE) ensureSafBridgeReady() else null
            emitStatus()

            var launchedProc: AgyProcess? = null
            try {
                lateinit var proc: AgyProcess
                proc = AgyProcess(
                    context = context,
                    installer = installer,
                    authConfig = currentAuth,
                    executionPolicy = currentPolicy,
                    backend = targetBackend,
                    phoneStorageMounted = mountStorage,
                    extraWorkspaceBinds = binds,
                    phoneControlEnabled = phoneCtrl,
                    initialWorkingDir = startDir,
                    safBridgePort = safBridge?.first,
                    safBridgeToken = safBridge?.second,
                    safMounts = safMountStore.listMounts(),
                    listener = object : AgyProcess.Listener {
                        override fun onLog(line: String, stream: String) {
                            appendLog(line, stream)
                        }

                        override fun onReady(port: Int, token: String, executionMode: String) {
                            val isActive = synchronized(lock) {
                                if (this@RuntimeController.process !== proc) return@synchronized false
                                this@RuntimeController.port = port
                                this@RuntimeController.token = token
                                this@RuntimeController.executionMode = executionMode
                                readyAtElapsedMs = SystemClock.elapsedRealtime()
                                phase = "running"
                                lastError = null
                                true
                            }
                            if (!isActive) return
                            AgyService.startForegroundService(
                                context,
                                "Antigravity CLI running ($executionMode · :$port)",
                            )
                            emitStatus()
                            scheduleNonBlockingOAuthProbe()
                        }

                        override fun onOAuthUrl(url: String) {
                            emit(mapOf("type" to "oauthUrl", "url" to url))
                        }

                        override fun onExit(code: Int, expected: Boolean) {
                            appendLog("[runtime] agy exited (code=$code, expected=$expected)", "system")
                            var scheduledDelayMs: Long? = null
                            var lastUptimeMs = 0L
                            var stopService = false
                            val excerpt = recentFailureExcerpt()
                            val handled = synchronized(lock) {
                                if (this@RuntimeController.process !== proc) return@synchronized false
                                process = null
                                port = null
                                token = null
                                val now = SystemClock.elapsedRealtime()
                                val isExpectedStop = expected || stopGen >= currentGen
                                val upMs = readyAtElapsedMs?.let { now - it }
                                readyAtElapsedMs = null
                                val delayMs = RuntimeAutoRestartPolicy.autoRestartDelay(
                                    exitCode = code,
                                    uptimeMs = upMs,
                                    recentRestarts = autoRestarts,
                                    nowMs = now,
                                    expected = isExpectedStop,
                                    maintenanceMode = maintenanceModeEnabled,
                                )
                                if (delayMs != null) {
                                    RuntimeAutoRestartPolicy.pruneWindow(autoRestarts, now)
                                    autoRestarts.add(now)
                                    phase = "starting"
                                    lastError = null
                                    scheduledDelayMs = delayMs
                                    lastUptimeMs = upMs ?: 0L
                                    pendingAutoRestart?.cancel(false)
                                    pendingAutoRestart = restartScheduler.schedule(
                                        { startInternal(autoRestartGen = currentGen) },
                                        delayMs,
                                        TimeUnit.MILLISECONDS,
                                    )
                                } else if (isExpectedStop) {
                                    refreshInstalledStateLocked()
                                    stopService = true
                                } else {
                                    phase = "error"
                                    lastError = if (excerpt.isNullOrBlank()) {
                                        "agy exited unexpectedly with code $code"
                                    } else {
                                        "agy exited unexpectedly with code $code: $excerpt"
                                    }
                                    stopService = true
                                }
                                true
                            }
                            if (!handled) return
                            val delayMs = scheduledDelayMs
                            if (delayMs != null) {
                                appendLog(
                                    "[runtime] killed externally (code=$code, uptime=${lastUptimeMs / 1000}s); auto-restarting in ${delayMs / 1000}s",
                                    "system",
                                )
                                AgyService.startForegroundService(
                                    context,
                                    "本机引擎意外退出，${delayMs / 1000}s 后自动恢复…",
                                )
                                emitStatus()
                                return
                            }
                            if (stopService) {
                                AgyService.stopService(context)
                            }
                            emitStatus()
                        }
                    },
                )
                launchedProc = proc
                val committed = synchronized(lock) {
                    if (runGen != currentGen ||
                        stopGen >= currentGen ||
                        maintenanceModeEnabled ||
                        phase != "starting" ||
                        targetBackend != activeBackendLocked()
                    ) {
                        false
                    } else {
                        process = proc
                        true
                    }
                }
                if (!committed) {
                    emitStatus()
                    return@execute
                }
                proc.start()
            } catch (e: Throwable) {
                val msg = e.message ?: e.javaClass.simpleName
                appendLog("[runtime] start failed: $msg", "error")
                val wasActive = synchronized(lock) {
                    if (launchedProc != null && process !== launchedProc) return@synchronized false
                    process = null
                    port = null
                    token = null
                    readyAtElapsedMs = null
                    phase = "error"
                    lastError = msg
                    true
                }
                if (wasActive) {
                    AgyService.stopService(context)
                    emitStatus()
                }
            }
        }
    }

    fun stop() {
        worker.execute {
            stopLoginProcess()
            val (prevProc, prevRcProc, prevHubProc) = synchronized(lock) {
                val p = detachProcessLocked()
                val rc = detachRemoteControlLocked()
                val hub = detachHubLocked()
                refreshInstalledStateLocked()
                Triple(p, rc, hub)
            }
            prevHubProc?.stop()
            AgyService.setHubActive(context, false)
            prevRcProc?.stop()
            AgyService.setRemoteControlActive(context, false)
            prevProc?.stop()
            AgyService.stopService(context)
            emitStatus()
        }
    }

    /**
     * Restarts ONLY the `agy acp` child process so its in-memory conversation/summary
     * cache and plugin/auth state reload fresh disk updates written by a sibling local
     * `agy --hub` process, while keeping `hubProcess`, `remoteControlProcess`, and
     * [AgyService] untouched.
     */
    fun restartAcp(onComplete: (() -> Unit)? = null) {
        worker.execute {
            val (prevProc, shouldStart) = synchronized(lock) {
                val activeOrStarting = process != null || phase == "running" || phase == "starting"
                if (maintenanceModeEnabled || phase == "installing" || !activeOrStarting) {
                    Pair(null, false)
                } else {
                    val p = detachProcessLocked()
                    refreshInstalledStateLocked()
                    Pair(p, installedVersion != null)
                }
            }
            if (prevProc != null) {
                appendLog("[runtime] restarting agy acp to sync disk state (preserving hub)", "system")
                prevProc.stop()
            }
            emitStatus()
            if (shouldStart) {
                startInternal(autoRestartGen = null)
            }
            onComplete?.invoke()
        }
    }

    /**
     * Fast non-reentrant process reap invoked from [AgyService.onTaskRemoved] when the user
     * swipes AGY Go out of Android Recents. Detaches all managed processes immediately and
     * terminates their process trees with a tight grace window so no orphan PRoot/Appine/agy
     * processes survive app dismissal.
     */
    fun onAppTaskRemoved() {
        reapManagedProcessesFast(reason = "taskRemoved")
    }

    /**
     * Fast non-reentrant cleanup invoked from [AgyService.onDestroy] without calling back into
     * [AgyService.stopService].
     */
    fun onServiceDestroyed() {
        reapManagedProcessesFast(reason = "serviceDestroyed")
    }

    private fun reapManagedProcessesFast(reason: String) {
        val (prevProc, prevRcProc, prevHubProc) = synchronized(lock) {
            val p = detachProcessLocked()
            val rc = detachRemoteControlLocked()
            val hub = detachHubLocked()
            if (p != null || rc != null || hub != null) {
                refreshInstalledStateLocked()
            }
            Triple(p, rc, hub)
        }
        val loginProcActive = synchronized(loginLock) { loginProcess != null }
        if (prevProc == null && prevRcProc == null && prevHubProc == null && !loginProcActive) return
        appendLog("[runtime] reaping managed processes ($reason)", "system")
        // Execute teardown on a short-lived daemon thread with bounded wait so we never block
        // Android's main looper ANR watchdog while still reaping before the process exits.
        val reaperThread = Thread({
            runCatching { stopLoginProcess() }
            runCatching { prevHubProc?.stop(graceMs = FAST_REAP_GRACE_MS) }
            runCatching { prevRcProc?.stop(graceMs = FAST_REAP_GRACE_MS) }
            runCatching { prevProc?.stop(graceMs = FAST_REAP_GRACE_MS) }
        }, "agy-reap-$reason").apply { isDaemon = true }
        reaperThread.start()
        runCatching { reaperThread.join(FAST_REAP_JOIN_MS) }
        emitStatus()
    }

    fun reset(keepHome: Boolean) {
        worker.execute {
            stopLoginProcess()
            val (prevProc, prevRcProc, prevHubProc) = synchronized(lock) {
                Triple(detachProcessLocked(), detachRemoteControlLocked(), detachHubLocked())
            }
            prevHubProc?.stop()
            AgyService.setHubActive(context, false)
            prevRcProc?.stop()
            AgyService.setRemoteControlActive(context, false)
            prevProc?.stop()
            installer.resetRuntime(keepHome = keepHome)
            synchronized(lock) {
                refreshInstalledStateLocked()
                lastError = null
            }
            AgyService.stopService(context)
            appendLog("[runtime] reset completed (keepHome=$keepHome)", "system")
            emitStatus()
        }
    }

    /**
     * Starts a single managed on-device `agy remote-control serve` tunnel under [AgyService]
     * so the user can open https://antigravity.google.com via Chrome Custom Tabs or from a PC.
     */
    fun startRemoteControl() {
        worker.execute {
            val targetBackend: RuntimeBackend
            val currentAuth: AgyAuthHelper.AuthConfig
            val mountStorage: Boolean
            val binds: List<String>
            val startDir: String?
            synchronized(lock) {
                if (remoteControlPhase == "running" && remoteControlProcess?.isAlive() == true) {
                    emitStatus()
                    return@execute
                }
                if (remoteControlPhase == "starting") {
                    emitStatus()
                    return@execute
                }
                if (phase == "installing") {
                    remoteControlPhase = "error"
                    remoteControlError = "正在安装或更新 Antigravity CLI，请稍后再试。"
                    emitStatus()
                    return@execute
                }
                if (authConfig.mode == AgyAuthHelper.MODE_GEMINI_API_KEY) {
                    remoteControlPhase = "error"
                    remoteControlUrl = null
                    remoteControlError = "Remote Control 仅支持 Google 账号登录，请先在「本机引擎」切换为 Google 账号认证。"
                    emitStatus()
                    return@execute
                }
                val info = installer.installedInfo(preferredBackend)
                if (info == null) {
                    remoteControlPhase = "error"
                    remoteControlUrl = null
                    remoteControlError = when (preferredBackend) {
                        RuntimeBackend.APPINE -> "Appine Debian 13 环境尚未安装，请先在「本机引擎」安装并登录。"
                        RuntimeBackend.PROOT -> "PRoot Ubuntu 环境尚未安装，请先在「本机引擎」安装并登录。"
                        RuntimeBackend.NATIVE_BIONIC -> "Antigravity CLI 尚未安装，请先在「本机引擎」安装并登录。"
                    }
                    emitStatus()
                    return@execute
                }
                targetBackend = activeBackendLocked()
                if (targetBackend == RuntimeBackend.NATIVE_BIONIC &&
                    (!installer.agyBinary.exists() || !installer.agyBinary.canExecute())
                ) {
                    remoteControlPhase = "error"
                    remoteControlUrl = null
                    remoteControlError = "本机 agy 可执行文件缺失，请在「本机引擎」重新安装。"
                    emitStatus()
                    return@execute
                }
                remoteControlPhase = "starting"
                remoteControlConfirmed = false
                remoteControlUrl = null
                remoteControlError = null
                remoteControlWarning = null
                lastRcLogEmitMs = 0L
                synchronized(remoteControlLogRing) { remoteControlLogRing.clear() }
                currentAuth = authConfig
                mountStorage = phoneStorageEnabled && PhoneStorage.isGranted(context)
                binds = extraWorkspaceBinds
                startDir = preferredWorkingDir
            }

            AgyService.setRemoteControlActive(context, true)
            val safBridge = if (targetBackend == RuntimeBackend.APPINE) ensureSafBridgeReady() else null
            emitStatus()

            var launchedProc: AgyRemoteControlProcess? = null
            try {
                lateinit var proc: AgyRemoteControlProcess
                proc = AgyRemoteControlProcess(
                    context = context,
                    installer = installer,
                    authConfig = currentAuth,
                    backend = targetBackend,
                    phoneStorageMounted = mountStorage,
                    extraWorkspaceBinds = binds,
                    initialWorkingDir = startDir,
                    safBridgePort = safBridge?.first,
                    safBridgeToken = safBridge?.second,
                    listener = object : AgyRemoteControlProcess.Listener {
                        override fun onLog(line: String, stream: String) {
                            appendLog(line, stream)
                            appendRemoteControlLog("[$stream] $line")
                            val shouldPush = synchronized(lock) {
                                if (remoteControlProcess !== proc) return@synchronized false
                                val now = System.currentTimeMillis()
                                if (now - lastRcLogEmitMs >= RC_LOG_STATUS_THROTTLE_MS) {
                                    lastRcLogEmitMs = now
                                    true
                                } else {
                                    false
                                }
                            }
                            if (shouldPush) emitStatus()
                        }

                        override fun onReady(url: String, confirmed: Boolean, deviceName: String?) {
                            val active = synchronized(lock) {
                                if (remoteControlProcess !== proc) return@synchronized false
                                remoteControlPhase = "running"
                                remoteControlConfirmed = confirmed
                                if (!deviceName.isNullOrBlank()) {
                                    remoteControlDeviceName = deviceName
                                }
                                remoteControlUrl = url
                                remoteControlError = null
                                true
                            }
                            if (active) emitStatus()
                        }

                        override fun onConnectionChanged(
                            confirmed: Boolean,
                            url: String?,
                            deviceName: String?,
                        ) {
                            val active = synchronized(lock) {
                                if (remoteControlProcess !== proc) return@synchronized false
                                remoteControlConfirmed = confirmed
                                if (!url.isNullOrBlank()) {
                                    remoteControlUrl = url
                                }
                                if (!deviceName.isNullOrBlank()) {
                                    remoteControlDeviceName = deviceName
                                }
                                if (confirmed) {
                                    remoteControlWarning = null
                                }
                                true
                            }
                            if (active) emitStatus()
                        }

                        override fun onWarning(message: String?) {
                            val changed = synchronized(lock) {
                                if (remoteControlProcess !== proc) return@synchronized false
                                if (remoteControlWarning == message) return@synchronized false
                                remoteControlWarning = message
                                true
                            }
                            if (changed) emitStatus()
                        }

                        override fun onExit(code: Int, expected: Boolean, lastError: String?) {
                            appendLog("[remote-control] exited (code=$code, expected=$expected)", "system")
                            appendRemoteControlLog("[system] exited (code=$code, expected=$expected)")
                            val wasActive = synchronized(lock) {
                                if (remoteControlProcess !== proc) return@synchronized false
                                remoteControlProcess = null
                                remoteControlConfirmed = false
                                remoteControlUrl = null
                                remoteControlWarning = null
                                if (expected) {
                                    remoteControlPhase = "stopped"
                                    remoteControlError = null
                                } else {
                                    remoteControlPhase = "error"
                                    remoteControlError = lastError
                                        ?: "Remote Control 隧道已退出（exit $code），请查看下方隧道日志或确认 Google 登录状态。"
                                }
                                true
                            }
                            if (!wasActive) return
                            AgyService.setRemoteControlActive(context, false)
                            emitStatus()
                        }
                    },
                )
                launchedProc = proc
                val committed = synchronized(lock) {
                    if (remoteControlPhase != "starting") {
                        false
                    } else {
                        remoteControlProcess = proc
                        true
                    }
                }
                if (!committed) {
                    AgyService.setRemoteControlActive(context, false)
                    emitStatus()
                    return@execute
                }
                proc.start()
            } catch (e: Throwable) {
                val msg = e.message ?: e.javaClass.simpleName
                appendLog("[remote-control] start failed: $msg", "error")
                appendRemoteControlLog("[error] start failed: $msg")
                val wasActive = synchronized(lock) {
                    if (launchedProc != null && remoteControlProcess !== launchedProc) return@synchronized false
                    remoteControlProcess = null
                    remoteControlPhase = "error"
                    remoteControlConfirmed = false
                    remoteControlUrl = null
                    remoteControlError = msg
                    remoteControlWarning = null
                    true
                }
                if (wasActive) {
                    AgyService.setRemoteControlActive(context, false)
                    emitStatus()
                }
            }
        }
    }

    fun stopRemoteControl() {
        worker.execute {
            val prevRcProc = synchronized(lock) { detachRemoteControlLocked() }
            prevRcProc?.stop()
            AgyService.setRemoteControlActive(context, false)
            appendLog("[remote-control] stopped", "system")
            emitStatus()
        }
    }

    /**
     * Starts an on-device `agy --hub --hub-port <port>` local Web UI server under [AgyService].
     * Launched on demand to conserve mobile RAM when idle.
     */
    fun startHub(
        preferredPort: Int = AgyHubProcess.DEFAULT_HUB_PORT,
        workingDir: String? = null,
    ) {
        hubWorker.execute {
            val targetBackend: RuntimeBackend
            val currentAuth: AgyAuthHelper.AuthConfig
            val mountStorage: Boolean
            val binds: List<String>
            val startDir: String?
            val effectivePreferredPort: Int
            synchronized(lock) {
                if (hubPhase == "running" && hubProcess?.isAlive() == true) {
                    emitStatus()
                    return@execute
                }
                if (hubPhase == "starting" && hubProcess?.isAlive() == true) {
                    emitStatus()
                    return@execute
                }
                if (phase == "installing") {
                    hubPhase = "error"
                    hubError = "正在安装或更新 Antigravity CLI，请稍后再试。"
                    emitStatus()
                    return@execute
                }
                val info = installer.installedInfo(preferredBackend)
                if (info == null) {
                    hubPhase = "error"
                    hubPort = null
                    hubUrl = null
                    hubError = when (preferredBackend) {
                        RuntimeBackend.APPINE -> "Appine Debian 13 环境尚未安装，请先在「本机引擎」完成安装。"
                        RuntimeBackend.PROOT -> "PRoot Ubuntu 环境尚未安装，请先在「本机引擎」完成安装。"
                        RuntimeBackend.NATIVE_BIONIC -> "Antigravity CLI 尚未安装，请先在「本机引擎」完成安装。"
                    }
                    emitStatus()
                    return@execute
                }
                targetBackend = activeBackendLocked()
                if (targetBackend == RuntimeBackend.NATIVE_BIONIC &&
                    (!installer.agyBinary.exists() || !installer.agyBinary.canExecute())
                ) {
                    hubPhase = "error"
                    hubPort = null
                    hubUrl = null
                    hubError = "本机 agy 可执行文件缺失，请在「本机引擎」重新安装。"
                    emitStatus()
                    return@execute
                }
                hubPhase = "starting"
                hubPort = null
                hubUrl = null
                hubError = null
                hubWarning = null
                lastHubLogEmitMs = 0L
                synchronized(hubLogRing) { hubLogRing.clear() }
                currentAuth = authConfig
                mountStorage = phoneStorageEnabled && PhoneStorage.isGranted(context)
                binds = extraWorkspaceBinds
                startDir = workingDir?.trim()?.takeIf { it.startsWith("/") } ?: preferredWorkingDir
                // Rotate default port (4400..4499) on every fresh Hub launch so Android WebView
                // gets a brand-new browser origin with zero stale cookies, HTTP/1.1 keep-alive
                // sockets, or cached JS/storage state from a previously stopped Hub process.
                if (preferredPort == AgyHubProcess.DEFAULT_HUB_PORT) {
                    effectivePreferredPort = nextHubPreferredPort
                    nextHubPreferredPort = AgyHubProcess.nextRotatedHubPort(nextHubPreferredPort)
                } else {
                    effectivePreferredPort = preferredPort
                }
            }

            AgyService.setHubActive(context, true)
            val safBridge = if (targetBackend == RuntimeBackend.APPINE) ensureSafBridgeReady() else null
            emitStatus()

            var launchedProc: AgyHubProcess? = null
            try {
                lateinit var proc: AgyHubProcess
                proc = AgyHubProcess(
                    context = context,
                    installer = installer,
                    authConfig = currentAuth,
                    backend = targetBackend,
                    phoneStorageMounted = mountStorage,
                    extraWorkspaceBinds = binds,
                    initialWorkingDir = startDir,
                    preferredPort = effectivePreferredPort,
                    safBridgePort = safBridge?.first,
                    safBridgeToken = safBridge?.second,
                    listener = object : AgyHubProcess.Listener {
                        override fun onLog(line: String, stream: String) {
                            appendLog(line, stream)
                            appendHubLog("[$stream] $line")
                            val shouldPush = synchronized(lock) {
                                if (hubProcess !== proc) return@synchronized false
                                val now = System.currentTimeMillis()
                                if (now - lastHubLogEmitMs >= RC_LOG_STATUS_THROTTLE_MS) {
                                    lastHubLogEmitMs = now
                                    true
                                } else {
                                    false
                                }
                            }
                            if (shouldPush) emitStatus()
                        }

                        override fun onReady(port: Int, url: String) {
                            val active = synchronized(lock) {
                                if (hubProcess !== proc) return@synchronized false
                                hubPhase = "running"
                                hubPort = port
                                hubUrl = url
                                hubError = null
                                true
                            }
                            if (active) emitStatus()
                        }

                        override fun onWarning(message: String?) {
                            val changed = synchronized(lock) {
                                if (hubProcess !== proc) return@synchronized false
                                if (hubWarning == message) return@synchronized false
                                hubWarning = message
                                true
                            }
                            if (changed) emitStatus()
                        }

                        override fun onExit(code: Int, expected: Boolean, lastError: String?) {
                            appendLog("[hub] exited (code=$code, expected=$expected)", "system")
                            appendHubLog("[system] exited (code=$code, expected=$expected)")
                            val wasActive = synchronized(lock) {
                                if (hubProcess !== proc) return@synchronized false
                                hubProcess = null
                                hubPort = null
                                hubUrl = null
                                hubWarning = null
                                if (expected) {
                                    hubPhase = "stopped"
                                    hubError = null
                                } else {
                                    hubPhase = "error"
                                    hubError = lastError
                                        ?: "本地官方网页版已退出（exit $code），请查看日志或确认 agy CLI 已升级至 v1.6.0+。"
                                }
                                true
                            }
                            if (!wasActive) return
                            AgyService.setHubActive(context, false)
                            emitStatus()
                        }
                    },
                )
                launchedProc = proc
                val committed = synchronized(lock) {
                    if (hubPhase != "starting") {
                        false
                    } else {
                        hubProcess = proc
                        true
                    }
                }
                if (!committed) {
                    AgyService.setHubActive(context, false)
                    emitStatus()
                    return@execute
                }
                proc.start()
            } catch (e: Throwable) {
                val msg = e.message ?: e.javaClass.simpleName
                appendLog("[hub] start failed: $msg", "error")
                appendHubLog("[error] start failed: $msg")
                val wasActive = synchronized(lock) {
                    if (launchedProc != null && hubProcess !== launchedProc) return@synchronized false
                    hubProcess = null
                    hubPhase = "error"
                    hubPort = null
                    hubUrl = null
                    hubError = msg
                    hubWarning = null
                    true
                }
                if (wasActive) {
                    AgyService.setHubActive(context, false)
                    emitStatus()
                }
            }
        }
    }

    fun stopHub(onComplete: (() -> Unit)? = null) {
        hubWorker.execute {
            try {
                val prevHubProc = synchronized(lock) { detachHubLocked() }
                if (prevHubProc != null) {
                    appendHubLog("[system] [hub] stopping")
                }
                // Emit `stopped` immediately so Flutter never observes stale `hubPhase == running`
                // while ProcessReaper terminates the Appine/agy process tree and releases the port.
                emitStatus()
                prevHubProc?.stop()
                AgyService.setHubActive(context, false)
                appendLog("[hub] stopped", "system")
                appendHubLog("[system] [hub] stopped")
                emitStatus()
            } finally {
                onComplete?.invoke()
            }
        }
    }

    /**
     * Mints a fresh `http://localhost:<port>/...#t=<token>` URL on a dedicated background worker
     * thread for the currently running local `agy --hub` process so it never blocks behind slow
     * quota fetches or `agy conversations list` scans on `quotaWorker`.
     */
    fun mintHubUrl(
        route: String? = null,
        hostTheme: String? = null,
        workspaceUri: String? = null,
        callback: (Result<String?>) -> Unit,
    ) {
        hubMintWorker.execute {
            try {
                val proc = synchronized(lock) {
                    hubProcess?.takeIf { it.isAlive() && hubPhase == "running" }
                }
                if (proc == null) {
                    callback(Result.success(null))
                    return@execute
                }
                val url = proc.mintFreshUrl(
                    route = route,
                    hostTheme = hostTheme,
                    workspaceUri = workspaceUri,
                )
                callback(Result.success(url))
            } catch (t: Throwable) {
                callback(Result.failure(t))
            }
        }
    }

    fun scanEmptyConversations(
        excludeIds: List<String>,
        knownNonEmptyIds: List<String>,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        quotaWorker.execute {
            try {
                val (currentAuth, activeBackend) = synchronized(lock) {
                    authConfig to activeBackendLocked()
                }
                val res = ConversationCleaner.scanEmptyConversations(
                    context = context,
                    installer = installer,
                    authConfig = currentAuth,
                    backend = activeBackend,
                    excludeIds = excludeIds.toSet(),
                    knownNonEmptyIds = knownNonEmptyIds.toSet(),
                )
                callback(
                    Result.success(
                        mapOf(
                            "emptyIds" to res.emptyIds,
                            "totalDiscovered" to res.totalDiscovered,
                            "skippedNonEmpty" to res.skippedNonEmpty,
                        ),
                    ),
                )
            } catch (e: Throwable) {
                callback(Result.failure(e))
            }
        }
    }

    fun cleanConversations(
        sessionIds: List<String>,
        onlyEmpty: Boolean,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        quotaWorker.execute {
            var restartedRemoteControl = false
            try {
                val (currentAuth, activeBackend, pausedRc) = synchronized(lock) {
                    val rcRunning = remoteControlProcess?.isAlive() == true &&
                        (remoteControlPhase == "running" || remoteControlPhase == "starting")
                    val detachedRc = if (rcRunning && sessionIds.isNotEmpty()) {
                        detachRemoteControlLocked()
                    } else {
                        null
                    }
                    Triple(
                        authConfig,
                        activeBackendLocked(),
                        detachedRc,
                    )
                }
                if (pausedRc != null) {
                    // Stop Remote Control daemon BEFORE pruning conversation_summaries.db and
                    // agyhub_summaries_proto.pb so its in-memory summary cache cannot overwrite
                    // our disk cleanup or keep serving stale Untitled Conversations to the Web UI.
                    pausedRc.stop()
                    restartedRemoteControl = true
                }
                val res = ConversationCleaner.clean(
                    context = context,
                    installer = installer,
                    authConfig = currentAuth,
                    backend = activeBackend,
                    sessionIds = sessionIds,
                    onlyEmpty = onlyEmpty,
                )
                if (restartedRemoteControl) {
                    startRemoteControl()
                }
                callback(
                    Result.success(
                        mapOf(
                            "requested" to res.requested,
                            "cleanedCount" to res.cleanedIds.size,
                            "cleanedIds" to res.cleanedIds,
                            "skippedNonEmpty" to res.skippedNonEmpty,
                            "cliExitCode" to res.cliExitCode,
                            "output" to res.output,
                            "restartedRemoteControl" to restartedRemoteControl,
                        ),
                    ),
                )
            } catch (e: Throwable) {
                if (restartedRemoteControl) {
                    runCatching { startRemoteControl() }
                }
                callback(Result.failure(e))
            }
        }
    }

    fun runScheduledPromptSync(
        taskId: String,
        name: String,
        prompt: String,
        workspacePath: String,
        permissionWire: String,
    ): ScheduledTaskRunner.RunResult {
        val (currentAuth, activeBackend, storageOn, binds) = synchronized(lock) {
            listOf(authConfig, activeBackendLocked(), phoneStorageEnabled, extraWorkspaceBinds)
        }
        val mounted = (storageOn as Boolean) && PhoneStorage.isGranted(context)
        val backendEnum = activeBackend as RuntimeBackend
        val safBridge = if (backendEnum == RuntimeBackend.APPINE) ensureSafBridgeReady() else null
        @Suppress("UNCHECKED_CAST")
        return ScheduledTaskRunner.runPromptOnce(
            context = context,
            installer = installer,
            authConfig = currentAuth as AgyAuthHelper.AuthConfig,
            backend = backendEnum,
            phoneStorageMounted = mounted,
            extraWorkspaceBinds = binds as List<String>,
            taskId = taskId,
            name = name,
            prompt = prompt,
            workspacePath = workspacePath,
            permissionWire = permissionWire,
            safBridgePort = safBridge?.first,
            safBridgeToken = safBridge?.second,
        )
    }

    fun runScheduledPrompt(
        taskId: String,
        name: String,
        prompt: String,
        workspacePath: String,
        permissionWire: String,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        quotaWorker.execute {
            try {
                val res = runScheduledPromptSync(
                    taskId = taskId,
                    name = name,
                    prompt = prompt,
                    workspacePath = workspacePath,
                    permissionWire = permissionWire,
                )
                callback(Result.success(res.toMap()))
            } catch (e: Throwable) {
                callback(Result.failure(e))
            }
        }
    }

    fun syncSchedules(tasks: List<Map<String, Any?>>) {
        ScheduledTaskRunner.syncAlarms(context, tasks)
    }

    fun takeScheduleRunLogs(): List<Map<String, Any?>> =
        ScheduledTaskRunner.takeBackgroundRuns(context)

    /**
     * Runs `agy acp --login` in headless SSH-style URL loop mode so the user can sign in with
     * their Google account via the system browser and paste back the authorization code.
     */
    fun startOAuthLogin() {
        worker.execute {
            val activeBackend = synchronized(lock) { activeBackendLocked() }
            if (!installer.isInstalled(activeBackend)) {
                appendLog("[auth] cannot login: agy binary not installed ($activeBackend)", "error")
                return@execute
            }
            stopLoginProcess()
            try {
                val loginEnv = listOf(
                    "SSH_CONNECTION=127.0.0.1 0 127.0.0.1 22",
                    "NO_BROWSER=1",
                )
                val cmd = when (activeBackend) {
                    RuntimeBackend.APPINE -> AgyProcess.buildAppineCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = loginEnv,
                        guestArgs = listOf(AppineRuntime.GUEST_AGY_PATH, "acp", "--login"),
                    )
                    RuntimeBackend.PROOT -> AgyProcess.buildProotCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = loginEnv,
                        guestArgs = listOf(installer.resolveProotAgyGuestPath(), "acp", "--login"),
                    )
                    RuntimeBackend.NATIVE_BIONIC -> listOf(
                        installer.agyBinary.absolutePath,
                        "acp",
                        "--login",
                    )
                }
                val pb = ProcessBuilder(cmd).apply {
                    directory(installer.workspaceDir)
                    redirectErrorStream(true)
                    val env = environment()
                    env["HOME"] = installer.homeDir.absolutePath
                    env["SHELL"] = if (activeBackend.isLinuxContainer) "/bin/sh" else "/system/bin/sh"
                    env["TMPDIR"] = File(context.cacheDir, "tmp").apply { mkdirs() }.absolutePath
                    env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
                    env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
                    env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
                    env["ANTIGRAVITY_APP_DATA_DIR"] = File(installer.homeDir, ".gemini/antigravity-cli").absolutePath
                    env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
                    env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "true"
                    env["SSH_CONNECTION"] = "127.0.0.1 0 127.0.0.1 22"
                    env["NO_BROWSER"] = "1"
                    if (activeBackend == RuntimeBackend.PROOT) {
                        AgyProcess.applyProotHostEnvironment(context, installer, env)
                    }
                }
                val proc = pb.start()
                val stdinWriter = BufferedWriter(OutputStreamWriter(proc.outputStream, Charsets.UTF_8))
                synchronized(loginLock) {
                    loginProcess = proc
                    loginStdin = stdinWriter
                }
                appendLog("[auth] started agy acp --login (${activeBackend.wireValue})", "system")

                Thread({
                    try {
                        BufferedReader(InputStreamReader(proc.inputStream, Charsets.UTF_8)).use { reader ->
                            while (true) {
                                val line = reader.readLine() ?: break
                                appendLog(AgyAuthHelper.redactLine(line, authConfig.apiKey), "auth")
                                val match = Regex("https://accounts\\.google\\.com/[^\\s\"'<>\\u001B]+").find(line)
                                if (match != null) {
                                    val cleanUrl = match.value.trimEnd('.', ',', ';', ')', ']')
                                    emit(mapOf("type" to "oauthUrl", "url" to cleanUrl))
                                }
                            }
                        }
                    } catch (_: Exception) {
                        // Stream closed when login process is cancelled or exits.
                    } finally {
                        val code = try {
                            if (proc.waitFor(5, TimeUnit.SECONDS)) proc.exitValue() else -1
                        } catch (_: Exception) {
                            -1
                        }
                        appendLog("[auth] login process finished (code=$code)", "system")
                        emit(mapOf("type" to "oauthDone", "exitCode" to code))
                        stopLoginProcess(expected = proc)
                        emitStatus()
                        probeOAuthStatusAsync(force = true)
                    }
                }, "agy-oauth-reader").apply { isDaemon = true }.start()
            } catch (e: Throwable) {
                appendLog("[auth] login failed: ${e.message}", "error")
            }
        }
    }

    fun submitOAuthCode(code: String) {
        worker.execute {
            val stdin = synchronized(loginLock) { loginStdin } ?: return@execute
            val sanitized = code.replace(Regex("[\\r\\n]+"), "").trim()
            if (sanitized.isEmpty()) return@execute
            try {
                stdin.write(sanitized)
                stdin.newLine()
                stdin.flush()
                appendLog("[auth] submitted authorization code", "system")
            } catch (e: Throwable) {
                appendLog("[auth] failed to submit code: ${e.message}", "error")
            }
        }
    }

    /**
     * Defers non-forced `agy login --status` probes slightly when on-disk OAuth credentials are
     * already present, avoiding spawning an extra Appine DBT process concurrently with `agy acp`
     * during the critical cold-boot `initialize` + `session/list` window.
     */
    private fun scheduleNonBlockingOAuthProbe() {
        val delayMs = if (AgyAuthHelper.hasOAuthCredentials(installer.homeDir)) 8_000L else 0L
        if (delayMs <= 0L) {
            probeOAuthStatusAsync(force = false)
            return
        }
        runCatching {
            restartScheduler.schedule(
                { probeOAuthStatusAsync(force = false) },
                delayMs,
                TimeUnit.MILLISECONDS,
            )
        }
    }

    /**
     * Probes live Google OAuth liveness via `agy login --status` (adapted from DSH Go):
     * - exit 0 => confirmed logged in (`true`)
     * - exit 1 (excluding unknown-command errors) => confirmed logged out / expired (`false`)
     * - unsupported/timeout => leaves `probedOAuthLoggedIn` null so disk check remains fallback
     */
    fun probeOAuthStatusAsync(force: Boolean = false) {
        val now = SystemClock.elapsedRealtime()
        if (!force && lastOAuthProbeAtMs > 0L && (now - lastOAuthProbeAtMs) < OAUTH_PROBE_DEBOUNCE_MS) {
            return
        }
        if (!oauthProbeInFlight.compareAndSet(false, true)) return
        quotaWorker.execute {
            try {
                val activeBackend = synchronized(lock) { activeBackendLocked() }
                if (!installer.isInstalled(activeBackend)) return@execute
                val cmd = when (activeBackend) {
                    RuntimeBackend.APPINE -> AgyProcess.buildAppineCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = listOf("AGY_CLI_DISABLE_AUTO_UPDATE=true"),
                        guestArgs = listOf(AppineRuntime.GUEST_AGY_PATH, "login", "--status"),
                    )
                    RuntimeBackend.PROOT -> AgyProcess.buildProotCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = listOf("AGY_CLI_DISABLE_AUTO_UPDATE=true"),
                        guestArgs = listOf(installer.resolveProotAgyGuestPath(), "login", "--status"),
                    )
                    RuntimeBackend.NATIVE_BIONIC -> listOf(
                        installer.agyBinary.absolutePath,
                        "login",
                        "--status",
                    )
                }
                val pb = ProcessBuilder(cmd).apply {
                    directory(installer.workspaceDir)
                    redirectErrorStream(true)
                    val env = environment()
                    env["HOME"] = installer.homeDir.absolutePath
                    env["SHELL"] = if (activeBackend.isLinuxContainer) "/bin/sh" else "/system/bin/sh"
                    env["TMPDIR"] = File(context.cacheDir, "tmp").apply { mkdirs() }.absolutePath
                    env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
                    env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
                    env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
                    env["ANTIGRAVITY_APP_DATA_DIR"] = File(installer.homeDir, ".gemini/antigravity-cli").absolutePath
                    env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
                    env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "true"
                    if (activeBackend == RuntimeBackend.PROOT) {
                        AgyProcess.applyProotHostEnvironment(context, installer, env)
                    }
                }
                val proc = pb.start()
                runCatching { proc.outputStream.close() }
                val outBuf = StringBuilder()
                val readerThread = Thread({
                    runCatching {
                        BufferedReader(InputStreamReader(proc.inputStream, Charsets.UTF_8)).use { r ->
                            val buf = CharArray(1024)
                            while (outBuf.length < 4096) {
                                val n = r.read(buf)
                                if (n < 0) break
                                outBuf.append(buf, 0, minOf(n, 4096 - outBuf.length))
                            }
                        }
                    }
                }, "agy-oauth-probe-reader").apply { isDaemon = true; start() }
                val finished = proc.waitFor(8, TimeUnit.SECONDS)
                if (!finished) {
                    proc.destroyForcibly()
                    return@execute
                }
                runCatching { readerThread.join(500) }
                val parsed = AgyAuthHelper.parseLoginStatusProbe(proc.exitValue(), outBuf.toString())
                lastOAuthProbeAtMs = SystemClock.elapsedRealtime()
                if (parsed != null && probedOAuthLoggedIn != parsed) {
                    probedOAuthLoggedIn = parsed
                    emitStatus()
                }
            } catch (_: Throwable) {
                // Keep disk fallback silently if probe cannot run.
            } finally {
                oauthProbeInFlight.set(false)
            }
        }
    }

    /**
     * Fetches the user's current 5-hour and weekly quota summary on demand via
     * `agy -p /usage --output-format json` (zero turns, zero tokens consumed).
     */
    fun fetchQuota(callback: (Result<Map<String, Any?>>) -> Unit) {
        quotaWorker.execute {
            val currentAuth: AgyAuthHelper.AuthConfig
            val activeBackend: RuntimeBackend
            synchronized(lock) {
                currentAuth = authConfig
                activeBackend = activeBackendLocked()
            }

            if (currentAuth.mode == AgyAuthHelper.MODE_GEMINI_API_KEY && currentAuth.apiKey.isNotBlank()) {
                callback(
                    Result.success(
                        mapOf(
                            "exitCode" to 0,
                            "apiKeyMode" to true,
                            "stdout" to "",
                            "stderr" to "",
                        ),
                    ),
                )
                return@execute
            }

            if (!installer.isInstalled(activeBackend)) {
                callback(Result.failure(IllegalStateException("Antigravity CLI 尚未安装")))
                return@execute
            }

            var proc: Process? = null
            var outReader: Thread? = null
            var errReader: Thread? = null
            try {
                installer.ensureDirectories()
                val usageArgs = listOf("-p", "/usage", "--output-format", "json")
                val cmd = when (activeBackend) {
                    RuntimeBackend.APPINE -> AgyProcess.buildAppineCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = listOf("NO_BROWSER=1"),
                        guestArgs = listOf(AppineRuntime.GUEST_AGY_PATH) + usageArgs,
                    )
                    RuntimeBackend.PROOT -> AgyProcess.buildProotCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = listOf("NO_BROWSER=1"),
                        guestArgs = listOf(installer.resolveProotAgyGuestPath()) + usageArgs,
                    )
                    RuntimeBackend.NATIVE_BIONIC -> listOf(installer.agyBinary.absolutePath) + usageArgs
                }

                val pb = ProcessBuilder(cmd).apply {
                    directory(installer.workspaceDir)
                    val env = environment()
                    env["HOME"] = installer.homeDir.absolutePath
                    env["USER"] = "agy"
                    env["SHELL"] = if (activeBackend.isLinuxContainer) "/bin/sh" else "/system/bin/sh"
                    env["TMPDIR"] = File(context.cacheDir, "tmp").apply { mkdirs() }.absolutePath
                    env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
                    env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
                    env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
                    env["ANTIGRAVITY_APP_DATA_DIR"] = File(installer.homeDir, ".gemini/antigravity-cli").absolutePath
                    env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
                    env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "true"
                    env["NO_BROWSER"] = "1"
                    val currentPath = env["PATH"] ?: "/system/bin:/system/xbin"
                    env["PATH"] = "${installer.binDir.absolutePath}:$currentPath"
                    if (activeBackend == RuntimeBackend.PROOT) {
                        AgyProcess.applyProotHostEnvironment(context, installer, env)
                    }
                    for ((k, v) in AgyAuthHelper.environmentOverrides(currentAuth)) {
                        env[k] = v
                    }
                }

                val started = pb.start()
                proc = started
                try {
                    started.outputStream.close()
                } catch (_: Exception) {}

                val stdoutBuf = StringBuffer()
                val stderrBuf = StringBuffer()
                outReader = Thread({
                    try {
                        BufferedReader(InputStreamReader(started.inputStream, Charsets.UTF_8)).use { r ->
                            val chunk = CharArray(4096)
                            while (true) {
                                val n = r.read(chunk)
                                if (n < 0) break
                                if (stdoutBuf.length < 256 * 1024) {
                                    stdoutBuf.append(chunk, 0, n)
                                }
                            }
                        }
                    } catch (_: Exception) {}
                }, "agy-quota-stdout").apply {
                    isDaemon = true
                    start()
                }
                errReader = Thread({
                    try {
                        BufferedReader(InputStreamReader(started.errorStream, Charsets.UTF_8)).use { r ->
                            val chunk = CharArray(2048)
                            while (true) {
                                val n = r.read(chunk)
                                if (n < 0) break
                                if (stderrBuf.length < 64 * 1024) {
                                    stderrBuf.append(chunk, 0, n)
                                }
                            }
                        }
                    } catch (_: Exception) {}
                }, "agy-quota-stderr").apply {
                    isDaemon = true
                    start()
                }

                val finished = started.waitFor(30, TimeUnit.SECONDS)
                if (!finished) {
                    started.destroyForcibly()
                    runCatching { started.inputStream.close() }
                    runCatching { started.errorStream.close() }
                    outReader.join(1000)
                    errReader.join(1000)
                    callback(Result.failure(IllegalStateException("查询额度超时（30 秒）")))
                    return@execute
                }
                outReader.join(2000)
                errReader.join(2000)
                if (outReader.isAlive) runCatching { started.inputStream.close() }
                if (errReader.isAlive) runCatching { started.errorStream.close() }
                val code = started.exitValue()
                callback(
                    Result.success(
                        mapOf(
                            "exitCode" to code,
                            "apiKeyMode" to false,
                            "stdout" to stdoutBuf.toString(),
                            "stderr" to AgyAuthHelper.redactLine(stderrBuf.toString(), currentAuth.apiKey),
                        ),
                    ),
                )
            } catch (e: Throwable) {
                try {
                    proc?.destroyForcibly()
                } catch (_: Exception) {}
                callback(Result.failure(e))
            } finally {
                proc?.let { p ->
                    runCatching { p.inputStream.close() }
                    runCatching { p.errorStream.close() }
                    runCatching { p.outputStream.close() }
                }
            }
        }
    }

    /**
     * Runs an allowlisted `agy plugin <args...>` subcommand (list, install,
     * uninstall, enable, disable, validate, import) through the active runtime
     * backend without blocking chat turns or quota checks.
     *
     * When [opId] is supplied, redacted stdout/stderr progress lines are
     * streamed live via `pluginCmdLog` events and the command can be cancelled
     * mid-flight via [cancelPluginCommand].
     */
    fun runPluginCommand(
        rawArgs: List<String>,
        timeoutSeconds: Long = 120L,
        opId: String? = null,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        val validated = try {
            validatePluginCommandArgs(rawArgs)
        } catch (e: IllegalArgumentException) {
            callback(Result.failure(e))
            return
        }

        val cleanOpId = opId?.trim()?.takeIf { it.isNotEmpty() }
        val isReadOnly = validated.firstOrNull() in setOf("list", "validate")
        val targetExecutor = if (isReadOnly) pluginReadWorker else pluginWorker

        targetExecutor.execute {
            val currentAuth: AgyAuthHelper.AuthConfig
            val activeBackend: RuntimeBackend
            synchronized(lock) {
                currentAuth = authConfig
                activeBackend = activeBackendLocked()
            }

            if (cleanOpId != null && cancelledPluginOps.remove(cleanOpId) == true) {
                callback(
                    Result.success(
                        mapOf(
                            "exitCode" to -2,
                            "cancelled" to true,
                            "backend" to activeBackend.wireValue,
                            "stdout" to "",
                            "stderr" to "",
                        ),
                    ),
                )
                return@execute
            }

            if (!installer.isInstalled(activeBackend)) {
                callback(Result.failure(IllegalStateException("Antigravity CLI 尚未安装")))
                return@execute
            }

            fun emitPluginLog(stream: String, rawLine: String) {
                val id = cleanOpId ?: return
                val trimmed = rawLine.trim()
                if (trimmed.isEmpty()) return
                val redacted = AgyAuthHelper.redactLine(trimmed, currentAuth.apiKey).take(500)
                emit(
                    mapOf(
                        "type" to "pluginCmdLog",
                        "opId" to id,
                        "stream" to stream,
                        "line" to redacted,
                    ),
                )
            }

            var proc: Process? = null
            var outReader: Thread? = null
            var errReader: Thread? = null
            try {
                installer.ensureDirectories()
                val mappedArgs = validated.map { arg ->
                    translatePluginArgForBackend(
                        arg = arg,
                        homePath = installer.homeDir.absolutePath,
                        isLinuxContainer = activeBackend.isLinuxContainer,
                    )
                }
                val pluginArgs = listOf("plugin") + mappedArgs
                val guestEnv = buildList {
                    add("NO_BROWSER=1")
                    add("NO_COLOR=1")
                    add("CLICOLOR=0")
                    add("TMPDIR=/root/.cache/tmp")
                    for ((k, v) in AgyAuthHelper.environmentOverrides(currentAuth)) {
                        add("$k=$v")
                    }
                }
                val safBridge = if (activeBackend == RuntimeBackend.APPINE) ensureSafBridgeReady() else null
                val cmd = when (activeBackend) {
                    RuntimeBackend.APPINE -> AgyProcess.buildAppineCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = guestEnv,
                        guestArgs = listOf(AppineRuntime.GUEST_AGY_PATH) + pluginArgs,
                        safBridgePort = safBridge?.first,
                    )
                    RuntimeBackend.PROOT -> AgyProcess.buildProotCommand(
                        installer = installer,
                        guestWorkDir = "/root/workspace",
                        guestEnv = guestEnv,
                        guestArgs = listOf(installer.resolveProotAgyGuestPath()) + pluginArgs,
                    )
                    RuntimeBackend.NATIVE_BIONIC -> listOf(installer.agyBinary.absolutePath) + pluginArgs
                }

                val pb = ProcessBuilder(cmd).apply {
                    directory(installer.workspaceDir)
                    val env = environment()
                    env["HOME"] = installer.homeDir.absolutePath
                    env["USER"] = "agy"
                    env["SHELL"] = if (activeBackend.isLinuxContainer) "/bin/sh" else "/system/bin/sh"
                    env["TMPDIR"] = File(installer.homeDir, ".cache/tmp").apply { mkdirs() }.absolutePath
                    env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
                    env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
                    env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
                    env["ANTIGRAVITY_APP_DATA_DIR"] = File(installer.homeDir, ".gemini/antigravity-cli").absolutePath
                    env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
                    env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "true"
                    env["NO_BROWSER"] = "1"
                    env["NO_COLOR"] = "1"
                    env["CLICOLOR"] = "0"
                    val loopbackBypass = AgyProcess.mergeNoProxy(env["NO_PROXY"] ?: env["no_proxy"])
                    env["NO_PROXY"] = loopbackBypass
                    env["no_proxy"] = loopbackBypass
                    val currentPath = env["PATH"] ?: "/system/bin:/system/xbin"
                    env["PATH"] = "${installer.binDir.absolutePath}:$currentPath"
                    if (activeBackend == RuntimeBackend.APPINE && safBridge != null) {
                        env[SafBridgeServer.ENV_TOKEN] = safBridge.second
                    }
                    if (activeBackend == RuntimeBackend.PROOT) {
                        AgyProcess.applyProotHostEnvironment(context, installer, env)
                    }
                    for ((k, v) in AgyAuthHelper.environmentOverrides(currentAuth)) {
                        env[k] = v
                    }
                }

                if (cleanOpId != null) {
                    emitPluginLog("system", "\$ agy ${pluginArgs.joinToString(" ")}")
                }

                val started = pb.start()
                proc = started
                if (cleanOpId != null) {
                    activePluginProcesses[cleanOpId] = started
                    if (cancelledPluginOps[cleanOpId] == true) {
                        terminatePluginProcess(started)
                    }
                }
                try {
                    started.outputStream.close()
                } catch (_: Exception) {}

                val stdoutBuf = StringBuffer()
                val stderrBuf = StringBuffer()

                fun pumpStream(
                    stream: java.io.InputStream,
                    targetBuf: StringBuffer,
                    maxBufChars: Int,
                    streamName: String,
                    threadName: String,
                ): Thread = Thread({
                    val pendingLine = StringBuilder()
                    try {
                        BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { r ->
                            val chunk = CharArray(2048)
                            while (true) {
                                val n = r.read(chunk)
                                if (n < 0) break
                                if (targetBuf.length < maxBufChars) {
                                    targetBuf.append(chunk, 0, n)
                                }
                                if (cleanOpId != null) {
                                    for (i in 0 until n) {
                                        val ch = chunk[i]
                                        if (ch == '\n' || ch == '\r') {
                                            if (pendingLine.isNotEmpty()) {
                                                emitPluginLog(streamName, pendingLine.toString())
                                                pendingLine.setLength(0)
                                            }
                                        } else if (pendingLine.length < 500) {
                                            pendingLine.append(ch)
                                        }
                                    }
                                }
                            }
                            if (cleanOpId != null && pendingLine.isNotEmpty()) {
                                emitPluginLog(streamName, pendingLine.toString())
                                pendingLine.setLength(0)
                            }
                        }
                    } catch (_: Exception) {}
                }, threadName).apply {
                    isDaemon = true
                    start()
                }

                outReader = pumpStream(started.inputStream, stdoutBuf, 512 * 1024, "stdout", "agy-plugin-stdout")
                errReader = pumpStream(started.errorStream, stderrBuf, 128 * 1024, "stderr", "agy-plugin-stderr")

                val effectiveTimeout = timeoutSeconds.coerceIn(10L, 240L)
                val finished = started.waitFor(effectiveTimeout, TimeUnit.SECONDS)
                val wasCancelled = cleanOpId != null && cancelledPluginOps.remove(cleanOpId) == true
                if (!finished && !wasCancelled) {
                    terminatePluginProcess(started)
                    outReader.join(1000)
                    errReader.join(1000)
                    callback(Result.failure(IllegalStateException("插件命令执行超时（${effectiveTimeout} 秒）")))
                    return@execute
                }
                if (wasCancelled) {
                    terminatePluginProcess(started)
                }
                outReader.join(1500)
                errReader.join(1500)
                if (outReader.isAlive) runCatching { started.inputStream.close() }
                if (errReader.isAlive) runCatching { started.errorStream.close() }

                if (wasCancelled) {
                    callback(
                        Result.success(
                            mapOf(
                                "exitCode" to -2,
                                "cancelled" to true,
                                "backend" to activeBackend.wireValue,
                                "stdout" to AgyAuthHelper.redactLine(stdoutBuf.toString(), currentAuth.apiKey),
                                "stderr" to AgyAuthHelper.redactLine(stderrBuf.toString(), currentAuth.apiKey),
                            ),
                        ),
                    )
                    return@execute
                }

                val code = started.exitValue()
                callback(
                    Result.success(
                        mapOf(
                            "exitCode" to code,
                            "cancelled" to false,
                            "backend" to activeBackend.wireValue,
                            "stdout" to AgyAuthHelper.redactLine(stdoutBuf.toString(), currentAuth.apiKey),
                            "stderr" to AgyAuthHelper.redactLine(stderrBuf.toString(), currentAuth.apiKey),
                        ),
                    ),
                )
            } catch (e: Throwable) {
                val wasCancelled = cleanOpId != null && cancelledPluginOps.remove(cleanOpId) == true
                proc?.let { terminatePluginProcess(it) }
                if (wasCancelled) {
                    callback(
                        Result.success(
                            mapOf(
                                "exitCode" to -2,
                                "cancelled" to true,
                                "backend" to activeBackend.wireValue,
                                "stdout" to "",
                                "stderr" to "",
                            ),
                        ),
                    )
                } else {
                    callback(Result.failure(e))
                }
            } finally {
                if (cleanOpId != null && proc != null) {
                    activePluginProcesses.remove(cleanOpId, proc)
                }
                proc?.let { p ->
                    runCatching { p.inputStream.close() }
                    runCatching { p.errorStream.close() }
                    runCatching { p.outputStream.close() }
                }
            }
        }
    }

    /**
     * Cancels a running or queued `agy plugin` command identified by [opId],
     * or all active tracked plugin commands when [opId] is null/blank.
     */
    fun cancelPluginCommand(opId: String? = null): Boolean {
        val clean = opId?.trim()?.takeIf { it.isNotEmpty() }
        if (clean != null) {
            cancelledPluginOps[clean] = true
            val running = activePluginProcesses.remove(clean)
            emit(
                mapOf(
                    "type" to "pluginCmdLog",
                    "opId" to clean,
                    "stream" to "system",
                    "line" to "已发送停止信号，正在终止安装进程…",
                ),
            )
            if (running != null) {
                terminatePluginProcess(running)
                return true
            }
            return true
        }
        var any = false
        for (id in activePluginProcesses.keys.toList()) {
            cancelledPluginOps[id] = true
            val running = activePluginProcesses.remove(id)
            if (running != null) {
                terminatePluginProcess(running)
                any = true
            }
        }
        return any
    }

    private fun terminatePluginProcess(proc: Process) {
        runCatching { proc.destroy() }
        runCatching { proc.destroyForcibly() }
        runCatching { proc.inputStream.close() }
        runCatching { proc.errorStream.close() }
        runCatching { proc.outputStream.close() }
    }

    fun notifyStorageChanged() {
        worker.execute {
            val storageOn: Boolean
            val activeBackend: RuntimeBackend
            val phoneCtrl: Boolean
            synchronized(lock) {
                storageOn = phoneStorageEnabled
                activeBackend = activeBackendLocked()
                phoneCtrl = phoneControlEnabled
            }
            val mounted = storageOn && PhoneStorage.isGranted(context)
            PhoneStorage.syncShortcuts(installer.homeDir, installer.prootRootfsDir, mounted)
            GuestWorkspaceSetup.writeInstructions(
                homeDir = installer.homeDir,
                workspaceDir = installer.workspaceDir,
                backend = activeBackend,
                phoneStorageMounted = mounted,
                phoneControlEnabled = phoneCtrl,
                safMounts = safMountStore.listMounts(),
            )
            emitStatus()
        }
    }

    private fun stopLoginProcess(expected: Process? = null) {
        val current: Process?
        val stdin: BufferedWriter?
        synchronized(loginLock) {
            val existing = loginProcess
            if (expected != null && existing !== expected) return
            current = existing
            stdin = loginStdin
            loginProcess = null
            loginStdin = null
        }
        try {
            stdin?.close()
        } catch (_: Exception) {}
        if (current != null) {
            if (current.isAlive) {
                try {
                    current.destroy()
                    if (!current.waitFor(1, TimeUnit.SECONDS)) {
                        current.destroyForcibly()
                    }
                } catch (_: Exception) {
                    runCatching { current.destroyForcibly() }
                }
            }
            runCatching { current.inputStream.close() }
            runCatching { current.errorStream.close() }
        }
    }

    /**
     * Toggles high-risk DocumentsProvider maintenance mode:
     * - Turning ON stops all running local engine/Hub/RemoteControl processes and exposes
     *   AGY Go's full internal `files/` directory (configs, plugins, container rootfs) via
     *   [AgyDocumentsProvider] while locking engine start until turned OFF.
     * - Turning OFF immediately revokes the maintenance root and unlocks engine start.
     */
    fun setMaintenanceMode(enabled: Boolean, callback: ((Result<Map<String, Any?>>) -> Unit)? = null) {
        worker.execute {
            try {
                if (enabled) {
                    stopLoginProcess()
                }
                val (prevProc, prevRcProc, prevHubProc) = synchronized(lock) {
                    maintenanceModeEnabled = enabled
                    prefs.edit().putBoolean(K_MAINTENANCE_MODE, enabled).apply()
                    if (enabled) {
                        val p = detachProcessLocked()
                        val rc = detachRemoteControlLocked()
                        val hub = detachHubLocked()
                        refreshInstalledStateLocked()
                        lastError = null
                        Triple(p, rc, hub)
                    } else {
                        if (lastError?.contains("维护模式") == true) {
                            lastError = null
                        }
                        Triple(null, null, null)
                    }
                }
                if (enabled) {
                    prevHubProc?.stop()
                    AgyService.setHubActive(context, false)
                    prevRcProc?.stop()
                    AgyService.setRemoteControlActive(context, false)
                    prevProc?.stop()
                    AgyService.stopService(context)
                }
                runCatching {
                    val rootsUri = DocumentsContract.buildRootsUri(AgyDocumentsProvider.authorityFor(context))
                    context.contentResolver.notifyChange(rootsUri, null)
                }
                appendLog(
                    if (enabled) "[maintenance] maintenance mode ENABLED (engine locked, DocumentsProvider repair root exposed)"
                    else "[maintenance] maintenance mode DISABLED (repair root revoked)",
                    "system",
                )
                val snap = statusSnapshot()
                emitStatus()
                callback?.invoke(Result.success(snap))
            } catch (t: Throwable) {
                callback?.invoke(Result.failure(t))
            }
        }
    }

    /**
     * Backs up and resets broken plugin and/or MCP server configs without touching Google OAuth
     * login state, conversation history, workspace files, or installed container rootfs.
     */
    fun repairExtensionsConfig(
        clearPlugins: Boolean = true,
        clearMcp: Boolean = false,
        callback: (Result<Map<String, Any?>>) -> Unit,
    ) {
        worker.execute {
            try {
                val wasRunning = synchronized(lock) {
                    phase == "running" || phase == "starting"
                }
                val (prevProc, prevRcProc, prevHubProc) = synchronized(lock) {
                    val p = detachProcessLocked()
                    val rc = detachRemoteControlLocked()
                    val hub = detachHubLocked()
                    refreshInstalledStateLocked()
                    Triple(p, rc, hub)
                }
                prevHubProc?.stop()
                AgyService.setHubActive(context, false)
                prevRcProc?.stop()
                AgyService.setRemoteControlActive(context, false)
                prevProc?.stop()
                AgyService.stopService(context)

                val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
                val backupDir = File(installer.homeDir, "backups/extensions-$stamp").apply { mkdirs() }
                val cleared = ArrayList<String>()

                fun backupAndRemove(relPath: String) {
                    val src = File(installer.homeDir, relPath)
                    if (!src.exists()) return
                    val dst = File(backupDir, relPath)
                    dst.parentFile?.mkdirs()
                    runCatching {
                        if (src.isDirectory) {
                            src.copyRecursively(dst, overwrite = true)
                            src.deleteRecursively()
                        } else {
                            src.copyTo(dst, overwrite = true)
                            src.delete()
                        }
                        cleared.add(relPath)
                    }
                }

                if (clearPlugins) {
                    backupAndRemove(".gemini/config/plugins")
                    backupAndRemove(".gemini/config/plugins.json")
                    backupAndRemove(".gemini/antigravity-cli/plugins")
                    backupAndRemove(".gemini/antigravity-cli/plugins.json")
                    val configJson = File(installer.homeDir, ".gemini/config/config.json")
                    if (configJson.isFile) {
                        runCatching {
                            val raw = configJson.readText(Charsets.UTF_8)
                            val obj = JSONObject(raw)
                            if (obj.has("plugins")) {
                                val dst = File(backupDir, ".gemini/config/config.json")
                                dst.parentFile?.mkdirs()
                                configJson.copyTo(dst, overwrite = true)
                                obj.remove("plugins")
                                configJson.writeText(obj.toString(2) + "\n", Charsets.UTF_8)
                                cleared.add(".gemini/config/config.json#plugins")
                            }
                        }
                    }
                }

                if (clearMcp) {
                    backupAndRemove(".gemini/config/mcp_config.json")
                    backupAndRemove(".gemini/antigravity-cli/mcp_config.json")
                    val freshMcp = File(installer.homeDir, ".gemini/config/mcp_config.json")
                    freshMcp.parentFile?.mkdirs()
                    runCatching { freshMcp.writeText("{\n  \"mcpServers\": {}\n}\n", Charsets.UTF_8) }
                }

                appendLog(
                    "[repair] cleared ${cleared.size} extension config entries (backup=${backupDir.absolutePath})",
                    "system",
                )
                emitStatus()
                if (wasRunning && !maintenanceModeEnabled) {
                    start()
                }
                callback(
                    Result.success(
                        mapOf(
                            "backupPath" to backupDir.absolutePath,
                            "clearedItems" to cleared,
                            "restarted" to (wasRunning && !maintenanceModeEnabled),
                        ),
                    ),
                )
            } catch (t: Throwable) {
                appendLog("[repair] failed: ${t.message}", "error")
                callback(Result.failure(t))
            }
        }
    }

    private fun detachProcessLocked(): AgyProcess? {
        stopGen = maxOf(stopGen, runGen)
        readyAtElapsedMs = null
        pendingAutoRestart?.cancel(false)
        pendingAutoRestart = null
        val current = process
        if (current != null) {
            phase = "stopping"
            process = null
        }
        port = null
        token = null
        return current
    }

    private fun detachRemoteControlLocked(): AgyRemoteControlProcess? {
        val current = remoteControlProcess
        remoteControlProcess = null
        remoteControlPhase = "stopped"
        remoteControlConfirmed = false
        remoteControlUrl = null
        remoteControlError = null
        remoteControlWarning = null
        return current
    }

    private fun appendRemoteControlLog(formatted: String) {
        synchronized(remoteControlLogRing) {
            if (remoteControlLogRing.size >= MAX_RC_LOG_LINES) remoteControlLogRing.removeFirst()
            remoteControlLogRing.addLast(formatted)
        }
    }

    private fun detachHubLocked(): AgyHubProcess? {
        val current = hubProcess
        hubProcess = null
        hubPhase = "stopped"
        hubPort = null
        hubUrl = null
        hubError = null
        hubWarning = null
        return current
    }

    private fun appendHubLog(formatted: String) {
        synchronized(hubLogRing) {
            if (hubLogRing.size >= MAX_RC_LOG_LINES) hubLogRing.removeFirst()
            hubLogRing.addLast(formatted)
        }
    }

    private fun refreshInstalledStateLocked() {
        val info = installer.installedInfo(preferredBackend)
        executionMode = preferredBackend.wireValue
        installedVersion = info?.version
        phase = if (info != null) "installed" else "notInstalled"
    }

    private fun recentFailureExcerpt(): String? {
        val snapshot = synchronized(logRing) { logRing.toList() }
        var startIdx = 0
        for (i in snapshot.lastIndex downTo 0) {
            if (snapshot[i].contains("[runtime] launching")) {
                startIdx = i
                break
            }
        }
        for (i in snapshot.lastIndex downTo startIdx) {
            val raw = snapshot[i]
            val lower = raw.lowercase()
            // Skip benign agy acp startup goroutine warnings (`cache.go`, `errorreport.go`,
            // `rpcs_plugin_auth.go`) so real crash errors are never masked.
            if (lower.contains("cache.go:") ||
                lower.contains("errorreport.go:") ||
                lower.contains("rpcs_plugin_auth.go:") ||
                lower.contains("you are not logged into antigravity")
            ) {
                continue
            }
            if (raw.startsWith("[acp] E") ||
                raw.startsWith("[error]") ||
                lower.contains("context deadline exceeded") ||
                lower.contains("fatal") ||
                lower.contains("panic:")
            ) {
                val clean = raw.replaceFirst(Regex("^\\[(acp|error|system|auth)\\]\\s*"), "").trim()
                val redacted = AgyAuthHelper.redactLine(clean, authConfig.apiKey)
                return if (redacted.length <= 160) redacted else "${redacted.take(157)}…"
            }
        }
        return null
    }

    private fun appendLog(line: String, stream: String) {
        val formatted = "[$stream] $line"
        synchronized(logRing) {
            if (logRing.size >= MAX_LOG_LINES) logRing.removeFirst()
            logRing.addLast(formatted)
        }
        emit(mapOf("type" to "log", "line" to formatted, "stream" to stream))
    }

    private fun emitStatus() {
        emit(mapOf("type" to "status", "status" to statusSnapshot()))
    }

    private fun emit(event: Map<String, Any?>) {
        for (l in listeners) {
            l.onEvent(event)
        }
    }

    companion object {
        private const val MAX_LOG_LINES = 400
        private const val MAX_RC_LOG_LINES = 60
        private const val RC_LOG_STATUS_THROTTLE_MS = 400L
        private const val OAUTH_PROBE_DEBOUNCE_MS = 15_000L
        private const val FAST_REAP_GRACE_MS = 350L
        private const val FAST_REAP_JOIN_MS = 1200L
        internal const val PREFS_NAME = "agy_runtime_prefs"
        private const val K_RUNTIME_BACKEND = "runtime_backend"
        private const val K_PREFER_PROOT = "prefer_proot"
        private const val K_PHONE_STORAGE = "phone_storage"
        internal const val K_MAINTENANCE_MODE = "maintenance_root_enabled"
        private const val K_AGENT_MODE = "agent_mode"
        private const val K_TOOL_PERMISSION = "tool_permission"
        private const val K_ARTIFACT_REVIEW = "artifact_review_policy"
        private const val K_ALLOW_NON_WS = "allow_non_workspace_access"
        private const val K_QUEUED_MESSAGES = "queued_messages"
        private const val K_ACTIVE_MAIN_AGENT = "active_main_agent"

        private val ALLOWED_PLUGIN_SUBCOMMANDS = setOf(
            "list",
            "install",
            "uninstall",
            "enable",
            "disable",
            "validate",
            "import",
        )

        internal fun validatePluginCommandArgs(rawArgs: List<String>): List<String> {
            require(rawArgs.isNotEmpty()) { "缺少 agy plugin 子命令" }
            require(rawArgs.size <= 8) { "插件命令参数过多" }
            val cleaned = rawArgs.map { it.trim() }
            val sub = cleaned.first().lowercase(java.util.Locale.ROOT)
            require(sub in ALLOWED_PLUGIN_SUBCOMMANDS) {
                "不支持的插件子命令：$sub"
            }
            for (arg in cleaned) {
                require(arg.isNotEmpty()) { "插件命令包含空参数" }
                require(arg.length <= 512) { "插件命令参数过长" }
                require('\u0000' !in arg && '\n' !in arg && '\r' !in arg) {
                    "插件命令参数包含非法控制字符"
                }
            }
            return listOf(sub) + cleaned.drop(1)
        }

        internal fun translatePluginArgForBackend(
            arg: String,
            homePath: String,
            isLinuxContainer: Boolean,
        ): String {
            val trimmedHome = homePath.trimEnd('/')
            if (arg == "~") {
                return if (isLinuxContainer) "/root" else trimmedHome
            }
            if (arg.startsWith("~/")) {
                val suffix = arg.removePrefix("~/")
                return if (isLinuxContainer) "/root/$suffix" else "$trimmedHome/$suffix"
            }
            if (isLinuxContainer && trimmedHome.isNotEmpty()) {
                if (arg == trimmedHome) return "/root"
                if (arg.startsWith("$trimmedHome/")) {
                    return "/root/${arg.removePrefix("$trimmedHome/")}"
                }
            }
            return arg
        }

        @Volatile private var instance: RuntimeController? = null

        fun get(context: Context): RuntimeController =
            instance ?: synchronized(this) {
                instance ?: RuntimeController(context.applicationContext).also { instance = it }
            }
    }
}
