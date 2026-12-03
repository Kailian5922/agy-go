package io.github.kailian5922.agy_go.runtime

import android.content.Context
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStreamReader
import java.io.RandomAccessFile
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Supervises an on-device headless `agy remote-control serve` daemon process directly under
 * Android's foreground service (`AgyService`), bypassing `systemd` which does not exist on
 * Android (neither in Native Bionic nor in PRoot Ubuntu).
 *
 * Important stability invariants:
 *  - Never terminates a live `agy remote-control serve` process based on heuristic log lines.
 *    Antigravity CLI's reactive `Subscription callback` commonly emits
 *    `RemoteControlEnabled value: false` / `Staying disconnected` during initial startup
 *    before experiment flags hydrate, and flips to `true` moments later.
 *  - Snapshots pre-existing filenames in `~/.gemini/antigravity-cli/log/` before spawning so
 *    a co-running `agy acp` process's log file is never mistakenly tailed as the daemon's log.
 *  - Only treats an actual process exit (`onExit`) as tunnel termination; non-fatal issues
 *    (such as Android `netlinkrib: permission denied` on `agy < 1.5.21`) are surfaced via
 *    [Listener.onWarning] while keeping the tunnel process alive.
 */
class AgyRemoteControlProcess(
    private val context: Context,
    private val installer: AgyInstaller,
    private val authConfig: AgyAuthHelper.AuthConfig,
    private val useProot: Boolean,
    private val phoneStorageMounted: Boolean,
    private val extraWorkspaceBinds: List<String>,
    private val initialWorkingDir: String? = null,
    private val listener: Listener,
) {
    interface Listener {
        fun onLog(line: String, stream: String)
        fun onReady(url: String)
        fun onUrlUpdated(url: String)
        fun onWarning(message: String?)
        fun onExit(code: Int, expected: Boolean, lastError: String?)
    }

    @Volatile private var process: Process? = null
    @Volatile private var stopping = false
    @Volatile private var detectedUrl: String? = null
    @Volatile private var lastErrorDetail: String? = null
    @Volatile private var lastStdOutputLine: String? = null
    @Volatile private var confirmedConnected = false
    @Volatile private var pendingPolicyWarning: String? = null
    private val readyEmitted = AtomicBoolean(false)

    var executionMode: String = if (useProot) "proot" else "native_bionic"
        private set

    fun start() {
        installer.ensureDirectories()
        val logDir = File(installer.homeDir, CLI_LOG_DIR_REL_PATH)
        // Snapshot existing log files BEFORE spawning `serve` so we never tail a co-running
        // `agy acp` process's already-open `cli-*.log` file.
        val preExistingLogs = logDir.listFiles()?.map { it.name }?.toSet() ?: emptySet()
        val launchTimeMs = System.currentTimeMillis()
        val requestedDir = initialWorkingDir?.trim()?.takeIf { it.startsWith("/") }?.let(::File)
        val startDir = if (requestedDir != null && requestedDir.isDirectory) {
            requestedDir
        } else {
            installer.workspaceDir
        }

        val cmd = buildCommand()
        val pb = ProcessBuilder(cmd).apply {
            directory(startDir)
            val devNull = File("/dev/null")
            if (devNull.exists()) {
                redirectInput(ProcessBuilder.Redirect.from(devNull))
            }
            val env = environment()
            env["HOME"] = installer.homeDir.absolutePath
            env["USER"] = "agy"
            env["SHELL"] = if (executionMode == "proot") "/bin/sh" else "/system/bin/sh"
            env["TMPDIR"] = File(context.cacheDir, "tmp").apply { mkdirs() }.absolutePath
            env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
            env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
            env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
            env["TERM"] = "xterm-256color"
            env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
            env["GEMINI_FORCE_FILE_STORAGE"] = "true"
            env["NO_BROWSER"] = "1"
            val loopbackBypass = AgyProcess.mergeNoProxy(env["NO_PROXY"] ?: env["no_proxy"])
            env["NO_PROXY"] = loopbackBypass
            env["no_proxy"] = loopbackBypass
            if (phoneStorageMounted) {
                env["AGY_PHONE_STORAGE"] =
                    if (executionMode == "proot") PhoneStorage.GUEST_PATH else PhoneStorage.hostRoot()
            }
            val currentPath = env["PATH"] ?: "/system/bin:/system/xbin"
            env["PATH"] = "${installer.binDir.absolutePath}:$currentPath"
            if (executionMode == "proot") {
                AgyProcess.applyProotHostEnvironment(context, installer, env)
            }
            for ((k, v) in AgyAuthHelper.environmentOverrides(authConfig)) {
                env[k] = v
            }
        }

        listener.onLog(
            "[remote-control] launching ($executionMode, cwd=${startDir.absolutePath}): agy remote-control serve",
            "system",
        )
        val proc = pb.start()
        process = proc
        if (!File("/dev/null").exists()) {
            runCatching { proc.outputStream.close() }
        }

        val outThread = thread(name = "agy-rc-stdout", isDaemon = true) {
            pumpStream(proc.inputStream, "rc-stdout")
        }
        val errThread = thread(name = "agy-rc-stderr", isDaemon = true) {
            pumpStream(proc.errorStream, "rc-stderr")
        }
        thread(name = "agy-rc-log-tailer", isDaemon = true) {
            tailDaemonLogDir(logDir, preExistingLogs, launchTimeMs, proc)
        }
        thread(name = "agy-rc-ready-timer", isDaemon = true) {
            try {
                Thread.sleep(READY_GRACE_MS)
            } catch (_: InterruptedException) {
                return@thread
            }
            if (!stopping && proc.isAlive) {
                emitReadyOnce()
            }
            // Wait for Mendel flags / auth hydration before surfacing a startup-only
            // "staying disconnected" policy warning, so transient startup lines never false-alarm.
            try {
                Thread.sleep(POLICY_WARNING_DEBOUNCE_MS)
            } catch (_: InterruptedException) {
                return@thread
            }
            if (!stopping && proc.isAlive && !confirmedConnected) {
                pendingPolicyWarning?.let { listener.onWarning(it) }
            }
        }
        thread(name = "agy-rc-waiter", isDaemon = true) {
            val code = try {
                proc.waitFor()
            } catch (_: InterruptedException) {
                -1
            }
            val expected = stopping
            runCatching { outThread.join(400) }
            runCatching { errThread.join(400) }
            cleanupProcessOnly()
            val exitReason = lastErrorDetail
                ?: lastStdOutputLine?.takeIf { it.isNotBlank() }
            listener.onExit(code, expected, exitReason)
        }
    }

    fun isAlive(): Boolean = process?.isAlive == true

    fun stop() {
        stopping = true
        cleanupProcessOnly()
    }

    private fun buildCommand(): List<String> {
        if (useProot && installer.isProotAvailable()) {
            executionMode = "proot"
            val guestCwd = AgyProcess.resolveProotGuestWorkdir(
                requestedDir = initialWorkingDir,
                homeDir = installer.homeDir,
                phoneStorageMounted = phoneStorageMounted,
            )
            val extraGuestEnv = buildList {
                add("NO_BROWSER=1")
                add("GEMINI_FORCE_FILE_STORAGE=true")
                for ((k, v) in AgyAuthHelper.environmentOverrides(authConfig)) {
                    add("$k=$v")
                }
            }
            return AgyProcess.buildProotCommand(
                installer = installer,
                guestWorkDir = guestCwd,
                phoneStorageMounted = phoneStorageMounted,
                extraWorkspaceBinds = extraWorkspaceBinds,
                guestEnv = extraGuestEnv,
                guestArgs = listOf(
                    installer.resolveProotAgyGuestPath(),
                    "remote-control",
                    "serve",
                ),
            )
        }
        executionMode = "native_bionic"
        return listOf(
            installer.agyBinary.absolutePath,
            "remote-control",
            "serve",
        )
    }

    private fun pumpStream(stream: java.io.InputStream, label: String) {
        try {
            BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { reader ->
                while (true) {
                    val line = reader.readLine() ?: break
                    handleLine(line, label, fromStdio = true)
                }
            }
        } catch (_: Exception) {
            // Stream closed on process exit/stop.
        }
    }

    private fun tailDaemonLogDir(
        logDir: File,
        preExistingLogs: Set<String>,
        launchTimeMs: Long,
        proc: Process,
    ) {
        var activeFile: File? = null
        var offset = 0L
        val lineBuf = ByteArrayOutputStream(512)
        val readBuf = ByteArray(16384)
        var lineTruncated = false

        fun pickDaemonLog(): File? {
            if (!logDir.isDirectory) return null
            val files = logDir.listFiles() ?: return null
            return files
                .filter { f ->
                    f.isFile &&
                        f.name.endsWith(".log") &&
                        f.name !in preExistingLogs &&
                        !f.name.contains("acp", ignoreCase = true) &&
                        f.lastModified() >= launchTimeMs - 1000L
                }
                .maxByOrNull { it.lastModified() }
        }

        fun drainFile(file: File): Boolean {
            var readAny = false
            try {
                if (!file.exists()) return false
                val fileLen = file.length()
                if (fileLen < offset) {
                    offset = 0L
                    lineBuf.reset()
                    lineTruncated = false
                }
                if (fileLen > offset) {
                    RandomAccessFile(file, "r").use { raf ->
                        raf.seek(offset)
                        var remaining = fileLen - offset
                        while (remaining > 0L) {
                            val toRead = remaining.coerceAtMost(readBuf.size.toLong()).toInt()
                            val read = raf.read(readBuf, 0, toRead)
                            if (read <= 0) break
                            readAny = true
                            offset += read
                            remaining -= read
                            for (i in 0 until read) {
                                val b = readBuf[i]
                                if (b == '\n'.code.toByte()) {
                                    val raw = String(lineBuf.toByteArray(), Charsets.UTF_8).trimEnd('\r')
                                    lineBuf.reset()
                                    lineTruncated = false
                                    handleLine(raw, "rc-log", fromStdio = false)
                                } else if (!lineTruncated) {
                                    if (lineBuf.size() < MAX_LOG_LINE_BYTES) {
                                        lineBuf.write(b.toInt())
                                    } else {
                                        lineTruncated = true
                                    }
                                }
                            }
                        }
                    }
                }
            } catch (_: Exception) {
                // Ignore transient rotation / read errors.
            }
            return readAny
        }

        var idleTicks = 0
        while (!stopping && proc.isAlive) {
            val candidate = pickDaemonLog()
            if (candidate != null && candidate.absolutePath != activeFile?.absolutePath) {
                activeFile = candidate
                offset = 0L
                lineBuf.reset()
                lineTruncated = false
            }
            val readAny = activeFile?.let(::drainFile) ?: false
            idleTicks = if (readAny) 0 else (idleTicks + 1).coerceAtMost(6)
            val sleepMs = when {
                idleTicks <= 2 -> 350L
                idleTicks <= 4 -> 1000L
                else -> 2000L
            }
            try {
                Thread.sleep(sleepMs)
            } catch (_: InterruptedException) {
                break
            }
        }
        activeFile?.let(::drainFile)
        if (lineBuf.size() > 0) {
            val tail = String(lineBuf.toByteArray(), Charsets.UTF_8).trimEnd('\r')
            handleLine(tail, "rc-log", fromStdio = false)
        }
    }

    private fun handleLine(rawLine: String, stream: String, fromStdio: Boolean) {
        val trimmed = rawLine.trim()
        if (trimmed.isEmpty()) return
        val redacted = AgyAuthHelper.redactLine(trimmed, authConfig.apiKey)
        if (fromStdio) {
            lastStdOutputLine = redacted
        }
        if (fromStdio || shouldForwardDaemonLog(trimmed)) {
            listener.onLog(redacted, stream)
        }

        val url = extractRemoteControlUrl(trimmed)
        if (url != null) {
            confirmedConnected = true
            pendingPolicyWarning = null
            listener.onWarning(null)
            val prev = detectedUrl
            if (prev == null || (isDirectSessionUrl(url) && !isDirectSessionUrl(prev))) {
                detectedUrl = url
                if (readyEmitted.get()) {
                    listener.onUrlUpdated(url)
                } else {
                    emitReadyOnce()
                }
            }
        }

        if (detectRemoteControlReady(trimmed)) {
            confirmedConnected = true
            pendingPolicyWarning = null
            listener.onWarning(null)
            emitReadyOnce()
            return
        }

        val diagnostic = detectRemoteControlWarning(trimmed)
        if (diagnostic != null) {
            lastErrorDetail = diagnostic.message
            if (diagnostic.debounceOnStartup && !confirmedConnected) {
                // Hold transient startup policy warnings until hydration debounce expires.
                pendingPolicyWarning = diagnostic.message
            } else {
                // Surface non-fatal warning in UI while keeping the daemon process alive.
                listener.onWarning(diagnostic.message)
            }
        }
    }

    private fun emitReadyOnce() {
        if (readyEmitted.compareAndSet(false, true)) {
            listener.onReady(detectedUrl ?: DEFAULT_WEB_URL)
        }
    }

    private fun cleanupProcessOnly() {
        val proc = process
        process = null
        if (proc != null) {
            if (proc.isAlive) {
                proc.destroy()
                try {
                    if (!proc.waitFor(1500, TimeUnit.MILLISECONDS)) {
                        proc.destroyForcibly()
                        runCatching { proc.waitFor(500, TimeUnit.MILLISECONDS) }
                    }
                } catch (_: Exception) {
                    proc.destroyForcibly()
                    runCatching { proc.waitFor(500, TimeUnit.MILLISECONDS) }
                }
            }
            runCatching { proc.inputStream.close() }
            runCatching { proc.errorStream.close() }
        }
    }

    internal data class DiagnosticWarning(
        val message: String,
        val debounceOnStartup: Boolean = false,
    )

    companion object {
        const val DEFAULT_WEB_URL = "https://antigravity.google.com"
        private const val CLI_LOG_DIR_REL_PATH = ".gemini/antigravity-cli/log"
        private const val READY_GRACE_MS = 2200L
        private const val POLICY_WARNING_DEBOUNCE_MS = 6000L
        private const val MAX_LOG_LINE_BYTES = 16384

        private val ANSI_ESCAPE_REGEX = Regex("\\u001B\\[[;\\d]*[ -/]*[@-~]")
        private val DIRECT_RC_URL_REGEX = Regex("https://antigravity\\.google\\.com/r/[^\\s\"'<>`]+")
        private val ANY_RC_URL_REGEX = Regex("https://antigravity\\.google\\.com(?:/[^\\s\"'<>`]*)?")

        internal fun isDirectSessionUrl(url: String): Boolean =
            url.startsWith("https://antigravity.google.com/r/")

        internal fun extractRemoteControlUrl(rawLine: String): String? {
            val cleaned = ANSI_ESCAPE_REGEX.replace(rawLine, "")
            val direct = DIRECT_RC_URL_REGEX.find(cleaned)?.value
                ?.trimEnd('.', ',', ';', ')', ']', '}')
            if (!direct.isNullOrEmpty()) return direct
            val generic = ANY_RC_URL_REGEX.find(cleaned)?.value
                ?.trimEnd('.', ',', ';', ')', ']', '}')
            return generic?.takeIf { it.isNotEmpty() }
        }

        internal fun detectRemoteControlWarning(rawLine: String): DiagnosticWarning? {
            val lower = ANSI_ESCAPE_REGEX.replace(rawLine, "").lowercase()
            // Ignore lines from ordinary non-RC CLI invocations if ever seen.
            if (lower.contains("session toggle is off") ||
                lower.contains("cli launched without --remote-control")
            ) {
                return null
            }
            return when {
                lower.contains("netlinkrib") && lower.contains("permission denied") ->
                    DiagnosticWarning(
                        message = "检测到当前 agy CLI 在 Android 上触发 netlinkrib 断连（上游问题 #2041，已在 v1.5.21 修复），请在「本机引擎」点击检查更新升级 CLI。",
                        debounceOnStartup = false,
                    )

                lower.contains("not signed in") ||
                    lower.contains("not logged into antigravity") ||
                    lower.contains("you are not logged in") ||
                    lower.contains("no oauth token") ->
                    DiagnosticWarning(
                        message = "本机 agy 尚未登录 Google 账号，请先在「本机引擎」完成 Google 登录。",
                        debounceOnStartup = false,
                    )

                lower.contains("remotecontrolenabled value: false") ||
                    lower.contains("remote-control-setting-enabled") ||
                    lower.contains("staying disconnected") ||
                    lower.contains("not enabled for the account") ||
                    lower.contains("remote control is not enabled") ||
                    lower.contains("remote control is disabled") ->
                    DiagnosticWarning(
                        message = "当前 Google 账号暂未开通 Antigravity Remote Control 权限（部分企业/Workspace 账号默认关闭）。",
                        debounceOnStartup = true,
                    )

                lower.contains("gemini_api_key") &&
                    (lower.contains("not supported") || lower.contains("unsupported") || lower.contains("cannot")) ->
                    DiagnosticWarning(
                        message = "Remote Control 仅支持 Google 账号登录，不支持仅 API Key 模式。",
                        debounceOnStartup = false,
                    )

                lower.contains("unknown command") && lower.contains("remote-control") ->
                    DiagnosticWarning(
                        message = "当前安装的 agy CLI 版本暂不支持 remote-control，请在「本机引擎」更新到最新版本。",
                        debounceOnStartup = false,
                    )

                else -> null
            }
        }

        internal fun detectRemoteControlReady(rawLine: String): Boolean {
            val lower = ANSI_ESCAPE_REGEX.replace(rawLine, "").lowercase()
            if (lower.contains("disconnected") || lower.contains("false") || lower.contains("failed")) {
                return false
            }
            if (lower.contains("upgraded to authenticated webrtc datachannel")) {
                return true
            }
            return lower.contains("[remotecontrol]") &&
                (
                    lower.contains("connected") ||
                        lower.contains("registered") ||
                        lower.contains("listening") ||
                        lower.contains("signaling") ||
                        lower.contains("remotecontrolenabled value: true")
                    )
        }

        internal fun shouldForwardDaemonLog(rawLine: String): Boolean {
            val lower = rawLine.lowercase()
            return lower.contains("remotecontrol") ||
                lower.contains("remote-control") ||
                lower.contains("antigravity.google.com") ||
                lower.contains("headless auth") ||
                lower.contains("netlinkrib") ||
                lower.contains("handleincominghandshake") ||
                lower.contains("webrtc datachannel") ||
                lower.contains("not signed in") ||
                lower.contains("not logged") ||
                lower.contains("error") ||
                lower.contains("fatal")
        }
    }
}
