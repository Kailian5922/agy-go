package io.github.kailian5922.agy_go.runtime

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Exposes the Android on-device Antigravity CLI runtime, shared phone storage mounter,
 * and SAF external directory bridge to Flutter via:
 *  - MethodChannel `agy/runtime`
 *  - EventChannel  `agy/runtime/events`
 */
class RuntimePlugin(
    private val context: Context,
    private val activityProvider: () -> Activity?,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, RuntimeController.EventListener {

    private val controller = RuntimeController.get(context)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private val safIoExecutor = Executors.newFixedThreadPool(4) { r ->
        Thread(r, "agy-saf-io").apply { isDaemon = true }
    }

    @Volatile private var eventSink: EventChannel.EventSink? = null
    private var pendingStorageResult: MethodChannel.Result? = null
    private var pendingSafPickResult: MethodChannel.Result? = null

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
        controller.addListener(this)
    }

    fun onResume() {
        controller.notifyStorageChanged()
    }

    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != STORAGE_REQUEST_CODE) return false
        controller.notifyStorageChanged()
        pendingStorageResult?.success(PhoneStorage.status(context))
        pendingStorageResult = null
        return true
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != SAF_TREE_REQUEST_CODE) return false
        val pending = pendingSafPickResult
        pendingSafPickResult = null
        if (pending == null) return true
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pending.success(null)
            return true
        }
        val treeUri = data.data!!
        val flags = data.flags
        controller.registerSafTree(treeUri, flags) { outcome ->
            mainHandler.post {
                outcome.onSuccess { pending.success(it) }
                    .onFailure { pending.error("SAF_MOUNT_FAILED", it.message, null) }
            }
        }
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> result.success(controller.statusSnapshot())
            "getLogs" -> result.success(controller.recentLogs())
            "install" -> {
                val mode = call.argument<String>("mode")
                val backend = RuntimeBackend.fromWireOrNull(mode)
                controller.installOrUpdate(backend = backend)
                result.success(null)
            }
            "checkUpdate" -> {
                controller.checkLatestVersion { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("CHECK_UPDATE_FAILED", it.message, null) }
                    }
                }
            }
            "start" -> {
                val phoneStorage = call.argument<Boolean>("phoneStorage")
                val binds = call.argument<List<String>>("extraBinds")
                val workingDir = call.argument<String>("workingDir")
                controller.start(
                    phoneStorage = phoneStorage,
                    extraBinds = binds,
                    workingDir = workingDir,
                )
                result.success(null)
            }
            "stop" -> {
                controller.stop()
                result.success(null)
            }
            "restartAcp" -> {
                controller.restartAcp {
                    mainHandler.post { result.success(null) }
                }
            }
            "reset" -> {
                val keepHome = call.argument<Boolean>("keepHome") ?: true
                controller.reset(keepHome)
                result.success(null)
            }
            "setAuthConfig" -> {
                val mode = call.argument<String>("mode") ?: AgyAuthHelper.MODE_OAUTH
                val apiKey = call.argument<String>("apiKey") ?: ""
                val baseUrl = call.argument<String>("baseUrl") ?: ""
                controller.setAuthConfig(mode, apiKey, baseUrl)
                result.success(null)
            }
            "setExecutionPolicy" -> {
                val agentMode = call.argument<String>("agentMode") ?: ""
                val toolPermission = call.argument<String>("toolPermission") ?: "request-review"
                val artifactReviewPolicy = call.argument<String>("artifactReviewPolicy") ?: "asks-for-review"
                val allowNonWorkspaceAccess = call.argument<Boolean>("allowNonWorkspaceAccess") ?: false
                val queuedMessages = call.argument<String>("queuedMessages") ?: "queue"
                val activeMainAgent = call.argument<String>("activeMainAgent") ?: ""
                controller.setExecutionPolicy(
                    agentMode = agentMode,
                    toolPermission = toolPermission,
                    artifactReviewPolicy = artifactReviewPolicy,
                    allowNonWorkspaceAccess = allowNonWorkspaceAccess,
                    queuedMessages = queuedMessages,
                    activeMainAgent = activeMainAgent,
                )
                result.success(null)
            }
            "setRuntimeMode" -> {
                val raw = call.argument<String>("mode")
                controller.setRuntimeBackend(RuntimeBackend.fromWire(raw))
                result.success(null)
            }
            "setPreferProot" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                controller.setPreferProot(enabled)
                result.success(null)
            }
            "setPhoneStorage" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                controller.setPhoneStorage(enabled)
                result.success(PhoneStorage.status(context))
            }
            "setWorkspaceBinds" -> {
                val paths = call.argument<List<String>>("paths") ?: emptyList()
                controller.setWorkspaceBinds(paths)
                result.success(null)
            }
            "storageStatus" -> result.success(PhoneStorage.status(context))
            "requestStorage" -> requestStorage(result)
            "openAllFilesAccess" -> {
                result.success(PhoneStorage.openAllFilesAccess(context, activityProvider()))
            }
            "pickSafDirectory" -> pickSafDirectory(result)
            "listSafMounts" -> result.success(controller.listSafMounts())
            "removeSafMount" -> {
                val id = call.argument<String>("id")?.trim().orEmpty()
                if (id.isEmpty()) {
                    result.success(false)
                    return
                }
                controller.removeSafMount(id) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SAF_REMOVE_FAILED", it.message, null) }
                    }
                }
            }
            "ensureSafBridge" -> {
                controller.ensureSafBridgeAsync { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SAF_BRIDGE_FAILED", it.message, null) }
                    }
                }
            }
            "safList" -> {
                val path = call.argument<String>("path") ?: ""
                safIoExecutor.execute {
                    val outcome = runCatching { controller.safBackend.listGuestPath(path) }
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SAF_LIST_FAILED", it.message, null) }
                    }
                }
            }
            "safReadBytes" -> {
                val path = call.argument<String>("path") ?: ""
                val maxBytes = (call.argument<Number>("maxBytes")?.toInt() ?: (4 * 1024 * 1024))
                    .coerceIn(1, 32 * 1024 * 1024)
                safIoExecutor.execute {
                    val outcome = runCatching { controller.safBackend.readAllGuestBytes(path, maxBytes) }
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SAF_READ_FAILED", it.message, null) }
                    }
                }
            }
            "safWriteBytes" -> {
                val path = call.argument<String>("path") ?: ""
                val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                safIoExecutor.execute {
                    val outcome = runCatching { controller.safBackend.writeAllGuestBytes(path, bytes) }
                    mainHandler.post {
                        outcome.onSuccess { result.success(null) }
                            .onFailure { result.error("SAF_WRITE_FAILED", it.message, null) }
                    }
                }
            }
            "safMkdir" -> {
                val parentPath = call.argument<String>("parentPath") ?: ""
                val name = call.argument<String>("name") ?: ""
                safIoExecutor.execute {
                    val outcome = runCatching { controller.safBackend.mkdirGuestPath(parentPath, name) }
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SAF_MKDIR_FAILED", it.message, null) }
                    }
                }
            }
            "safDelete" -> {
                val path = call.argument<String>("path") ?: ""
                safIoExecutor.execute {
                    val outcome = runCatching { controller.safBackend.deleteGuestPath(path) }
                    mainHandler.post {
                        outcome.onSuccess { result.success(null) }
                            .onFailure { result.error("SAF_DELETE_FAILED", it.message, null) }
                    }
                }
            }
            "startOAuthLogin" -> {
                controller.startOAuthLogin()
                result.success(null)
            }
            "submitOAuthCode" -> {
                val code = call.argument<String>("code") ?: ""
                controller.submitOAuthCode(code)
                result.success(null)
            }
            "fetchQuota" -> {
                controller.fetchQuota { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("FETCH_QUOTA_FAILED", it.message, null) }
                    }
                }
            }
            "runPluginCommand" -> {
                val rawArgs = call.argument<List<String>>("args") ?: emptyList()
                val timeoutSec = (call.argument<Number>("timeoutSeconds")?.toLong() ?: 120L)
                    .coerceIn(10L, 240L)
                val opId = call.argument<String>("opId")?.trim()?.takeIf { it.isNotEmpty() }
                controller.runPluginCommand(rawArgs, timeoutSec, opId) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("PLUGIN_CMD_FAILED", it.message, null) }
                    }
                }
            }
            "cancelPluginCommand" -> {
                val opId = call.argument<String>("opId")?.trim()?.takeIf { it.isNotEmpty() }
                result.success(controller.cancelPluginCommand(opId))
            }
            "startRemoteControl" -> {
                controller.startRemoteControl()
                result.success(null)
            }
            "stopRemoteControl" -> {
                controller.stopRemoteControl()
                result.success(null)
            }
            "startHub" -> {
                val preferredPort = call.argument<Number>("port")?.toInt() ?: AgyHubProcess.DEFAULT_HUB_PORT
                val workingDir = call.argument<String>("workingDir")
                controller.startHub(preferredPort = preferredPort, workingDir = workingDir)
                result.success(null)
            }
            "stopHub" -> {
                controller.stopHub {
                    mainHandler.post { result.success(null) }
                }
            }
            "mintHubUrl" -> {
                val route = call.argument<String>("route")
                val hostTheme = call.argument<String>("hostTheme")
                val workspaceUri = call.argument<String>("workspaceUri")
                controller.mintHubUrl(
                    route = route,
                    hostTheme = hostTheme,
                    workspaceUri = workspaceUri,
                ) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("MINT_HUB_URL_FAILED", it.message, null) }
                    }
                }
            }
            "scanEmptyConversations" -> {
                val excludeIds = call.argument<List<String>>("excludeIds") ?: emptyList()
                val knownNonEmptyIds = call.argument<List<String>>("knownNonEmptyIds") ?: emptyList()
                controller.scanEmptyConversations(excludeIds, knownNonEmptyIds) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SCAN_EMPTY_FAILED", it.message, null) }
                    }
                }
            }
            "cleanConversations" -> {
                val ids = call.argument<List<String>>("sessionIds") ?: emptyList()
                val onlyEmpty = call.argument<Boolean>("onlyEmpty") ?: true
                controller.cleanConversations(ids, onlyEmpty) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("CLEAN_CONVERSATIONS_FAILED", it.message, null) }
                    }
                }
            }
            "runScheduledPrompt" -> {
                val taskId = call.argument<String>("taskId") ?: ""
                val name = call.argument<String>("name") ?: "定时任务"
                val prompt = call.argument<String>("prompt") ?: ""
                val workspacePath = call.argument<String>("workspacePath") ?: ""
                val permission = call.argument<String>("permission") ?: "request-review"
                controller.runScheduledPrompt(
                    taskId = taskId,
                    name = name,
                    prompt = prompt,
                    workspacePath = workspacePath,
                    permissionWire = permission,
                ) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("SCHEDULE_RUN_FAILED", it.message, null) }
                    }
                }
            }
            "syncSchedules" -> {
                val rawTasks = call.argument<List<*>>("tasks") ?: emptyList<Any?>()
                val mapped = rawTasks.mapNotNull { item ->
                    @Suppress("UNCHECKED_CAST")
                    (item as? Map<*, *>)?.entries?.associate { (k, v) -> k.toString() to v }
                }
                controller.syncSchedules(mapped)
                result.success(null)
            }
            "takeScheduleRunLogs" -> result.success(controller.takeScheduleRunLogs())
            "setMaintenanceMode" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                controller.setMaintenanceMode(enabled) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("MAINTENANCE_MODE_FAILED", it.message, null) }
                    }
                }
            }
            "repairExtensionsConfig" -> {
                val clearPlugins = call.argument<Boolean>("clearPlugins") ?: true
                val clearMcp = call.argument<Boolean>("clearMcp") ?: false
                controller.repairExtensionsConfig(
                    clearPlugins = clearPlugins,
                    clearMcp = clearMcp,
                ) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("REPAIR_EXTENSIONS_FAILED", it.message, null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun pickSafDirectory(result: MethodChannel.Result) {
        val activity = activityProvider()
        if (activity == null) {
            result.error("NO_ACTIVITY", "No foreground activity available", null)
            return
        }
        pendingSafPickResult?.success(null)
        pendingSafPickResult = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                )
                putExtra("android.content.extra.SHOW_ADVANCED", true)
            }
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, SAF_TREE_REQUEST_CODE)
        } catch (e: android.content.ActivityNotFoundException) {
            pendingSafPickResult = null
            result.error("SAF_PICKER_UNAVAILABLE", e.message ?: "当前系统未提供目录选择器", null)
        } catch (t: Throwable) {
            pendingSafPickResult = null
            result.error("SAF_PICKER_FAILED", t.message ?: "无法打开系统目录选择器", null)
        }
    }

    private fun requestStorage(result: MethodChannel.Result) {
        if (PhoneStorage.isGranted(context)) {
            controller.notifyStorageChanged()
            result.success(PhoneStorage.status(context))
            return
        }
        val activity = activityProvider()
        if (activity == null) {
            result.error("NO_ACTIVITY", "No foreground activity available", null)
            return
        }
        pendingStorageResult?.success(PhoneStorage.status(context))
        pendingStorageResult = result
        activity.requestPermissions(
            arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ),
            STORAGE_REQUEST_CODE,
        )
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        events?.success(mapOf("type" to "status", "status" to controller.statusSnapshot()))
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onEvent(event: Map<String, Any?>) {
        mainHandler.post {
            try {
                eventSink?.success(event)
            } catch (_: Throwable) {}
        }
    }

    fun dispose() {
        controller.removeListener(this)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        pendingStorageResult?.success(PhoneStorage.status(context))
        pendingStorageResult = null
        pendingSafPickResult?.success(null)
        pendingSafPickResult = null
        safIoExecutor.shutdown()
        mainHandler.removeCallbacksAndMessages(null)
    }

    companion object {
        const val METHOD_CHANNEL = "agy/runtime"
        const val EVENT_CHANNEL = "agy/runtime/events"
        private const val STORAGE_REQUEST_CODE = 0x5d5
        private const val SAF_TREE_REQUEST_CODE = 0x5d6
    }
}
