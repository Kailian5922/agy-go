package io.github.kailian5922.agy_go.runtime

import android.Manifest
import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes the Android on-device Antigravity CLI runtime and shared phone storage mounter
 * to Flutter via:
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

    @Volatile private var eventSink: EventChannel.EventSink? = null
    private var pendingStorageResult: MethodChannel.Result? = null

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
                controller.setExecutionPolicy(
                    agentMode = agentMode,
                    toolPermission = toolPermission,
                    artifactReviewPolicy = artifactReviewPolicy,
                    allowNonWorkspaceAccess = allowNonWorkspaceAccess,
                    queuedMessages = queuedMessages,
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
                controller.runPluginCommand(rawArgs, timeoutSec) { outcome ->
                    mainHandler.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure { result.error("PLUGIN_CMD_FAILED", it.message, null) }
                    }
                }
            }
            "startRemoteControl" -> {
                controller.startRemoteControl()
                result.success(null)
            }
            "stopRemoteControl" -> {
                controller.stopRemoteControl()
                result.success(null)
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
            else -> result.notImplemented()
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
        mainHandler.removeCallbacksAndMessages(null)
    }

    companion object {
        const val METHOD_CHANNEL = "agy/runtime"
        const val EVENT_CHANNEL = "agy/runtime/events"
        private const val STORAGE_REQUEST_CODE = 0x5d5
    }
}
