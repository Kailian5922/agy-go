package io.github.kailian5922.agy_go.runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RuntimeAutoRestartPolicyTest {

    @Test
    fun unexpectedExitCodeZeroAfterHealthyUptimeFollowsBackoffAndCapsAtThree() {
        val restarts = mutableListOf<Long>()
        var now = 1_000_000L

        // 1st unexpected kill (wrapper exited 0 after Android LMK reaped guest): 5s
        assertEquals(
            5_000L,
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 0,
                uptimeMs = 120_000L,
                recentRestarts = restarts,
                nowMs = now,
                expected = false,
            ),
        )
        restarts.add(now)

        // 2nd unexpected kill inside 10-min window: 15s
        now += 90_000L
        assertEquals(
            15_000L,
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 137,
                uptimeMs = 80_000L,
                recentRestarts = restarts,
                nowMs = now,
                expected = false,
            ),
        )
        restarts.add(now)

        // 3rd unexpected kill inside 10-min window: 45s
        now += 90_000L
        assertEquals(
            45_000L,
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 0,
                uptimeMs = 75_000L,
                recentRestarts = restarts,
                nowMs = now,
                expected = false,
            ),
        )
        restarts.add(now)

        // 4th unexpected kill inside 10-min window: gives up (null)
        now += 90_000L
        assertNull(
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 0,
                uptimeMs = 75_000L,
                recentRestarts = restarts,
                nowMs = now,
                expected = false,
            ),
        )

        // Once the sliding 10-min window expires, restarts resume at 5s.
        now += RuntimeAutoRestartPolicy.WINDOW_MS + 1L
        RuntimeAutoRestartPolicy.pruneWindow(restarts, now)
        assertEquals(0, restarts.size)
        assertEquals(
            5_000L,
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 0,
                uptimeMs = 90_000L,
                recentRestarts = restarts,
                nowMs = now,
                expected = false,
            ),
        )
    }

    @Test
    fun expectedStopMaintenanceModeAndShortLivedCrashNeverRestart() {
        val now = 500_000L

        assertNull(
            "Expected stop must never auto-restart",
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 0,
                uptimeMs = 300_000L,
                recentRestarts = emptyList(),
                nowMs = now,
                expected = true,
            ),
        )

        assertNull(
            "Maintenance mode must never auto-restart",
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 137,
                uptimeMs = 300_000L,
                recentRestarts = emptyList(),
                nowMs = now,
                expected = false,
                maintenanceMode = true,
            ),
        )

        assertNull(
            "Null uptime (never became ready) must never auto-restart",
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 1,
                uptimeMs = null,
                recentRestarts = emptyList(),
                nowMs = now,
                expected = false,
            ),
        )

        assertNull(
            "Crash at or below 60s threshold must not auto-restart",
            RuntimeAutoRestartPolicy.autoRestartDelay(
                exitCode = 1,
                uptimeMs = RuntimeAutoRestartPolicy.MIN_HEALTHY_UPTIME_MS,
                recentRestarts = emptyList(),
                nowMs = now,
                expected = false,
            ),
        )
    }
}
