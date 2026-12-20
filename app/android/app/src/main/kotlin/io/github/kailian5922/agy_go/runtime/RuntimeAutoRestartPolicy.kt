package io.github.kailian5922.agy_go.runtime

/**
 * Backoff policy for automatically recovering the on-device `agy acp` runtime
 * after unexpected external termination (Android LMK, PhantomProcessKiller, or
 * container wrapper exiting with code 0 after the guest was reaped).
 *
 * Adapted from DSH Go's `SafePolicy.autoRestartDelay` (AGPL-3.0).
 */
object RuntimeAutoRestartPolicy {
    /** Minimum healthy uptime before an unexpected exit qualifies for auto-recovery. */
    const val MIN_HEALTHY_UPTIME_MS: Long = 60_000L

    /** Sliding window over which auto-restart attempts are counted. */
    const val WINDOW_MS: Long = 600_000L

    /** Backoff sequence (5s -> 15s -> 45s); a 4th crash inside [WINDOW_MS] stops auto-restarting. */
    val BACKOFF_DELAYS_MS: List<Long> = listOf(5_000L, 15_000L, 45_000L)

    /**
     * Returns the delay in milliseconds before scheduling an automatic restart,
     * or `null` if the runtime should stay stopped/errored.
     *
     * Intentional stops ([expected] == true) NEVER restart. Unexpected external
     * kills DO restart even when [exitCode] == 0 (for example when an Appine or
     * PRoot wrapper returns 0 after Android reaps the guest `agy` process), as
     * long as the runtime was healthy for more than [MIN_HEALTHY_UPTIME_MS] and
     * fewer than `BACKOFF_DELAYS_MS.size` restarts occurred within [WINDOW_MS].
     */
    @Suppress("UNUSED_PARAMETER")
    fun autoRestartDelay(
        exitCode: Int,
        uptimeMs: Long?,
        recentRestarts: List<Long>,
        nowMs: Long,
        expected: Boolean = false,
        maintenanceMode: Boolean = false,
    ): Long? {
        if (expected || maintenanceMode) return null
        if (uptimeMs == null || uptimeMs <= MIN_HEALTHY_UPTIME_MS) return null
        val recentCount = recentRestarts.count { nowMs - it < WINDOW_MS }
        return BACKOFF_DELAYS_MS.getOrNull(recentCount)
    }

    /** Drops timestamps outside [WINDOW_MS] before recording a new restart attempt. */
    fun pruneWindow(recentRestarts: MutableList<Long>, nowMs: Long) {
        recentRestarts.removeAll { nowMs - it >= WINDOW_MS }
    }
}
