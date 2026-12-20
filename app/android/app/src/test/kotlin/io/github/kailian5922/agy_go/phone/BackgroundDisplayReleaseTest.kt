package io.github.kailian5922.agy_go.phone

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundDisplayReleaseTest {

    @Test
    fun taskIdsForDisplayIgnoresMainDisplayAndOrdersChildrenBeforeRoot() {
        val rows = listOf(
            BackgroundDisplayRelease.RootTask(
                displayId = 0,
                taskId = 1,
                childTaskIds = intArrayOf(2, 3),
            ),
            BackgroundDisplayRelease.RootTask(
                displayId = 7,
                taskId = 100,
                childTaskIds = intArrayOf(101, 102),
            ),
            BackgroundDisplayRelease.RootTask(
                displayId = 7,
                taskId = 103,
                childTaskIds = intArrayOf(102, -1),
            ),
            BackgroundDisplayRelease.RootTask(
                displayId = 9,
                taskId = 200,
            ),
        )

        assertTrue(BackgroundDisplayRelease.taskIdsForDisplay(0, rows).isEmpty())
        assertTrue(BackgroundDisplayRelease.taskIdsForDisplay(-1, rows).isEmpty())
        assertEquals(listOf(101, 102, 100, 103), BackgroundDisplayRelease.taskIdsForDisplay(7, rows))
        assertEquals(listOf(200), BackgroundDisplayRelease.taskIdsForDisplay(9, rows))
    }

    @Test
    fun parseRootTasksFromAmStackListExtractsSecondaryDisplayStacksOnly() {
        val sample = """
            RootTask id=1 bounds=[0,0][1080,2400] displayId=0 userId=0
              taskId=10: com.android.launcher3/.Launcher
            RootTask id=42 bounds=[0,0][720,1600] displayId=5 userId=0
              taskId=43: com.example.app/.MainActivity
              taskId=44: com.example.app/.SubActivity
            Stack id=55 bounds=[0,0][720,1600] displayId=6 userId=0
              taskId=55: com.example.other/.Entry
        """.trimIndent()

        val parsed = BackgroundDisplayRelease.parseRootTasksFromAmStackList(sample)
        assertEquals(2, parsed.size)
        assertEquals(listOf(43, 44, 42), BackgroundDisplayRelease.taskIdsForDisplay(5, parsed))
        assertEquals(listOf(55), BackgroundDisplayRelease.taskIdsForDisplay(6, parsed))
        assertTrue(BackgroundDisplayRelease.taskIdsForDisplay(0, parsed).isEmpty())
    }

    @Test
    fun drainDisplayTasksRemovesAllAndBoundsStubbornOemStubsWithoutThrowing() {
        val removedOrder = mutableListOf<Int>()
        var remaining = mutableListOf(
            BackgroundDisplayRelease.RootTask(displayId = 4, taskId = 20, childTaskIds = intArrayOf(21)),
        )
        var now = 0L

        val count = BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 4,
            readTasks = { remaining.toList() },
            removeTask = { id ->
                removedOrder.add(id)
                if (id == 20) remaining.clear()
                true
            },
            nowMs = { now },
            sleepMs = { dt -> now += dt },
        )

        assertEquals(2, count)
        assertEquals(listOf(21, 20), removedOrder)

        // Stubborn OEM stub that refuses to disappear must exit cleanly at timeoutMs.
        now = 0L
        var stubCalls = 0
        val stubCount = BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 4,
            readTasks = {
                listOf(BackgroundDisplayRelease.RootTask(displayId = 4, taskId = 99))
            },
            removeTask = {
                stubCalls++
                false
            },
            timeoutMs = 200L,
            pollMs = 50L,
            nowMs = { now },
            sleepMs = { dt -> now += dt },
        )
        assertEquals(1, stubCount)
        assertEquals(1, stubCalls)
        assertTrue("Expected bounded timeout sleep", now >= 200L)

        // Unreadable ATMS query must never throw.
        assertEquals(
            0,
            BackgroundDisplayRelease.drainDisplayTasks(
                displayId = 4,
                readTasks = { throw SecurityException("hidden API blocked") },
                removeTask = { true },
            ),
        )
    }
}
