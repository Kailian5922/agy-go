package io.github.kailian5922.agy_go.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AgyRemoteControlProcessTest {

    @Test
    fun extractRemoteControlUrl_prefersDirectHandoffAndStripsAnsiAndPunctuation() {
        val line = "\u001B[32mOpen https://antigravity.google.com/r/inst-123?p=c%2Fconv-9.\u001B[0m"
        assertEquals(
            "https://antigravity.google.com/r/inst-123?p=c%2Fconv-9",
            AgyRemoteControlProcess.extractRemoteControlUrl(line),
        )
        assertTrue(
            AgyRemoteControlProcess.isDirectSessionUrl(
                "https://antigravity.google.com/r/inst-123",
            ),
        )
        assertEquals(
            "https://antigravity.google.com",
            AgyRemoteControlProcess.extractRemoteControlUrl(
                "Visit https://antigravity.google.com).",
            ),
        )
        assertNull(
            AgyRemoteControlProcess.extractRemoteControlUrl("https://example.com/foo"),
        )
    }

    @Test
    fun detectRemoteControlError_mapsAuthPolicyApiKeyAndUnsupportedCli() {
        assertNotNull(
            AgyRemoteControlProcess.detectRemoteControlError(
                "not signed in: run `agy`, sign in, then run `agy remote-control start`",
            ),
        )
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlError(
                "[RemoteControl] Staying disconnected: remote-control-setting-enabled Mendel flag is off",
            )!!.contains("Remote Control"),
        )
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlError(
                "Remote control is not supported with GEMINI_API_KEY",
            )!!.contains("API Key"),
        )
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlError(
                "Error: unknown command \"remote-control\" for \"agy\"",
            )!!.contains("更新"),
        )
        assertNull(
            AgyRemoteControlProcess.detectRemoteControlError(
                "Headless auth: authenticated as user@example.com",
            ),
        )
    }

    @Test
    fun detectRemoteControlReady_ignoresDisconnectedAndRecognizesConnected() {
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlReady(
                "[RemoteControl] RemoteControlEnabled value: true",
            ),
        )
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlReady(
                "[RemoteControl] Signaling stream connected",
            ),
        )
        assertFalse(
            AgyRemoteControlProcess.detectRemoteControlReady(
                "[RemoteControl] Staying disconnected: flag is off",
            ),
        )
        assertFalse(
            AgyRemoteControlProcess.detectRemoteControlReady(
                "[RemoteControl] RemoteControlEnabled value: false",
            ),
        )
    }
}
