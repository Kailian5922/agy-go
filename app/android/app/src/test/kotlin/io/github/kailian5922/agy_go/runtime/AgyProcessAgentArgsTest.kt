package io.github.kailian5922.agy_go.runtime

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AgyProcessAgentArgsTest {

    @Test
    fun sanitizeMainAgentName_allowsSafeIdsAndRejectsDefaultOrUnsafeInput() {
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName(null))
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName(""))
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName("  default  "))
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName("DEFAULT"))
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName("--dangerously-skip"))
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName("bad;rm -rf /"))
        assertEquals("", AgyAuthHelper.sanitizeMainAgentName("agent with spaces"))

        assertEquals("architect", AgyAuthHelper.sanitizeMainAgentName("  architect  "))
        assertEquals("code-reviewer", AgyAuthHelper.sanitizeMainAgentName("code-reviewer"))
        assertEquals("my-plugin:helper_1", AgyAuthHelper.sanitizeMainAgentName("my-plugin:helper_1"))
    }

    @Test
    fun buildAcpArgs_appendsAgentFlagOnlyWhenNonDefaultAndPreservesSkipPermissions() {
        val defaultArgs = AgyProcess.buildAcpArgs(
            logFilePath = "/root/.agy-acp.log",
            executionPolicy = AgyAuthHelper.ExecutionPolicy(),
        )
        assertEquals(listOf("acp", "--log-file", "/root/.agy-acp.log"), defaultArgs)
        assertFalse(defaultArgs.contains("--agent"))

        val customAgentArgs = AgyProcess.buildAcpArgs(
            logFilePath = "/root/.agy-acp.log",
            executionPolicy = AgyAuthHelper.ExecutionPolicy(
                activeMainAgent = "architect",
                toolPermission = "always-proceed",
            ),
        )
        assertEquals(
            listOf(
                "acp",
                "--log-file",
                "/root/.agy-acp.log",
                "--agent",
                "architect",
                "--dangerously-skip-permissions",
            ),
            customAgentArgs,
        )

        val rejectedArgs = AgyProcess.buildAcpArgs(
            logFilePath = "/root/.agy-acp.log",
            executionPolicy = AgyAuthHelper.ExecutionPolicy(
                activeMainAgent = "bad;whoami",
            ),
        )
        assertTrue(rejectedArgs.none { it == "--agent" })
    }

    @Test
    fun syncCliPluginBinaries_mirrorsPluginTokenJsonBothWaysAndPrefersNewer() {
        val tempHome = Files.createTempDirectory("agy-token-mirror-test").toFile()
        try {
            val cliToken = File(tempHome, ".gemini/antigravity-cli/plugin_data/gmail/token.json")
            val legacyToken = File(tempHome, ".gemini/antigravity/plugin_data/gmail/token.json")
            cliToken.parentFile.mkdirs()
            cliToken.writeText("""{"access_token":"tok-v1","refresh_token":"ref-v1"}""")
            cliToken.setLastModified(1_700_000_000_000L)

            GuestWorkspaceSetup.syncCliPluginBinaries(tempHome)
            assertTrue(legacyToken.isFile)
            assertEquals(cliToken.readText(), legacyToken.readText())

            // Newer refresh in legacy root propagates back to cli root.
            legacyToken.writeText("""{"access_token":"tok-v2","refresh_token":"ref-v2"}""")
            legacyToken.setLastModified(1_700_000_060_000L)

            GuestWorkspaceSetup.syncCliPluginBinaries(tempHome)
            assertEquals("""{"access_token":"tok-v2","refresh_token":"ref-v2"}""", cliToken.readText())
        } finally {
            tempHome.deleteRecursively()
        }
    }
}
