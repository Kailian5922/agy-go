package io.github.kailian5922.agy_go.runtime

import org.json.JSONObject
import java.io.File

/**
 * Manages `~/.gemini/antigravity-cli/settings.json` inside the app-private HOME directory
 * so AGY Go stays aligned with official Antigravity CLI (`agy`) settings:
 * - Auth mode (Google Account OAuth vs Gemini API Key)
 * - Execution mode (`agentMode`: "", "accept-edits", "auto", "plan")
 * - Tool permission preset (`toolPermission`: "strict", "request-review", "proceed-in-sandbox", "always-proceed")
 * - Artifact review policy (`artifactReviewPolicy`), `allowNonWorkspaceAccess`, `queuedMessages`
 *
 * Unknown keys (`permissions`, `mcpServers`, `customModelsConfig`, etc.) are always preserved.
 */
object AgyAuthHelper {

    data class AuthConfig(
        val mode: String = MODE_OAUTH, // "oauth" | "gemini_api_key"
        val apiKey: String = "",
        val baseUrl: String = "",
    )

    data class ExecutionPolicy(
        val agentMode: String = "", // "" (default) | "accept-edits" | "auto" | "plan"
        val toolPermission: String = "request-review", // "strict" | "request-review" | "proceed-in-sandbox" | "always-proceed"
        val artifactReviewPolicy: String = "asks-for-review", // "asks-for-review" | "always-proceed"
        val allowNonWorkspaceAccess: Boolean = false,
        val queuedMessages: String = "queue", // "queue" | "send-immediately"
        val activeMainAgent: String = "", // "" (official default) | custom/plugin agent name passed to `agy acp --agent`
    ) {
        val skipPermissions: Boolean get() = toolPermission == "always-proceed"
        val sanitizedMainAgent: String get() = sanitizeMainAgentName(activeMainAgent)
    }

    private val SAFE_AGENT_NAME_REGEX = Regex("^[A-Za-z0-9._:@/-]{1,128}$")

    fun sanitizeMainAgentName(raw: String?): String {
        val trimmed = raw?.replace(Regex("[\\u0000\\r\\n]+"), "")?.trim() ?: ""
        if (trimmed.isEmpty() || trimmed.equals("default", ignoreCase = true)) return ""
        if (trimmed.startsWith("-")) return ""
        return if (SAFE_AGENT_NAME_REGEX.matches(trimmed)) trimmed else ""
    }

    const val MODE_OAUTH = "oauth"
    const val MODE_GEMINI_API_KEY = "gemini_api_key"

    fun settingsFile(homeDir: File): File =
        File(homeDir, ".gemini/antigravity-cli/settings.json")

    private val GEMINI_KEY_REGEX = Regex("AIza[0-9A-Za-z_-]{20,}")
    private val OAUTH_TOKEN_REGEX = Regex("ya29\\.[0-9A-Za-z._-]{20,}")
    private val OAUTH_REFRESH_REGEX = Regex("1//[0-9A-Za-z._-]{20,}")
    private val BEARER_TOKEN_REGEX = Regex("(?i)Bearer\\s+[A-Za-z0-9._~+/=-]{12,}")
    private val AUTH_CODE_QUERY_REGEX = Regex("(?i)([?&]code=)[^&\\s\"']+")

    private fun readJson(file: File): JSONObject {
        if (!file.exists()) return JSONObject()
        return try {
            JSONObject(file.readText())
        } catch (_: Exception) {
            runCatching {
                val backup = File(file.parentFile, "${file.name}.bak")
                if (!backup.exists()) file.copyTo(backup, overwrite = false)
            }
            JSONObject()
        }
    }

    private fun writeJsonAtomic(file: File, json: JSONObject) {
        val parent = file.parentFile ?: return
        parent.mkdirs()
        val tmp = File.createTempFile(".settings.", ".tmp", parent)
        try {
            tmp.writeText(json.toString(2))
            tmp.setReadable(false, false)
            tmp.setReadable(true, true)
            tmp.setWritable(false, false)
            tmp.setWritable(true, true)
            if (!tmp.renameTo(file)) {
                tmp.copyTo(file, overwrite = true)
                file.setReadable(false, false)
                file.setReadable(true, true)
                file.setWritable(false, false)
                file.setWritable(true, true)
                tmp.delete()
            }
        } catch (t: Throwable) {
            tmp.delete()
            throw t
        }
    }

    fun applySettings(homeDir: File, config: AuthConfig, policy: ExecutionPolicy? = null) {
        val file = settingsFile(homeDir)
        val json = readJson(file)

        if (config.mode == MODE_GEMINI_API_KEY && config.apiKey.isNotBlank()) {
            json.put("modelProvider", "gemini")
        } else {
            json.remove("modelProvider")
            cleanupApiKeyResidue(homeDir)
        }

        if (policy != null) {
            applyPolicyKeys(json, policy)
        }

        writeJsonAtomic(file, json)
    }

    /**
     * Removes stale API-key auth residue files written by external or previous
     * `agy` sessions when switching back to Google OAuth mode (adapted from DSH Go).
     */
    fun cleanupApiKeyResidue(homeDir: File) {
        val residueFiles = listOf(
            File(homeDir, ".gemini/antigravity-cli/agy-auth.json"),
            File(homeDir, ".config/antigravity/agy-auth.json"),
        )
        for (file in residueFiles) {
            if (file.isFile) {
                runCatching { file.delete() }
            }
        }
    }

    fun applyExecutionPolicy(homeDir: File, policy: ExecutionPolicy) {
        val file = settingsFile(homeDir)
        val json = readJson(file)
        applyPolicyKeys(json, policy)
        writeJsonAtomic(file, json)
    }

    private fun applyPolicyKeys(json: JSONObject, policy: ExecutionPolicy) {
        if (policy.agentMode.isBlank() || policy.agentMode == "default") {
            json.put("agentMode", "")
        } else {
            json.put("agentMode", policy.agentMode)
        }
        json.put("toolPermission", policy.toolPermission)
        json.put("artifactReviewPolicy", policy.artifactReviewPolicy)
        json.put("allowNonWorkspaceAccess", policy.allowNonWorkspaceAccess)
        json.put("queuedMessages", policy.queuedMessages)
    }

    fun environmentOverrides(config: AuthConfig): Map<String, String> {
        val env = mutableMapOf<String, String>()
        if (config.mode == MODE_GEMINI_API_KEY && config.apiKey.isNotBlank()) {
            env["GEMINI_API_KEY"] = config.apiKey.trim()
            if (config.baseUrl.isNotBlank()) {
                env["GOOGLE_GEMINI_BASE_URL"] = config.baseUrl.trim()
            }
        }
        return env
    }

    /**
     * Checks whether on-device Google OAuth credentials written by `agy acp --login` / `agy`
     * are present in the app-private HOME directory.
     */
    fun hasOAuthCredentials(homeDir: File): Boolean {
        val candidates = listOf(
            File(homeDir, ".gemini/antigravity-cli/antigravity-oauth-token-unified"),
            File(homeDir, ".gemini/antigravity-cli/antigravity-oauth-token"),
            File(homeDir, ".gemini/antigravity-cli/oauth_creds.json"),
            File(homeDir, ".gemini/oauth_creds.json"),
            File(homeDir, ".config/antigravity/antigravity-oauth-token-unified"),
            File(homeDir, ".config/antigravity/oauth_creds.json"),
            File(homeDir, ".config/antigravity/antigravity-oauth-token"),
        )
        return candidates.any { file -> file.isFile && file.length() >= 16L }
    }

    /**
     * Interprets the exit code and combined output of `agy login --status` (adapted from DSH Go):
     * - `0` => confirmed logged in (`true`)
     * - `1` (without CLI usage/unknown-command errors) => confirmed logged out / expired (`false`)
     * - anything else (unsupported older binary, timeout, spawn failure) => `null` (caller falls back to disk check)
     */
    fun parseLoginStatusProbe(exitCode: Int, output: String): Boolean? {
        if (exitCode == 0) return true
        val lower = output.lowercase()
        val unsupported = lower.contains("unknown command") ||
            lower.contains("unrecognized") ||
            lower.contains("unknown flag") ||
            lower.contains("flag provided but not defined") ||
            lower.contains("not a valid subcommand") ||
            lower.contains("usage:")
        if (unsupported) return null
        if (exitCode == 1) return false
        return null
    }

    /**
     * Detects genuine OAuth token-expiry errors while ignoring benign `agy acp`
     * startup background-cache noise (`cache.go`, `errorreport.go`, `rpcs_plugin_auth.go`).
     */
    fun isAuthExpiredLogLine(line: String): Boolean {
        val lower = line.lowercase()
        if (lower.contains("cache.go:") ||
            lower.contains("errorreport.go:") ||
            lower.contains("rpcs_plugin_auth.go:")
        ) {
            return false
        }
        return lower.contains("oauth2: token expired") ||
            lower.contains("invalid_grant")
    }

    /** Redacts API keys or bearer tokens before logging to UI / storage. */
    fun redactLine(line: String, apiKey: String): String {
        var out = line
        val trimmedKey = apiKey.trim()
        if (trimmedKey.length >= 8) {
            out = out.replace(trimmedKey, "[REDACTED_API_KEY]")
        }
        return out
            .replace(GEMINI_KEY_REGEX, "[REDACTED_GEMINI_KEY]")
            .replace(OAUTH_TOKEN_REGEX, "[REDACTED_OAUTH_TOKEN]")
            .replace(OAUTH_REFRESH_REGEX, "[REDACTED_REFRESH_TOKEN]")
            .replace(BEARER_TOKEN_REGEX, "Bearer [REDACTED_TOKEN]")
            .replace(AUTH_CODE_QUERY_REGEX, "$1[REDACTED_CODE]")
    }
}
