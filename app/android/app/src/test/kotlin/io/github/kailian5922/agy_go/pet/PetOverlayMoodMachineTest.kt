package io.github.kailian5922.agy_go.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer

class PetOverlayMoodMachineTest {

    @Test
    fun defaultsToNormalFormAndStandardSize() {
        val machine = PetOverlayMoodMachine(clockMs = { 0L })
        assertFalse("Prism mode must default to OFF", machine.isPrism)
        assertEquals(54, machine.sizeDp)
        assertEquals(OverlayMood.IDLE, machine.effectiveMood())
    }

    @Test
    fun allTwelveMoodsHaveUniqueAtlasRowsAndValidSequences() {
        assertEquals(12, OverlayMood.entries.size)
        val rows = OverlayMood.entries.map { it.atlasRow }.toSet()
        assertEquals((0..11).toSet(), rows)
        for (mood in OverlayMood.entries) {
            assertTrue(mood.frameSequence.isNotEmpty())
            assertTrue(mood.frameMs >= 100L)
            for (col in mood.frameSequence) {
                assertTrue("col $col out of 0..6 for $mood", col in 0..6)
            }
        }
        // Working track must contain all 7 expressive frames (focus, blink, ponder, micro-smile).
        assertEquals((0..6).toSet(), OverlayMood.WORKING.frameSequence.toSet())
        assertEquals(OverlayMood.WORKING, OverlayMood.fromWire("typing"))
        assertEquals(OverlayMood.WAITING_APPROVAL, OverlayMood.fromWire("notification"))
        assertEquals(OverlayMood.IDLE, OverlayMood.fromWire("unknown_mood"))
    }

    @Test
    fun draggingDuringWorkingResumesWorkingAfterGlideCompletes() {
        var now = 1_000L
        val machine = PetOverlayMoodMachine(clockMs = { now })
        machine.updateBaseMood("working")
        assertEquals(OverlayMood.WORKING, machine.effectiveMood())

        assertEquals(OverlayMood.DRAG, machine.beginDrag())
        assertEquals(OverlayMood.DRAG, machine.endDrag(glidingToEdge = true))
        assertTrue(machine.isGlidingToEdge)

        now += 360L
        assertEquals(OverlayMood.WORKING, machine.finishGlide())
        assertFalse(machine.isDragging)
        assertFalse(machine.isGlidingToEdge)
    }

    @Test
    fun midDragBaseMoodChangeResumesLatestLiveMoodInsteadOfStalePreDragMood() {
        var now = 1_000L
        val machine = PetOverlayMoodMachine(clockMs = { now })
        machine.updateBaseMood("working")
        machine.beginDrag()
        assertEquals(OverlayMood.DRAG, machine.effectiveMood())

        // While user is dragging the floating pet, Flutter pushes waitingApproval.
        now += 250L
        assertEquals(OverlayMood.DRAG, machine.updateBaseMood("waitingApproval"))
        assertEquals(OverlayMood.WAITING_APPROVAL, machine.baseMood)

        // Release and finish edge glide -> MUST immediately display waitingApproval!
        assertEquals(OverlayMood.DRAG, machine.endDrag(glidingToEdge = true))
        now += 360L
        assertEquals(OverlayMood.WAITING_APPROVAL, machine.finishGlide())
    }

    @Test
    fun poutExpiresCleanlyAndYieldsImmediatelyToUrgentAgentMood() {
        var now = 5_000L
        val machine = PetOverlayMoodMachine(clockMs = { now })
        assertEquals(OverlayMood.POUT, machine.triggerPout(durationMs = 3_800L))

        // Mid-pout urgent mood immediately preempts pout.
        now += 600L
        assertEquals(OverlayMood.COMPACTING, machine.updateBaseMood("compacting"))
        assertEquals(null, machine.remainingPoutMs())

        // Back to idle -> trigger pout and verify clean expiry.
        machine.updateBaseMood("idle")
        assertEquals(OverlayMood.POUT, machine.triggerPout(durationMs = 3_800L))
        now += 3_800L
        assertEquals(OverlayMood.IDLE, machine.effectiveMood())
    }

    @Test
    fun cancelTransientRestoresCurrentLiveMoodAndClampsSizeDp() {
        val machine = PetOverlayMoodMachine(clockMs = { 0L })
        machine.updateBaseMood("conducting")
        machine.beginDrag()
        assertEquals(OverlayMood.DRAG, machine.effectiveMood())
        assertEquals(OverlayMood.CONDUCTING, machine.cancelTransient())

        machine.updateAppearance(isPrism = true, sizeDp = 999)
        assertTrue(machine.isPrism)
        assertEquals(PetOverlayMoodMachine.MAX_SIZE_DP, machine.sizeDp)

        machine.updateAppearance(isPrism = false, sizeDp = 12)
        assertFalse(machine.isPrism)
        assertEquals(PetOverlayMoodMachine.MIN_SIZE_DP, machine.sizeDp)
    }

    @Test
    fun edgeGlideInterpolationStartsAndEndsExactlyAtBounds() {
        assertEquals(120, PetOverlayMoodMachine.interpolateCoord(120, 960, 0f))
        assertEquals(960, PetOverlayMoodMachine.interpolateCoord(120, 960, 1f))
        val mid = PetOverlayMoodMachine.interpolateCoord(120, 960, 0.5f)
        // Ease-out cubic at t=0.5 is 0.875, so mid must be well past halfway (540).
        assertTrue("Expected eased midpoint > 700, got $mid", mid > 700)
    }

    @Test
    fun bundledAndroidAtlasesExistWithExactV13Dimensions() {
        val assetDir = sequenceOf(
            File("src/main/assets/pet"),
            File("app/src/main/assets/pet"),
            File("app/android/app/src/main/assets/pet"),
        ).firstOrNull { it.isDirectory }
        assertTrue("Expected Android pet asset directory to exist", assetDir != null)

        for (name in listOf("gemini_normal_atlas.png", "gemini_prism_atlas.png")) {
            val file = File(assetDir!!, name)
            assertTrue("Missing asset ${file.path}", file.isFile)
            val bytes = file.readBytes()
            assertTrue("PNG header too short for $name", bytes.size >= 24)
            // Verify PNG signature + IHDR width (504) x height (864).
            assertEquals(0x89.toByte(), bytes[0])
            assertEquals('P'.code.toByte(), bytes[1])
            assertEquals('N'.code.toByte(), bytes[2])
            assertEquals('G'.code.toByte(), bytes[3])
            val width = ByteBuffer.wrap(bytes, 16, 4).int
            val height = ByteBuffer.wrap(bytes, 20, 4).int
            assertEquals("$name width must be 504 (7 x 72)", 504, width)
            assertEquals("$name height must be 864 (12 x 72)", 864, height)
        }
    }

    @Test
    fun dshGoDefaultDockAndFlingEdgeSnapMatchSpec() {
        assertTrue(PetOverlayMoodMachine.DEFAULT_DOCK_RIGHT)
        assertEquals(0.62f, PetOverlayMoodMachine.DEFAULT_DOCK_Y_FRACTION, 0.001f)

        // Slow release snaps to nearer edge.
        assertFalse(PetOverlayMoodMachine.resolveDockSide(x = 120, width = 140, screenWidth = 1080, velocityX = 0f))
        assertTrue(PetOverlayMoodMachine.resolveDockSide(x = 680, width = 140, screenWidth = 1080, velocityX = 0f))

        // Fast horizontal flick overrides current half and throws to flicked edge.
        assertTrue(PetOverlayMoodMachine.resolveDockSide(x = 120, width = 140, screenWidth = 1080, velocityX = 1600f))
        assertFalse(PetOverlayMoodMachine.resolveDockSide(x = 800, width = 140, screenWidth = 1080, velocityX = -1500f))
    }

    @Test
    fun dismissTargetHitDetectionAndTenSecondIdleDimming() {
        val (cx, cy) = PetOverlayMoodMachine.dismissTargetCenter(
            screenWidth = 1080,
            screenHeight = 2400,
            targetSizePx = 140,
            bottomGapPx = 120,
        )
        assertEquals(540, cx)
        assertEquals(2210, cy)
        assertTrue(
            PetOverlayMoodMachine.isOverDismissTarget(
                petX = cx - 70,
                petY = cy - 70,
                petW = 140,
                petH = 140,
                targetCenterX = cx,
                targetCenterY = cy,
                hitRadiusPx = 120,
            ),
        )
        assertFalse(
            PetOverlayMoodMachine.isOverDismissTarget(
                petX = 0,
                petY = 500,
                petW = 140,
                petH = 140,
                targetCenterX = cx,
                targetCenterY = cy,
                hitRadiusPx = 120,
            ),
        )

        var now = 1_000L
        val machine = PetOverlayMoodMachine(clockMs = { now })
        assertFalse(machine.shouldDimIdle())

        // Repeated identical idle pushes must NOT extend the 10s dim timer.
        now += 6_000L
        machine.updateBaseMood("idle")
        assertFalse(machine.shouldDimIdle())
        now += 4_000L
        assertTrue(machine.shouldDimIdle())

        // Active notice or user interaction immediately wakes from dimming.
        assertFalse(machine.shouldDimIdle(hasActiveNotice = true))
        machine.recordUserInteraction()
        assertFalse(machine.shouldDimIdle())

        // Active agent mood never dims even after 30s.
        machine.updateBaseMood("working")
        now += 30_000L
        assertFalse(machine.shouldDimIdle())
    }

    @Test
    fun edgePeekAndIdleDimPreferenceAndResultBubbleDwell() {
        var now = 2_000L
        val machine = PetOverlayMoodMachine(clockMs = { now })

        // At 10s: dimmed, not yet peeking.
        now += PetOverlayMoodMachine.IDLE_DIM_DELAY_MS
        assertTrue(machine.shouldDimIdle())
        assertFalse(machine.shouldPeekEdge())

        // At 30s: tucks halfway into the docked edge to peek out.
        now += (PetOverlayMoodMachine.IDLE_PEEK_DELAY_MS - PetOverlayMoodMachine.IDLE_DIM_DELAY_MS)
        assertTrue(machine.shouldPeekEdge())
        assertFalse(machine.shouldPeekEdge(hasActiveNotice = true))

        // Verify normal vs peeking docked X coordinates for right & left edges.
        assertEquals(
            1080 - 140 - 16,
            PetOverlayMoodMachine.dockedX(1080, 140, 16, dockedRight = true, peeking = false),
        )
        assertEquals(
            1080 - 70,
            PetOverlayMoodMachine.dockedX(1080, 140, 16, dockedRight = true, peeking = true),
        )
        assertEquals(
            16,
            PetOverlayMoodMachine.dockedX(1080, 140, 16, dockedRight = false, peeking = false),
        )
        assertEquals(
            -70,
            PetOverlayMoodMachine.dockedX(1080, 140, 16, dockedRight = false, peeking = true),
        )

        // Disabling idle dimming disables both dimming and edge peeking.
        machine.updateAppearance(idleDimEnabled = false)
        now += 60_000L
        assertFalse(machine.shouldDimIdle())
        assertFalse(machine.shouldPeekEdge())

        // Verify dimmed low-power animation cadence and 15s result bubble dwell constants.
        assertEquals(360L, PetOverlayMoodMachine.DIMMED_IDLE_FRAME_MS)
        assertEquals(15_000L, PetOverlayMoodMachine.RESULT_BUBBLE_DISMISS_MS)
    }
}
