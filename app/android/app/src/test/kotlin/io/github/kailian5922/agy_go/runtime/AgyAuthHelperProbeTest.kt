package io.github.kailian5922.agy_go.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class AgyAuthHelperProbeTest {

    @Test
    fun parseLoginStatusProbeHandlesLoggedInLoggedOutAndUnsupportedCli() {
        assertEquals(true, AgyAuthHelper.parseLoginStatusProbe(0, "Logged in as alice@gmail.com"))
        assertEquals(false, AgyAuthHelper.parseLoginStatusProbe(1, "Not logged in."))
        assertEquals(false, AgyAuthHelper.parseLoginStatusProbe(1, ""))
        assertNull(
            "Older agy binary without login subcommand must fall back to disk check",
            AgyAuthHelper.parseLoginStatusProbe(1, "Error: unknown command \"login\" for \"agy\""),
        )
        assertNull(
            "Unknown flag must fall back to disk check",
            AgyAuthHelper.parseLoginStatusProbe(2, "flag provided but not defined: -status\nUsage: agy"),
        )
        assertNull(AgyAuthHelper.parseLoginStatusProbe(127, "command not found"))
    }

    @Test
    fun switchingBackToOAuthCleansApiKeyResidueAndModelProvider() {
        val home = Files.createTempDirectory("agy-auth-residue-test").toFile()
        try {
            val cliDir = File(home, ".gemini/antigravity-cli").apply { mkdirs() }
            val cfgDir = File(home, ".config/antigravity").apply { mkdirs() }
            val residue1 = File(cliDir, "agy-auth.json").apply { writeText("""{"apiKey":"AIzaFakeKey1234567890123456"}""") }
            val residue2 = File(cfgDir, "agy-auth.json").apply { writeText("""{"mode":"api_key"}""") }

            AgyAuthHelper.applySettings(
                home,
                AgyAuthHelper.AuthConfig(mode = AgyAuthHelper.MODE_GEMINI_API_KEY, apiKey = "AIzaTestKey12345678901234567890"),
            )
            assertTrue(AgyAuthHelper.settingsFile(home).readText().contains("modelProvider"))
            assertTrue(residue1.isFile)
            assertTrue(residue2.isFile)

            // Switching back to OAuth removes modelProvider AND cleans agy-auth.json residue.
            AgyAuthHelper.applySettings(
                home,
                AgyAuthHelper.AuthConfig(mode = AgyAuthHelper.MODE_OAUTH),
            )
            assertFalse(AgyAuthHelper.settingsFile(home).readText().contains("modelProvider"))
            assertFalse(residue1.exists())
            assertFalse(residue2.exists())
        } finally {
            home.deleteRecursively()
        }
    }

    @Test
    fun detectsLiveAuthExpiredLogLinesAndIgnoresBenignStartupNoise() {
        assertFalse(
            "Benign startup errorreport.go noise must NOT trigger false-positive logout",
            AgyAuthHelper.isAuthExpiredLogLine(
                "E1220 05:02:34 errorreport.go:271] error getting token source: You are not logged into Antigravity.",
            ),
        )
        assertFalse(
            AgyAuthHelper.isAuthExpiredLogLine(
                "W1220 05:02:33 cache.go:303] Cache(userInfo): Singleflight refresh failed: error getting token source: You are not logged into Antigravity.",
            ),
        )
        assertFalse(
            AgyAuthHelper.isAuthExpiredLogLine(
                "W1220 05:02:34 rpcs_plugin_auth.go:133] Not reloading plugin MCP servers: cannot get the signed-in user: error getting token source: You are not logged into Antigravity.",
            ),
        )
        assertTrue(AgyAuthHelper.isAuthExpiredLogLine("oauth2: token expired (invalid_grant)"))
        assertFalse(AgyAuthHelper.isAuthExpiredLogLine("Antigravity server is running."))
    }

    @Test
    fun hasOAuthCredentialsRecognizesUnifiedAndLegacyTokenFiles() {
        val home = Files.createTempDirectory("agy-unified-token-test").toFile()
        try {
            assertFalse(AgyAuthHelper.hasOAuthCredentials(home))
            val cliDir = File(home, ".gemini/antigravity-cli").apply { mkdirs() }
            val unified = File(cliDir, "antigravity-oauth-token-unified")
            unified.writeText("""{"access_token":"ya29.unified-token-payload"}""")
            assertTrue(
                "Unified OAuth token written under AGY_CLI_FORCE_FILE_TOKEN_STORAGE must be detected",
                AgyAuthHelper.hasOAuthCredentials(home),
            )
        } finally {
            home.deleteRecursively()
        }
    }
}
