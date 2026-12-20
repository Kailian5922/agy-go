package io.github.kailian5922.agy_go.phone

/**
 * Empties a secondary Shizuku virtual display before calling `VirtualDisplay.release()`
 * so removing a virtual screen on OEM Android ROMs that ignore
 * `VIRTUAL_DISPLAY_FLAG_DESTROY_CONTENT_ON_REMOVAL` does not reparent background apps
 * onto the user's main screen (display 0) or stall teardown on launcher stubs.
 *
 * Adapted from DSH Go's `BackgroundDisplayRelease` (AGPL-3.0).
 */
internal object BackgroundDisplayRelease {
    const val DEFAULT_DISPLAY_ID = 0
    const val DRAIN_TIMEOUT_MS = 1_000L
    const val POLL_MS = 50L

    data class RootTask(
        val displayId: Int,
        val taskId: Int,
        val childTaskIds: IntArray = IntArray(0),
    )

    /**
     * Collects task IDs strictly scoped to [displayId] (> [DEFAULT_DISPLAY_ID]),
     * ordering leaf child tasks first and root tasks last so nested multi-window
     * or split stacks tear down cleanly.
     */
    fun taskIdsForDisplay(displayId: Int, rows: List<RootTask>): List<Int> {
        if (displayId <= DEFAULT_DISPLAY_ID) return emptyList()
        val ids = LinkedHashSet<Int>()
        for (row in rows) {
            if (row.displayId != displayId) continue
            for (childId in row.childTaskIds) {
                if (childId >= 0) ids.add(childId)
            }
            if (row.taskId >= 0) ids.add(row.taskId)
        }
        return ids.toList()
    }

    /**
     * Parses fallback `am stack list` / `dumpsys activity containers` output for tasks
     * currently hosted on [displayId] when hidden ATMS binder reflection is unavailable.
     */
    fun parseRootTasksFromAmStackList(output: String): List<RootTask> {
        if (output.isBlank()) return emptyList()
        val rows = ArrayList<RootTask>()
        var currentDisplayId = -1
        var currentRootId = -1
        val children = ArrayList<Int>()

        fun flush() {
            if (currentDisplayId > DEFAULT_DISPLAY_ID && (currentRootId >= 0 || children.isNotEmpty())) {
                rows.add(
                    RootTask(
                        displayId = currentDisplayId,
                        taskId = currentRootId,
                        childTaskIds = children.toIntArray(),
                    ),
                )
            }
            currentDisplayId = -1
            currentRootId = -1
            children.clear()
        }

        val rootRe = Regex("""(?:RootTask|Stack)\s+id=(\d+).*?\bdisplayId=(\d+)""")
        val childTaskRe = Regex("""\btaskId=(\d+):""")
        for (rawLine in output.lineSequence()) {
            val line = rawLine.trim()
            val rootMatch = rootRe.find(line)
            if (rootMatch != null) {
                flush()
                currentRootId = rootMatch.groupValues[1].toIntOrNull() ?: -1
                currentDisplayId = rootMatch.groupValues[2].toIntOrNull() ?: -1
                continue
            }
            if (currentDisplayId > DEFAULT_DISPLAY_ID) {
                val childMatch = childTaskRe.find(line)
                if (childMatch != null) {
                    val tid = childMatch.groupValues[1].toIntOrNull()
                    if (tid != null && tid >= 0 && tid != currentRootId) {
                        children.add(tid)
                    }
                }
            }
        }
        flush()
        return rows
    }

    /**
     * Removes tasks on [displayId] and waits boundedly (up to [timeoutMs]) for ATMS to
     * report the display empty. Never throws: an unreadable query or an unremovable OEM
     * stub must never strand `VirtualDisplay.release()`.
     */
    fun drainDisplayTasks(
        displayId: Int,
        readTasks: () -> List<RootTask>,
        removeTask: (Int) -> Boolean,
        timeoutMs: Long = DRAIN_TIMEOUT_MS,
        pollMs: Long = POLL_MS,
        nowMs: () -> Long = { System.currentTimeMillis() },
        sleepMs: (Long) -> Unit = { Thread.sleep(it) },
    ): Int {
        if (displayId <= DEFAULT_DISPLAY_ID) return 0
        val removed = LinkedHashSet<Int>()
        val deadline = nowMs() + timeoutMs.coerceAtLeast(0L)
        while (true) {
            val pending = runCatching { taskIdsForDisplay(displayId, readTasks()) }
                .getOrDefault(emptyList())
            if (pending.isEmpty()) return removed.size
            var attemptedNew = false
            for (taskId in pending) {
                if (removed.add(taskId)) {
                    attemptedNew = true
                    runCatching { removeTask(taskId) }
                }
            }
            val remaining = deadline - nowMs()
            if (remaining <= 0L) return removed.size
            // Re-check once after removal; if nothing new was discovered and timeout hasn't
            // elapsed, wait a short poll slice for ATMS teardown to settle.
            val waitSlice = minOf(remaining, pollMs.coerceAtLeast(1L))
            if (!attemptedNew && pending.all { it in removed }) {
                runCatching { sleepMs(waitSlice) }
            } else {
                runCatching { sleepMs(waitSlice) }
            }
        }
    }
}
