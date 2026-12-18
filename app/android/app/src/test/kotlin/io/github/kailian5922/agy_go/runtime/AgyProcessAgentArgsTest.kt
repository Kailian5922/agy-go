package io.github.kailian5922.agy_go.runtime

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
}
