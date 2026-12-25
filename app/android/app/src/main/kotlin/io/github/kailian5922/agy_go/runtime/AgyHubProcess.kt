package io.github.kailian5922.agy_go.runtime

import android.content.Context
import io.github.kailian5922.agy_go.storage.SafBridgeServer
import org.json.JSONObject
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStreamReader
import java.net.ConnectException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLEncoder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Supervises an on-device `agy --hub --hub-port <port>` local Web UI process directly under
 * Android's foreground service (`AgyService`) across Appine Debian 13, PRoot Ubuntu, and
 * Native Bionic backends.
 *
 * Key design invariants:
 *  - Uses the EXACT same `ANTIGRAVITY_APP_DATA_DIR` (`~/.gemini/antigravity-cli`) and OAuth
 *    environment as [AgyProcess] (`agy acp`), so login state, plugins, `mcp_config.json`, and
 *    conversation history stay 100% unified (never diverges via `--app_data_dir`).
 *  - Allocates an available loopback port >= 1024 (preferring 4400) so Appine exposes it 1:1
 *    without low-port remapping.
 *  - Always emits browser-facing URLs with host `localhost` (not `127.0.0.1`) so Google OAuth
 *    loopback checks and web fetch origins succeed cleanly on Android.
 *  - Supports unlimited fresh single-use `#t=<bootstrapToken>` minting via `POST /auth/mint`
 *    (always bypassing system HTTP proxies via direct loopback sockets): prefers a cached
 *    long-lived `sessionToken` (bootstrapped once by exchanging the stdout `#t=` via
 *    `POST /auth` with `Origin: http://localhost:<port>`, which works even under Appine FUSE
 *    where `agy` skips writing `daemon/hub_<port>.json`), falling back to fresh discovery
 *    files and finally single-consume stdout `#t=`.
 *  - Redacts `#t=...`, `csrfToken`, `sessionToken`, `bootstrapToken`, and API keys before emitting any log line.
 *  - Reaps the entire process tree via [ProcessReaper] on stop/destroy to prevent orphan leaks.
 */
class AgyHubProcess(
    private val context: Context,
    private val installer: AgyInstaller,
    private val authConfig: AgyAuthHelper.AuthConfig,
    private val backend: RuntimeBackend,
    private val phoneStorageMounted: Boolean,
    private val extraWorkspaceBinds: List<String>,
    private val initialWorkingDir: String? = null,
    private val preferredPort: Int = DEFAULT_HUB_PORT,
    private val safBridgePort: Int? = null,
    private val safBridgeToken: String? = null,
    private val listener: Listener,
) {
    interface Listener {
        fun onLog(line: String, stream: String)
        fun onReady(port: Int, url: String)
        fun onWarning(message: String?)
        fun onExit(code: Int, expected: Boolean, lastError: String?)
    }

    data class DiscoveryRecord(
        val pid: Int,
        val httpPort: Int,
        val httpsPort: Int?,
        val lsVersion: String?,
        val csrfToken: String,
        val sourceName: String = "",
    )

    @Volatile private var process: Process? = null
    @Volatile private var stopping = false
    @Volatile private var boundPort: Int = preferredPort
    @Volatile private var spawnStartedAtMs: Long = 0L
    @Volatile private var initialBootstrapToken: String? = null
    @Volatile private var initialTokenConsumed = false
    @Volatile private var cachedSessionToken: String? = null
    @Volatile private var mintUnsupported = false
    @Volatile private var lastErrorDetail: String? = null
    @Volatile private var lastStdOutputLine: String? = null
    private val authExchangeLock = Any()
    private val readyEmitted = AtomicBoolean(false)

    var executionMode: String = backend.wireValue
        private set

    fun activePort(): Int = boundPort

    private fun resolveActiveBackend(): RuntimeBackend = when (backend) {
        RuntimeBackend.APPINE -> if (installer.isAppineAvailable()) RuntimeBackend.APPINE else RuntimeBackend.NATIVE_BIONIC
        RuntimeBackend.PROOT -> if (installer.isProotAvailable()) RuntimeBackend.PROOT else RuntimeBackend.NATIVE_BIONIC
        RuntimeBackend.NATIVE_BIONIC -> RuntimeBackend.NATIVE_BIONIC
    }

    fun start() {
        val activeBackend = resolveActiveBackend()
        installer.ensureDirectories()
        runCatching { AgyAuthHelper.applySettings(installer.homeDir, authConfig) }

        val port = allocateAvailablePort(preferredPort)
        boundPort = port
        spawnStartedAtMs = System.currentTimeMillis()
        initialBootstrapToken = null
        initialTokenConsumed = false
        cachedSessionToken = null
        mintUnsupported = false

        val requestedDir = initialWorkingDir?.trim()?.takeIf { it.startsWith("/") }?.let(::File)
        val startDir = if (requestedDir != null && requestedDir.isDirectory) {
            requestedDir
        } else {
            installer.workspaceDir
        }

        val cmd = buildCommand(activeBackend, port)
        val pb = ProcessBuilder(cmd).apply {
            directory(startDir)
            val devNull = File("/dev/null")
            if (devNull.exists()) {
                redirectInput(ProcessBuilder.Redirect.from(devNull))
            }
            val env = environment()
            env["HOME"] = installer.homeDir.absolutePath
            env["USER"] = "agy"
            env["SHELL"] = if (activeBackend.isLinuxContainer) "/bin/sh" else "/system/bin/sh"
            env["TMPDIR"] = File(context.cacheDir, "tmp").apply { mkdirs() }.absolutePath
            env["XDG_CONFIG_HOME"] = File(installer.homeDir, ".config").absolutePath
            env["XDG_CACHE_HOME"] = File(installer.homeDir, ".cache").absolutePath
            env["XDG_DATA_HOME"] = File(installer.homeDir, ".local/share").absolutePath
            env["ANTIGRAVITY_APP_DATA_DIR"] = File(installer.homeDir, ".gemini/antigravity-cli").absolutePath
            env["TERM"] = "xterm-256color"
            env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
            env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "true"
            env["AGY_ENABLE_HUB"] = "1"
            env["NO_BROWSER"] = "1"
            if (env["GOMEMLIMIT"].isNullOrBlank()) {
                env["GOMEMLIMIT"] = "1536MiB"
            }
            // Never force Go's pure-Go DNS resolver on Android; native netd is required for OAuth.
            env.remove("GODEBUG")
            val loopbackBypass = AgyProcess.mergeNoProxy(env["NO_PROXY"] ?: env["no_proxy"])
            env["NO_PROXY"] = loopbackBypass
            env["no_proxy"] = loopbackBypass
            if (phoneStorageMounted) {
                env["AGY_PHONE_STORAGE"] =
                    if (activeBackend.isLinuxContainer) PhoneStorage.GUEST_PATH else PhoneStorage.hostRoot()
            }
            val currentPath = env["PATH"] ?: "/system/bin:/system/xbin"
            env["PATH"] = "${installer.binDir.absolutePath}:$currentPath"
            if (activeBackend == RuntimeBackend.APPINE &&
                safBridgePort != null &&
                safBridgePort > 0 &&
                !safBridgeToken.isNullOrBlank()
            ) {
                env[SafBridgeServer.ENV_TOKEN] = safBridgeToken
            }
            if (activeBackend == RuntimeBackend.PROOT) {
                AgyProcess.applyProotHostEnvironment(context, installer, env)
            }
            for ((k, v) in AgyAuthHelper.environmentOverrides(authConfig)) {
                env[k] = v
            }
        }

        listener.onLog(
            "[hub] launching ($executionMode, port=$port, cwd=${startDir.absolutePath}): agy --hub --hub-port $port",
            "system",
        )
        val proc = pb.start()
        process = proc
        if (!File("/dev/null").exists()) {
            runCatching { proc.outputStream.close() }
        }

        val outThread = thread(name = "agy-hub-stdout", isDaemon = true) {
            pumpStream(proc.inputStream, "hub-stdout")
        }
        val errThread = thread(name = "agy-hub-stderr", isDaemon = true) {
            pumpStream(proc.errorStream, "hub-stderr")
        }
        thread(name = "agy-hub-probe", isDaemon = true) {
            probeUntilReady(proc, port)
        }
        thread(name = "agy-hub-log-tailer", isDaemon = true) {
            tailHubServerLogs(proc)
        }
        thread(name = "agy-hub-waiter", isDaemon = true) {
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

    fun stop(graceMs: Long = 2500L) {
        stopping = true
        val portToRelease = boundPort
        cleanupProcessOnly(graceMs = graceMs)
        if (portToRelease > 0) {
            pruneStaleHubDiscoveryFiles(installer.homeDir, portToRelease)
            waitUntilPortReleased(portToRelease, maxWaitMs = PORT_RELEASE_WAIT_MS)
        }
    }

    /**
     * Mints a fresh browser-ready `http://localhost:<port>/...#t=<bootstrapToken>` URL for
     * opening or reopening the local Hub Web UI without hitting `Missing LS CSRF token cookie`.
     *
     * Resolution order (serialized via [authExchangeLock]):
     *  1. Cached `sessionToken` (`POST /auth/mint`) — instant, works under Appine FUSE.
     *  2. Fresh daemon discovery file (`hub_<port>.json` / `ls_*.json`) -> `POST /auth/mint`.
     *  3. One-time self-bootstrap: exchange stdout `#t=` via `POST /auth` -> cache `sessionToken`
     *     -> immediately mint a fresh `#t=` via `POST /auth/mint`.
     *  4. Fallback: issue unconsumed stdout `#t=` directly.
     */
    fun mintFreshUrl(
        route: String? = null,
        hostTheme: String? = null,
        workspaceUri: String? = null,
    ): String {
        val port = boundPort
        var freshToken: String? = null
        var lastMintFailure: String? = null

        synchronized(authExchangeLock) {
            val cached = cachedSessionToken
            if (!mintUnsupported && !cached.isNullOrBlank()) {
                when (val minted = requestMintedBootstrapToken(port, cached)) {
                    is MintOutcome.Token -> {
                        freshToken = minted.token
                        listener.onLog(
                            "[hub] minted fresh #t bootstrap token via /auth/mint (session)",
                            "system",
                        )
                    }
                    is MintOutcome.Unsupported -> {
                        mintUnsupported = true
                        lastMintFailure = "HTTP ${minted.statusCode}"
                        listener.onLog(
                            "[hub] /auth/mint unsupported (HTTP ${minted.statusCode}); falling back to stdout token",
                            "system",
                        )
                    }
                    is MintOutcome.Failed -> {
                        lastMintFailure = minted.reason
                        if (minted.reason == "HTTP 401" || minted.reason == "HTTP 403") {
                            cachedSessionToken = null
                        }
                    }
                }
            }

            if (freshToken == null && !mintUnsupported) {
                val candidates = findFreshDiscoveryRecords(
                    homeDir = installer.homeDir,
                    port = port,
                    minModifiedMs = spawnStartedAtMs - DISCOVERY_SKEW_MS,
                )
                for (discovery in candidates.take(MAX_MINT_ATTEMPTS)) {
                    when (val minted = requestMintedBootstrapToken(port, discovery.csrfToken)) {
                        is MintOutcome.Token -> {
                            cachedSessionToken = discovery.csrfToken
                            freshToken = minted.token
                            listener.onLog(
                                "[hub] minted fresh #t bootstrap token via /auth/mint (${discovery.sourceName.ifEmpty { "discovery" }})",
                                "system",
                            )
                            break
                        }
                        is MintOutcome.Unsupported -> {
                            mintUnsupported = true
                            lastMintFailure = "HTTP ${minted.statusCode}"
                            listener.onLog(
                                "[hub] /auth/mint unsupported (HTTP ${minted.statusCode}); falling back to stdout token",
                                "system",
                            )
                            break
                        }
                        is MintOutcome.Failed -> {
                            lastMintFailure = minted.reason
                        }
                    }
                }
                if (freshToken == null && candidates.isEmpty() && lastMintFailure == null) {
                    lastMintFailure = "no fresh daemon discovery file"
                }
            }

            if (freshToken == null && !mintUnsupported) {
                val bootTok = initialBootstrapToken
                if (!bootTok.isNullOrBlank() && !initialTokenConsumed) {
                    when (val exchanged = exchangeBootstrapForSessionToken(port, bootTok)) {
                        is SessionOutcome.Token -> {
                            initialTokenConsumed = true
                            cachedSessionToken = exchanged.sessionToken
                            when (val minted = requestMintedBootstrapToken(port, exchanged.sessionToken)) {
                                is MintOutcome.Token -> {
                                    freshToken = minted.token
                                    listener.onLog(
                                        "[hub] bootstrapped session via /auth and minted fresh #t token",
                                        "system",
                                    )
                                }
                                is MintOutcome.Unsupported -> {
                                    mintUnsupported = true
                                    lastMintFailure = "HTTP ${minted.statusCode}"
                                    listener.onLog(
                                        "[hub] /auth/mint unsupported after /auth exchange (HTTP ${minted.statusCode})",
                                        "system",
                                    )
                                }
                                is MintOutcome.Failed -> {
                                    lastMintFailure = "post-auth mint: ${minted.reason}"
                                }
                            }
                        }
                        is SessionOutcome.Failed -> {
                            lastMintFailure = "auth exchange: ${exchanged.reason}"
                        }
                    }
                }
            }

            if (freshToken == null) {
                val fallbackToken = initialBootstrapToken
                if (!fallbackToken.isNullOrBlank() && !initialTokenConsumed) {
                    initialTokenConsumed = true
                    freshToken = fallbackToken
                    listener.onLog(
                        "[hub] issuing initial stdout #t bootstrap token${lastMintFailure?.let { " (mint: $it)" } ?: ""}",
                        "system",
                    )
                } else {
                    listener.onLog(
                        "[hub] opening without fresh #t token (${lastMintFailure ?: if (initialTokenConsumed) "initial token already consumed" else "no stdout token captured"})",
                        "system",
                    )
                }
            }
        }

        return buildHubEntryUrl(
            port = port,
            route = route,
            hostTheme = hostTheme,
            workspaceUri = workspaceUri,
            bootstrapToken = freshToken,
        )
    }

    private fun buildCommand(activeBackend: RuntimeBackend, port: Int): List<String> {
        executionMode = activeBackend.wireValue
        val extraGuestEnv = buildList {
            add("NO_BROWSER=1")
            add("AGY_ENABLE_HUB=1")
            add("GOMEMLIMIT=1536MiB")
            if (activeBackend == RuntimeBackend.APPINE) {
                // Appine serializes guest syscalls on a single BKL; capping GOMAXPROCS avoids
                // 8+ Go P threads spinning on BKL alongside sibling `agy acp` and Android WebView.
                add("GOMAXPROCS=4")
            }
            for ((k, v) in AgyAuthHelper.environmentOverrides(authConfig)) {
                add("$k=$v")
            }
        }

        return when (activeBackend) {
            RuntimeBackend.APPINE -> {
                val guestCwd = AppineRuntime.resolveGuestWorkdir(
                    requestedDir = initialWorkingDir,
                    homeDir = installer.homeDir,
                    phoneStorageMounted = phoneStorageMounted,
                )
                val args = buildList {
                    add(AppineRuntime.GUEST_AGY_PATH)
                    add("--hub")
                    add("--hub-port")
                    add(port.toString())
                    if (guestCwd.isNotBlank()) {
                        add("--add-dir")
                        add(guestCwd)
                    }
                }
                AgyProcess.buildAppineCommand(
                    installer = installer,
                    guestWorkDir = guestCwd,
                    phoneStorageMounted = phoneStorageMounted,
                    extraWorkspaceBinds = extraWorkspaceBinds,
                    safBridgePort = safBridgePort.takeIf { !safBridgeToken.isNullOrBlank() },
                    guestEnv = extraGuestEnv,
                    guestArgs = args,
                )
            }
            RuntimeBackend.PROOT -> {
                val guestCwd = AgyProcess.resolveProotGuestWorkdir(
                    requestedDir = initialWorkingDir,
                    homeDir = installer.homeDir,
                    phoneStorageMounted = phoneStorageMounted,
                )
                val args = buildList {
                    add(installer.resolveProotAgyGuestPath())
                    add("--hub")
                    add("--hub-port")
                    add(port.toString())
                    if (guestCwd.isNotBlank()) {
                        add("--add-dir")
                        add(guestCwd)
                    }
                }
                AgyProcess.buildProotCommand(
                    installer = installer,
                    guestWorkDir = guestCwd,
                    phoneStorageMounted = phoneStorageMounted,
                    extraWorkspaceBinds = extraWorkspaceBinds,
                    guestEnv = extraGuestEnv,
                    guestArgs = args,
                )
            }
            RuntimeBackend.NATIVE_BIONIC -> {
                val hostCwd = initialWorkingDir?.trim()?.takeIf { it.startsWith("/") && File(it).isDirectory }
                    ?: installer.workspaceDir.absolutePath
                buildList {
                    add(installer.agyBinary.absolutePath)
                    add("--hub")
                    add("--hub-port")
                    add(port.toString())
                    if (hostCwd.isNotBlank()) {
                        add("--add-dir")
                        add(hostCwd)
                    }
                }
            }
        }
    }

    private fun pumpStream(stream: java.io.InputStream, label: String) {
        try {
            BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { reader ->
                while (true) {
                    val line = reader.readLine() ?: break
                    handleLine(line, label)
                }
            }
        } catch (_: Exception) {
            // Stream closed on process exit/stop.
        }
    }

    private fun handleLine(rawLine: String, label: String) {
        val redacted = redactHubLogLine(rawLine, authConfig.apiKey)
        if (redacted.isNotBlank()) {
            lastStdOutputLine = redacted
            listener.onLog(redacted, label)
        }

        val detectedErr = detectHubError(rawLine)
        if (detectedErr != null) {
            lastErrorDetail = detectedErr
            listener.onWarning(detectedErr)
        }

        val extractedUrl = extractHubUrl(rawLine)
        if (extractedUrl != null) {
            val normalized = normalizeToLocalhost(extractedUrl)
            val parsedPort = extractPortFromUrl(normalized)
            if (parsedPort != null && parsedPort > 0) {
                boundPort = parsedPort
            }
            val tok = extractBootstrapToken(normalized)
            if (!tok.isNullOrBlank()) {
                initialBootstrapToken = tok
            }
            // Emit bare localhost URL on readiness — never leak or consume `#t=`
            // here so the caller's `mintFreshUrl()` is the single token issuer.
            emitReadyOnce(boundPort, buildHubEntryUrl(port = boundPort))
        }
    }

    private fun probeUntilReady(proc: Process, port: Int) {
        val deadline = System.currentTimeMillis() + STARTUP_PROBE_TIMEOUT_MS
        var firstReachableAtMs = 0L
        while (!stopping && proc.isAlive && !readyEmitted.get() && System.currentTimeMillis() < deadline) {
            val now = System.currentTimeMillis()
            val reachable = isLoopbackPortReachable(port)
            if (reachable) {
                if (firstReachableAtMs == 0L) {
                    firstReachableAtMs = now
                    listener.onLog(
                        "[hub] localhost:$port reachable; waiting for bootstrap token or daemon discovery",
                        "system",
                    )
                }
                val discovery = findFreshDiscoveryRecords(
                    homeDir = installer.homeDir,
                    port = port,
                    minModifiedMs = spawnStartedAtMs - DISCOVERY_SKEW_MS,
                )
                if (discovery.isNotEmpty() || !initialBootstrapToken.isNullOrBlank()) {
                    emitReadyOnce(port, buildHubEntryUrl(port = port))
                    return
                }
                // Wait a grace window measured AFTER port becomes reachable (not from
                // process spawn, because Appine DBT startup exceeds 2s) so stdout has
                // time to flush `http://localhost:<port>/#t=<token>` or write discovery JSON.
                if (now - firstReachableAtMs >= STDOUT_TOKEN_GRACE_MS) {
                    listener.onLog(
                        "[hub] port $port ready after ${STDOUT_TOKEN_GRACE_MS}ms grace (no discovery/stdout token yet)",
                        "system",
                    )
                    emitReadyOnce(port, buildHubEntryUrl(port = port))
                    return
                }
            }
            try {
                Thread.sleep(PROBE_INTERVAL_MS)
            } catch (_: InterruptedException) {
                return
            }
        }
    }

    private fun tailHubServerLogs(proc: Process) {
        val logDir = File(installer.homeDir, ".gemini/antigravity-cli/log")
        val offsets = HashMap<String, Long>()
        var forwarded = 0
        val minMtime = spawnStartedAtMs - DISCOVERY_SKEW_MS
        while (!stopping && proc.isAlive && forwarded < MAX_HUB_SERVER_LOG_LINES) {
            try {
                Thread.sleep(HUB_LOG_TAIL_POLL_MS)
            } catch (_: InterruptedException) {
                return
            }
            if (stopping || !proc.isAlive) break
            val files = logDir.listFiles()?.filter { f ->
                f.isFile &&
                    f.name.endsWith(".log") &&
                    !f.name.startsWith("acp", ignoreCase = true) &&
                    f.lastModified() >= minMtime
            }?.sortedByDescending { it.lastModified() }?.take(3).orEmpty()
            for (file in files) {
                if (forwarded >= MAX_HUB_SERVER_LOG_LINES) break
                val key = file.name
                val len = file.length()
                val prev = offsets[key] ?: 0L
                val start = if (len < prev) 0L else prev
                if (len <= start) continue
                runCatching {
                    java.io.RandomAccessFile(file, "r").use { raf ->
                        raf.seek(start)
                        val toRead = (len - start).coerceAtMost(32_768L).toInt()
                        val buf = ByteArray(toRead)
                        val read = raf.read(buf)
                        if (read > 0) {
                            offsets[key] = start + read
                            val text = String(buf, 0, read, Charsets.UTF_8)
                            for (raw in text.lineSequence()) {
                                if (forwarded >= MAX_HUB_SERVER_LOG_LINES) break
                                val line = raw.trim()
                                if (shouldForwardHubServerLogLine(line)) {
                                    forwarded++
                                    listener.onLog(redactHubLogLine(line, authConfig.apiKey), "hub-log")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private fun emitReadyOnce(port: Int, url: String) {
        if (readyEmitted.compareAndSet(false, true)) {
            listener.onReady(port, normalizeToLocalhost(url))
        }
    }

    private fun cleanupProcessOnly(graceMs: Long = 2500L) {
        val p = process
        process = null
        cachedSessionToken = null
        if (p != null) {
            runCatching { ProcessReaper.terminateProcessTree(p, graceMs = graceMs) }
            runCatching { p.inputStream.close() }
            runCatching { p.errorStream.close() }
            runCatching { p.outputStream.close() }
        }
    }

    internal sealed class SessionOutcome {
        data class Token(val sessionToken: String) : SessionOutcome()
        data class Failed(val reason: String) : SessionOutcome()
    }

    internal sealed class MintOutcome {
        data class Token(val token: String) : MintOutcome()
        data class Unsupported(val statusCode: Int) : MintOutcome()
        data class Failed(val reason: String) : MintOutcome()
    }

    internal data class LoopbackHttpResponse(
        val statusCode: Int,
        val body: String,
    )

    companion object {
        const val DEFAULT_HUB_PORT = 4400
        private const val MAX_ROTATED_HUB_PORT = 4499
        private const val STARTUP_PROBE_TIMEOUT_MS = 35_000L
        private const val STDOUT_TOKEN_GRACE_MS = 6_000L
        private const val PORT_RELEASE_WAIT_MS = 800L
        private const val PORT_RELEASE_POLL_MS = 50L
        private const val HUB_LOG_TAIL_POLL_MS = 2_000L
        private const val MAX_HUB_SERVER_LOG_LINES = 40
        private const val PROBE_INTERVAL_MS = 200L
        private const val DISCOVERY_SKEW_MS = 2_000L
        private const val MAX_DISCOVERY_BYTES = 4096L
        private const val MAX_MINT_ATTEMPTS = 3
        private const val MAX_LOOPBACK_HTTP_BYTES = 64 * 1024

        private val ANSI_REGEX = Regex("\\u001B\\[[;\\d]*[ -/]*[@-~]")
        private val GLOG_WARN_ERR_REGEX = Regex("^[WEF]\\d{4}\\s+\\d{2}:\\d{2}:\\d{2}\\.")
        private val LOCAL_HUB_URL_REGEX = Regex(
            """http://(?:127\.0\.0\.1|localhost):(\d{2,5})(?:/[^\s"'<>`]*)?""",
            RegexOption.IGNORE_CASE,
        )
        private val FRAGMENT_TOKEN_REGEX = Regex("""(?i)(#(?:[^&\s"'<>]*&)?t=)([^&\s"'<>]+)""")
        private val JSON_SECRET_FIELD_REGEX = Regex(
            """(?i)("(?:csrfToken|sessionToken|bootstrapToken|x-codeium-csrf-token)"\s*:\s*")[^"]+(")""",
        )
        private val HEADER_CSRF_REGEX = Regex(
            """(?i)(x-codeium-csrf-token\s*[:=]\s*)[^\s"',}]+""",
        )
        private val LS_DISCOVERY_NAME_REGEX = Regex("""^ls_[A-Za-z0-9_-]+\.json$""")
        private val HUB_DISCOVERY_NAME_REGEX = Regex("""^hub_(\d+)\.json$""")

        /**
         * Exchanges the single-use stdout `#t=<bootstrapToken>` once against `POST /auth`
         * (with matching `Host: localhost:<port>` and `Origin: http://localhost:<port>`)
         * to obtain the long-lived `sessionToken` (`csrfToken`) valid for the entire lifetime
         * of this `agy --hub` process — even on Appine FUSE where `hub_<port>.json` is skipped.
         */
        internal fun exchangeBootstrapForSessionToken(
            port: Int,
            bootstrapToken: String,
        ): SessionOutcome {
            return try {
                val payload = JSONObject()
                    .put("bootstrapToken", bootstrapToken)
                    .toString()
                    .toByteArray(Charsets.UTF_8)
                val resp = postLoopbackHttp(
                    port = port,
                    path = "/auth",
                    headers = mapOf("Content-Type" to "application/json"),
                    body = payload,
                )
                if (resp.statusCode !in 200..299) {
                    return SessionOutcome.Failed("HTTP ${resp.statusCode}")
                }
                val json = JSONObject(resp.body)
                val sessionTok = json.optString("sessionToken", "").trim()
                if (sessionTok.isNotEmpty()) {
                    SessionOutcome.Token(sessionTok)
                } else {
                    SessionOutcome.Failed("empty sessionToken")
                }
            } catch (e: Exception) {
                SessionOutcome.Failed(e.javaClass.simpleName)
            }
        }

        /**
         * Mints a fresh single-use `#t=<bootstrapToken>` via `POST /auth/mint` authenticated
         * with `x-codeium-csrf-token` (from cached `sessionToken` or fresh daemon discovery JSON).
         */
        internal fun requestMintedBootstrapToken(
            port: Int,
            csrfToken: String,
        ): MintOutcome {
            return try {
                val resp = postLoopbackHttp(
                    port = port,
                    path = "/auth/mint",
                    headers = mapOf("x-codeium-csrf-token" to csrfToken),
                    body = ByteArray(0),
                )
                if (resp.statusCode == 404 || resp.statusCode == 405) {
                    return MintOutcome.Unsupported(resp.statusCode)
                }
                if (resp.statusCode !in 200..299) {
                    return MintOutcome.Failed("HTTP ${resp.statusCode}")
                }
                val json = JSONObject(resp.body)
                val tok = json.optString("bootstrapToken", "").trim()
                if (tok.isNotEmpty()) MintOutcome.Token(tok) else MintOutcome.Failed("empty bootstrapToken")
            } catch (e: Exception) {
                MintOutcome.Failed(e.javaClass.simpleName)
            }
        }

        /**
         * Sends a direct loopback HTTP/1.1 POST to `127.0.0.1:<port>` with explicit
         * `Host: localhost:<port>` and `Origin: http://localhost:<port>` headers.
         *
         * Using a direct [Socket] guarantees both complete bypass of Android/Clash HTTP proxies
         * AND verbatim `Host`/`Origin` headers across both Android ART and OpenJDK unit tests
         * (where `HttpURLConnection` silently strips restricted headers like `Origin`/`Host`).
         */
        internal fun postLoopbackHttp(
            port: Int,
            path: String,
            headers: Map<String, String> = emptyMap(),
            body: ByteArray = ByteArray(0),
            connectTimeoutMs: Int = 1500,
            readTimeoutMs: Int = 2500,
        ): LoopbackHttpResponse {
            var lastConnectErr: ConnectException? = null
            for (attempt in 0 until 2) {
                val sock = Socket()
                try {
                    sock.connect(InetSocketAddress("127.0.0.1", port), connectTimeoutMs)
                } catch (e: ConnectException) {
                    runCatching { sock.close() }
                    lastConnectErr = e
                    if (attempt == 0) {
                        try {
                            Thread.sleep(120L)
                        } catch (_: InterruptedException) {
                            Thread.currentThread().interrupt()
                            throw e
                        }
                        continue
                    }
                    throw e
                }

                // Once connected, never retry automatically so single-use tokens are not double-posted.
                sock.use { s ->
                    s.soTimeout = readTimeoutMs
                    s.tcpNoDelay = true
                    val req = StringBuilder()
                        .append("POST ").append(path).append(" HTTP/1.1\r\n")
                        .append("Host: localhost:").append(port).append("\r\n")
                        .append("Origin: http://localhost:").append(port).append("\r\n")
                        .append("Connection: close\r\n")
                    for ((k, v) in headers) {
                        val safeKey = k.replace("\r", "").replace("\n", "")
                        val safeVal = v.replace("\r", "").replace("\n", "")
                        req.append(safeKey).append(": ").append(safeVal).append("\r\n")
                    }
                    req.append("Content-Length: ").append(body.size).append("\r\n\r\n")

                    val out = s.getOutputStream()
                    out.write(req.toString().toByteArray(Charsets.ISO_8859_1))
                    if (body.isNotEmpty()) {
                        out.write(body)
                    }
                    out.flush()

                    val raw = ByteArrayOutputStream()
                    val buf = ByteArray(4096)
                    val input = s.getInputStream()
                    while (raw.size() < MAX_LOOPBACK_HTTP_BYTES) {
                        val n = input.read(buf, 0, minOf(buf.size, MAX_LOOPBACK_HTTP_BYTES - raw.size()))
                        if (n <= 0) break
                        raw.write(buf, 0, n)
                    }
                    return parseLoopbackHttpResponse(raw.toByteArray())
                }
            }
            throw lastConnectErr ?: ConnectException("Failed to connect to 127.0.0.1:$port")
        }

        private fun parseLoopbackHttpResponse(bytes: ByteArray): LoopbackHttpResponse {
            val text = String(bytes, Charsets.ISO_8859_1)
            val crlfSep = text.indexOf("\r\n\r\n")
            val (headerBlock, bodyStart) = if (crlfSep >= 0) {
                text.substring(0, crlfSep) to (crlfSep + 4)
            } else {
                val lfSep = text.indexOf("\n\n")
                if (lfSep >= 0) text.substring(0, lfSep) to (lfSep + 2) else text to bytes.size
            }
            val lines = headerBlock.lines()
            val statusLine = lines.firstOrNull().orEmpty()
            val statusCode = statusLine.split(' ').getOrNull(1)?.toIntOrNull() ?: 0
            val isChunked = lines.drop(1).any { line ->
                val idx = line.indexOf(':')
                idx > 0 &&
                    line.substring(0, idx).trim().equals("Transfer-Encoding", ignoreCase = true) &&
                    line.substring(idx + 1).lowercase().contains("chunked")
            }
            val bodyBytes = if (bodyStart < bytes.size) {
                bytes.copyOfRange(bodyStart, bytes.size)
            } else {
                ByteArray(0)
            }
            val decodedBytes = if (isChunked) decodeChunkedBody(bodyBytes) else bodyBytes
            return LoopbackHttpResponse(
                statusCode = statusCode,
                body = String(decodedBytes, Charsets.UTF_8),
            )
        }

        private fun decodeChunkedBody(raw: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            var pos = 0
            while (pos < raw.size) {
                var lineEnd = pos
                while (lineEnd < raw.size && raw[lineEnd] != '\n'.code.toByte()) {
                    lineEnd++
                }
                if (lineEnd >= raw.size) break
                val sizeStr = String(raw, pos, lineEnd - pos, Charsets.ISO_8859_1)
                    .trim()
                    .substringBefore(';')
                    .trim()
                val chunkSize = sizeStr.toIntOrNull(16) ?: break
                pos = lineEnd + 1
                if (chunkSize == 0) break
                val avail = minOf(chunkSize, raw.size - pos)
                if (avail > 0) {
                    out.write(raw, pos, avail)
                }
                pos += avail
                if (pos < raw.size && raw[pos] == '\r'.code.toByte()) pos++
                if (pos < raw.size && raw[pos] == '\n'.code.toByte()) pos++
            }
            return out.toByteArray()
        }

        /**
         * Advances the preferred local Hub port across `[DEFAULT_HUB_PORT, MAX_ROTATED_HUB_PORT]`
         * so each stopped -> restarted `agy --hub` process gets a brand-new browser origin.
         */
        internal fun nextRotatedHubPort(currentPort: Int): Int {
            return if (currentPort in DEFAULT_HUB_PORT until MAX_ROTATED_HUB_PORT) {
                currentPort + 1
            } else {
                DEFAULT_HUB_PORT
            }
        }

        internal fun shouldForwardHubServerLogLine(line: String): Boolean {
            if (line.isBlank()) return false
            if (GLOG_WARN_ERR_REGEX.containsMatchIn(line)) return true
            val lower = line.lowercase()
            return lower.contains("deadline exceeded") ||
                lower.contains("timed out") ||
                lower.contains("panic:") ||
                lower.contains("fatal") ||
                lower.contains("csrf")
        }

        /**
         * Removes stale `hub_<port>.json` descriptors across candidate daemon dirs after stopping
         * `agy --hub` so an ungraceful exit cannot leave orphaned port discovery files behind.
         */
        internal fun pruneStaleHubDiscoveryFiles(homeDir: File, port: Int) {
            if (port !in 1..65535) return
            for (dir in candidateDaemonDirs(homeDir)) {
                val target = File(dir, "hub_$port.json")
                if (target.isFile) {
                    runCatching { target.delete() }
                }
            }
        }

        fun allocateAvailablePort(preferredPort: Int = DEFAULT_HUB_PORT): Int {
            if (preferredPort in 1024..65535) {
                try {
                    ServerSocket(preferredPort, 1, InetAddress.getByName("127.0.0.1")).use {
                        return it.localPort
                    }
                } catch (_: Exception) {
                    // Preferred port busy; fall back to an ephemeral port >= 1024.
                }
            }
            ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use {
                return it.localPort
            }
        }

        private fun isLoopbackPortReachable(port: Int): Boolean {
            return try {
                Socket().use { sock ->
                    sock.connect(java.net.InetSocketAddress("127.0.0.1", port), 350)
                    true
                }
            } catch (_: Exception) {
                false
            }
        }

        /**
         * Waits briefly after reaping `agy --hub` until the kernel closes the loopback listening
         * socket so an immediate Stop -> Reopen cycle does not collide with a dying listener.
         */
        internal fun waitUntilPortReleased(
            port: Int,
            maxWaitMs: Long = PORT_RELEASE_WAIT_MS,
            pollIntervalMs: Long = PORT_RELEASE_POLL_MS,
            reachabilityCheck: (Int) -> Boolean = ::isLoopbackPortReachable,
        ): Boolean {
            if (port !in 1..65535) return true
            val deadline = System.currentTimeMillis() + maxWaitMs.coerceAtLeast(0L)
            while (reachabilityCheck(port)) {
                if (System.currentTimeMillis() >= deadline) return false
                try {
                    Thread.sleep(pollIntervalMs.coerceIn(10L, 200L))
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return !reachabilityCheck(port)
                }
            }
            return true
        }

        fun extractHubUrl(rawLine: String): String? {
            if (rawLine.isBlank()) return null
            val cleaned = rawLine.replace(ANSI_REGEX, "").trim()
            val afterPrefix = if (cleaned.contains("ANTIGRAVITY_OPEN_URL:")) {
                cleaned.substringAfter("ANTIGRAVITY_OPEN_URL:").trim()
            } else {
                cleaned
            }
            val match = LOCAL_HUB_URL_REGEX.find(afterPrefix) ?: return null
            return match.value.trimEnd('.', ',', ';', ')', ']', '}')
        }

        fun normalizeToLocalhost(url: String): String {
            return url.replaceFirst(
                Regex("""^http://127\.0\.0\.1(?=:\d)""", RegexOption.IGNORE_CASE),
                "http://localhost",
            )
        }

        fun extractPortFromUrl(url: String): Int? {
            val match = LOCAL_HUB_URL_REGEX.find(url) ?: return null
            return match.groupValues.getOrNull(1)?.toIntOrNull()
        }

        fun extractBootstrapToken(url: String): String? {
            val match = FRAGMENT_TOKEN_REGEX.find(url) ?: return null
            return match.groupValues.getOrNull(2)?.takeIf { it.isNotBlank() }
        }

        /**
         * Constructs the canonical `http://localhost:<port>/...` URL with optional deep-link
         * route (e.g. `c/<conversationId>`), theme hint, workspace URI, and single-use `#t=`.
         */
        fun buildHubEntryUrl(
            port: Int,
            route: String? = null,
            hostTheme: String? = null,
            workspaceUri: String? = null,
            bootstrapToken: String? = null,
        ): String {
            val sb = StringBuilder("http://localhost:").append(port).append('/')
            val cleanRoute = route?.trim()?.trimStart('/')
            if (!cleanRoute.isNullOrEmpty()) {
                sb.append(cleanRoute)
            }
            val params = mutableListOf<String>()
            val theme = hostTheme?.trim()
            if (!theme.isNullOrEmpty()) {
                params.add("hostTheme=${URLEncoder.encode(theme, "UTF-8")}")
            }
            val ws = workspaceUri?.trim()
            if (!ws.isNullOrEmpty()) {
                params.add("workspaceUri=${URLEncoder.encode(ws, "UTF-8")}")
            }
            if (params.isNotEmpty()) {
                sb.append('?').append(params.joinToString("&"))
            }
            val tok = bootstrapToken?.trim()
            if (!tok.isNullOrEmpty()) {
                sb.append("#t=").append(tok)
            }
            return sb.toString()
        }

        fun redactHubLogLine(rawLine: String, apiKey: String = ""): String {
            val base = AgyAuthHelper.redactLine(rawLine.replace(ANSI_REGEX, ""), apiKey)
            return base
                .replace(FRAGMENT_TOKEN_REGEX, "$1[REDACTED_TOKEN]")
                .replace(JSON_SECRET_FIELD_REGEX, "$1[REDACTED_TOKEN]$2")
                .replace(HEADER_CSRF_REGEX, "$1[REDACTED_TOKEN]")
        }

        fun candidateDaemonDirs(homeDir: File): List<File> = listOf(
            File(homeDir, ".gemini/antigravity-cli/daemon"),
            File(homeDir, ".gemini/antigravity/daemon"),
            File(homeDir, ".gemini/daemon"),
            File(homeDir, ".cache/antigravity-cli/daemon"),
            File(homeDir, ".local/share/antigravity-cli/daemon"),
        )

        /**
         * Lists candidate `hub_<port>.json` and `ls_<hash>.json` discovery files across
         * CLI and legacy daemon directories (strictly excluding `.keeper`/`.host` sidecars),
         * prioritizing exact `hub_<port>.json` matches and then newest `ls_*.json` files.
         */
        fun candidateDiscoveryFiles(homeDir: File, port: Int): List<File> {
            val dirs = candidateDaemonDirs(homeDir)
            val exactHubs = dirs.map { File(it, "hub_$port.json") }
            val lsFiles = dirs
                .filter { it.isDirectory }
                .flatMap { dir ->
                    dir.listFiles()?.filter { f ->
                        f.isFile && LS_DISCOVERY_NAME_REGEX.matches(f.name)
                    }.orEmpty()
                }
                .sortedByDescending { it.lastModified() }
            return exactHubs + lsFiles
        }

        fun parseDiscoveryFile(
            file: File,
            expectedPort: Int,
            minModifiedMs: Long = 0L,
        ): DiscoveryRecord? {
            if (!file.isFile) return null
            val size = file.length()
            if (size <= 0L || size > MAX_DISCOVERY_BYTES) return null
            if (minModifiedMs > 0L && file.lastModified() < minModifiedMs) return null
            return try {
                val json = JSONObject(file.readText(Charsets.UTF_8))
                val httpPort = json.optInt("httpPort", -1)
                if (expectedPort > 0) {
                    if (httpPort != expectedPort) return null
                } else if (httpPort !in 1..65535) {
                    return null
                }
                val pid = json.optInt("pid", -1)
                if (pid <= 0) return null
                val csrf = json.optString("csrfToken", "").trim()
                if (csrf.isEmpty()) return null
                DiscoveryRecord(
                    pid = pid,
                    httpPort = httpPort,
                    httpsPort = json.optInt("httpsPort", -1).takeIf { it > 0 },
                    lsVersion = json.optString("lsVersion", "").takeIf { it.isNotBlank() },
                    csrfToken = csrf,
                    sourceName = file.name,
                )
            } catch (_: Exception) {
                null
            }
        }

        /**
         * Returns ordered fresh discovery records for `/auth/mint`: exact `httpPort == port`
         * matches (`hub_<port>.json` and `ls_<hash>.json`) first, followed by any fresh
         * `ls_<hash>.json` / `hub_*.json` written after [minModifiedMs] whose CSRF token may
         * still back the Hub proxy even when `httpPort` holds an internal LS port.
         */
        fun findFreshDiscoveryRecords(
            homeDir: File,
            port: Int,
            minModifiedMs: Long,
        ): List<DiscoveryRecord> {
            val out = mutableListOf<DiscoveryRecord>()
            val seenCsrf = LinkedHashSet<String>()

            for (file in candidateDiscoveryFiles(homeDir, port)) {
                val parsed = parseDiscoveryFile(
                    file = file,
                    expectedPort = port,
                    minModifiedMs = minModifiedMs,
                )
                if (parsed != null && seenCsrf.add(parsed.csrfToken)) {
                    out.add(parsed)
                }
            }

            // Secondary fallback: fresh `ls_<hash>.json` / `hub_*.json` written by this spawn
            // whose `httpPort` is the sidecar LS port while sharing the Hub's CSRF token.
            if (minModifiedMs > 0L) {
                val extraFiles = candidateDaemonDirs(homeDir)
                    .filter { it.isDirectory }
                    .flatMap { dir ->
                        dir.listFiles()?.filter { f ->
                            f.isFile &&
                                (LS_DISCOVERY_NAME_REGEX.matches(f.name) ||
                                    HUB_DISCOVERY_NAME_REGEX.matches(f.name))
                        }.orEmpty()
                    }
                    .sortedByDescending { it.lastModified() }
                for (file in extraFiles) {
                    val parsed = parseDiscoveryFile(
                        file = file,
                        expectedPort = 0,
                        minModifiedMs = minModifiedMs,
                    )
                    if (parsed != null && seenCsrf.add(parsed.csrfToken)) {
                        out.add(parsed)
                        if (out.size >= MAX_MINT_ATTEMPTS) break
                    }
                }
            }
            return out
        }

        fun findFreshDiscoveryRecord(homeDir: File, port: Int, minModifiedMs: Long): DiscoveryRecord? {
            for (file in candidateDiscoveryFiles(homeDir, port)) {
                val parsed = parseDiscoveryFile(file, expectedPort = port, minModifiedMs = minModifiedMs)
                if (parsed != null) return parsed
            }
            return null
        }

        fun detectHubError(rawLine: String): String? {
            val lower = rawLine.replace(ANSI_REGEX, "").lowercase()
            if (lower.isBlank()) return null
            if ((lower.contains("unknown flag") || lower.contains("flag provided but not defined")) &&
                lower.contains("hub")
            ) {
                return "当前 agy CLI 版本暂不支持 --hub 本地网页版，请在「本机引擎」更新 CLI 至 v1.6.0+。"
            }
            if (lower.contains("address already in use") || lower.contains("eaddrinuse")) {
                return "本地 Hub 端口被占用，请重试自动分配空闲端口。"
            }
            if (lower.contains("not signed in") ||
                lower.contains("not logged into antigravity") ||
                lower.contains("no oauth token")
            ) {
                return "尚未登录 Google 账号，请先在「本机引擎」完成登录，或打开网页版后按引导登录。"
            }
            return null
        }
    }
}
