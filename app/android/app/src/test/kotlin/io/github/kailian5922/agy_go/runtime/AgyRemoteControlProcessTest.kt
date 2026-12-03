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
    fun detectRemoteControlWarning_handlesNetlinkPolicyAuthAndIgnoresNonRcCliLines() {
        val netlink = AgyRemoteControlProcess.detectRemoteControlWarning(
            "E1130 00:23:49.475084 897 mesh_routing.go:1414] HandleIncomingHandshake failed: route ip+net: netlinkrib: permission denied",
        )
        assertNotNull(netlink)
        assertFalse(netlink!!.debounceOnStartup)
        assertTrue(netlink.message.contains("v1.5.21"))

        val notSignedIn = AgyRemoteControlProcess.detectRemoteControlWarning(
            "not signed in: run `agy`, sign in, then run `agy remote-control start`",
        )
        assertNotNull(notSignedIn)
        assertFalse(notSignedIn!!.debounceOnStartup)

        val policyOff = AgyRemoteControlProcess.detectRemoteControlWarning(
            "[RemoteControl] Staying disconnected: remote-control-setting-enabled Mendel flag is off",
        )
        assertNotNull(policyOff)
        assertTrue(policyOff!!.debounceOnStartup)
        assertTrue(policyOff.message.contains("Remote Control"))

        // Lines emitted by co-running non-RC `agy` / `agy acp` sessions MUST be ignored.
        assertNull(
            AgyRemoteControlProcess.detectRemoteControlWarning(
                "[RemoteControl] Session toggle is off, staying disconnected",
            ),
        )
        assertNull(
            AgyRemoteControlProcess.detectRemoteControlWarning(
                "[RemoteControl] CLI launched without --remote-control, staying disconnected",
            ),
        )
        assertNull(
            AgyRemoteControlProcess.detectRemoteControlWarning(
                "Headless auth: authenticated as user@example.com",
            ),
        )
    }

    @Test
    fun detectRemoteControlReady_recognizesWebRtcAndSignalingAndIgnoresDisconnected() {
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlReady(
                "[RemoteControl] RemoteControlEnabled value: true",
            ),
        )
        assertTrue(
            AgyRemoteControlProcess.detectRemoteControlReady(
                "TransportMultiplexer upgraded to authenticated WebRTC DataChannel",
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
