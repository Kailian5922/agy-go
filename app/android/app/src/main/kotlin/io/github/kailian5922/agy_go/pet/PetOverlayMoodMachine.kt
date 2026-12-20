package io.github.kailian5922.agy_go.pet

import kotlin.math.pow

/**
 * Pure 12-mood catalog matching the v13 dual-form 极其喵 pixel-art sprite
 * atlases (`504x864`, 7 columns x 12 rows of `72x72` nearest-neighbor frames).
 */
enum class OverlayMood(
    val wire: String,
    val atlasRow: Int,
    val frameMs: Long,
    val frameSequence: IntArray,
) {
    IDLE(
        wire = "idle",
        atlasRow = 0,
        frameMs = 175L,
        frameSequence = intArrayOf(0, 1, 2, 0, 1, 2, 0, 1, 2, 3, 4, 5),
    ),
    WALK(
        wire = "walk",
        atlasRow = 1,
        frameMs = 145L,
        frameSequence = intArrayOf(0, 1, 2, 3),
    ),
    THINKING(
        wire = "thinking",
        atlasRow = 2,
        frameMs = 165L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 5),
    ),
    WORKING(
        wire = "working",
        atlasRow = 3,
        frameMs = 130L,
        frameSequence = intArrayOf(
            0, 1, 0, 1, 0, 1, 2, 0, 1, 0, 1,
            3, 4, 3, 4, 3, 4, 0, 1, 0, 1, 2, 0, 1,
            5, 6, 5, 6, 5, 6, 5, 0, 1,
        ),
    ),
    HAPPY(
        wire = "happy",
        atlasRow = 4,
        frameMs = 115L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    ),
    WAITING_APPROVAL(
        wire = "waitingApproval",
        atlasRow = 5,
        frameMs = 150L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    ),
    CONDUCTING(
        wire = "conducting",
        atlasRow = 6,
        frameMs = 135L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    ),
    COMPACTING(
        wire = "compacting",
        atlasRow = 7,
        frameMs = 135L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    ),
    ERROR(
        wire = "error",
        atlasRow = 8,
        frameMs = 155L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    ),
    SLEEPING(
        wire = "sleeping",
        atlasRow = 9,
        frameMs = 260L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    ),
    DRAG(
        wire = "drag",
        atlasRow = 10,
        frameMs = 145L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 5),
    ),
    POUT(
        wire = "pout",
        atlasRow = 11,
        frameMs = 165L,
        frameSequence = intArrayOf(0, 1, 2, 3, 4, 5),
    );

    val isUrgentAgentMood: Boolean
        get() = this == WAITING_APPROVAL ||
            this == COMPACTING ||
            this == CONDUCTING ||
            this == ERROR ||
            this == WORKING ||
            this == THINKING

    fun columnAt(step: Int): Int {
        val len = frameSequence.size
        if (len == 0) return 0
        val idx = ((step % len) + len) % len
        return frameSequence[idx]
    }

    companion object {
        const val CELL_PX = 72

        fun fromWire(raw: String?): OverlayMood {
            val clean = raw?.trim().orEmpty()
            return when (clean) {
                "typing" -> WORKING
                "notification" -> WAITING_APPROVAL
                else -> entries.firstOrNull { it.wire == clean } ?: IDLE
            }
        }
    }
}

/**
 * Pure, deterministic layered state machine for the Android out-of-app
 * floating pet overlay.
 *
 * Separating live [baseMood] (pushed from Flutter) from physical transient
 * states ([isDragging], [isGlidingToEdge], [poutUntilMs]) guarantees that
 * finishing or cancelling a drag/glide/pout ALWAYS resumes the **current live**
 * underlying agent mood rather than reverting to a stale pre-drag snapshot.
 */
class PetOverlayMoodMachine(
    private val clockMs: () -> Long = { System.currentTimeMillis() },
) {
    var baseMood: OverlayMood = OverlayMood.IDLE
        private set
    var isDragging: Boolean = false
        private set
    var isGlidingToEdge: Boolean = false
        private set
    var isPrism: Boolean = false
        private set
    var sizeDp: Int = DEFAULT_SIZE_DP
        private set
    var idleDimEnabled: Boolean = true
        private set

    private var poutUntilMs: Long? = null
    private var lastActivityMs: Long = clockMs()

    fun effectiveMood(): OverlayMood {
        pruneExpired(clockMs())
        if (isDragging || isGlidingToEdge) return OverlayMood.DRAG
        if (baseMood.isUrgentAgentMood) return baseMood
        if (poutUntilMs != null) return OverlayMood.POUT
        return baseMood
    }

    fun updateBaseMood(wire: String?): OverlayMood {
        val now = clockMs()
        pruneExpired(now)
        val parsed = OverlayMood.fromWire(wire)
        // Never allow a transient physical wire mood to pollute baseMood.
        val nextBase = if (parsed == OverlayMood.DRAG) OverlayMood.IDLE else parsed
        val changed = nextBase != baseMood
        baseMood = nextBase
        if (baseMood.isUrgentAgentMood) {
            poutUntilMs = null
        }
        // Any active mood or transition wakes the overlay from idle dimming/peeking;
        // repeated identical idle pushes do NOT reset the dim/peek timer.
        if (changed || (baseMood != OverlayMood.IDLE && baseMood != OverlayMood.SLEEPING)) {
            lastActivityMs = now
        }
        return effectiveMood()
    }

    fun recordUserInteraction() {
        lastActivityMs = clockMs()
    }

    /**
     * Returns `true` after [IDLE_DIM_DELAY_MS] (10s) of calm resting in IDLE or
     * SLEEPING with no active drag, glide, or user/agent event (when [idleDimEnabled]).
     */
    fun shouldDimIdle(hasActiveNotice: Boolean = false): Boolean {
        if (!idleDimEnabled || hasActiveNotice || isDragging || isGlidingToEdge) return false
        val eff = effectiveMood()
        if (eff != OverlayMood.IDLE && eff != OverlayMood.SLEEPING) return false
        return (clockMs() - lastActivityMs) >= IDLE_DIM_DELAY_MS
    }

    /**
     * Returns `true` after [IDLE_PEEK_DELAY_MS] (30s) of calm idle resting so the
     * floating pet gently tucks halfway into the screen edge and peeks out.
     */
    fun shouldPeekEdge(hasActiveNotice: Boolean = false): Boolean {
        if (!idleDimEnabled || hasActiveNotice || isDragging || isGlidingToEdge) return false
        val eff = effectiveMood()
        if (eff != OverlayMood.IDLE && eff != OverlayMood.SLEEPING) return false
        return (clockMs() - lastActivityMs) >= IDLE_PEEK_DELAY_MS
    }

    fun updateAppearance(
        isPrism: Boolean? = null,
        sizeDp: Int? = null,
        idleDimEnabled: Boolean? = null,
    ): Boolean {
        var changed = false
        if (isPrism != null && this.isPrism != isPrism) {
            this.isPrism = isPrism
            changed = true
        }
        if (sizeDp != null) {
            val clamped = sizeDp.coerceIn(MIN_SIZE_DP, MAX_SIZE_DP)
            if (this.sizeDp != clamped) {
                this.sizeDp = clamped
                changed = true
            }
        }
        if (idleDimEnabled != null && this.idleDimEnabled != idleDimEnabled) {
            this.idleDimEnabled = idleDimEnabled
            changed = true
        }
        if (changed) lastActivityMs = clockMs()
        return changed
    }

    fun beginDrag(): OverlayMood {
        val now = clockMs()
        pruneExpired(now)
        isDragging = true
        isGlidingToEdge = false
        lastActivityMs = now
        return effectiveMood()
    }

    fun endDrag(glidingToEdge: Boolean): OverlayMood {
        val now = clockMs()
        pruneExpired(now)
        if (!isDragging) return effectiveMood()
        isDragging = false
        isGlidingToEdge = glidingToEdge
        lastActivityMs = now
        return effectiveMood()
    }

    fun finishGlide(): OverlayMood {
        val now = clockMs()
        pruneExpired(now)
        isDragging = false
        isGlidingToEdge = false
        lastActivityMs = now
        return effectiveMood()
    }

    fun triggerPout(durationMs: Long = DEFAULT_POUT_MS): OverlayMood {
        val now = clockMs()
        pruneExpired(now)
        lastActivityMs = now
        if (!baseMood.isUrgentAgentMood && !isDragging && !isGlidingToEdge) {
            poutUntilMs = now + durationMs.coerceAtLeast(500L)
        }
        return effectiveMood()
    }

    fun cancelTransient(): OverlayMood {
        isDragging = false
        isGlidingToEdge = false
        poutUntilMs = null
        lastActivityMs = clockMs()
        return effectiveMood()
    }

    fun remainingPoutMs(): Long? {
        val now = clockMs()
        pruneExpired(now)
        return poutUntilMs?.let { (it - now).coerceAtLeast(0L) }
    }

    private fun pruneExpired(nowMs: Long) {
        val until = poutUntilMs
        if (until != null && nowMs >= until) {
            poutUntilMs = null
        }
    }

    companion object {
        const val DEFAULT_SIZE_DP = 54
        const val MIN_SIZE_DP = 48
        const val MAX_SIZE_DP = 112
        const val DEFAULT_POUT_MS = 3_800L
        const val GLIDE_DURATION_MS = 360L

        /** First-run dock: right edge, 62% down usable height. */
        const val DEFAULT_DOCK_RIGHT = true
        const val DEFAULT_DOCK_Y_FRACTION = 0.62f

        /** Horizontal release fling velocity (px/s) that throws the pet to the flicked side. */
        const val FLING_PX_PER_S = 1_200f

        /** Calm idle duration before gently dimming to [IDLE_DIM_ALPHA]. */
        const val IDLE_DIM_DELAY_MS = 10_000L
        /** Calm idle duration before tucking halfway into the docked edge to peek out. */
        const val IDLE_PEEK_DELAY_MS = 30_000L
        const val IDLE_DIM_ALPHA = 0.60f
        /** Gentle low-power frame cadence while dimmed so idle animation stays alive. */
        const val DIMMED_IDLE_FRAME_MS = 360L
        /** Minimum dwell time for completion/error reply bubbles over other apps. */
        const val RESULT_BUBBLE_DISMISS_MS = 15_000L

        /**
         * Computes the docked X coordinate for the floating pet window:
         * - Normal: inset by [marginPx] from the docked edge.
         * - Peeking ([peeking] == true): tucked halfway off the docked edge so the pet peeks out.
         */
        fun dockedX(
            screenWidth: Int,
            petSizePx: Int,
            marginPx: Int,
            dockedRight: Boolean,
            peeking: Boolean = false,
        ): Int {
            if (peeking) {
                val half = petSizePx / 2
                return if (dockedRight) screenWidth - half else -half
            }
            return if (dockedRight) screenWidth - petSizePx - marginPx else marginPx
        }

        /**
         * Resolves which screen edge the pet docks to (`true` = right, `false` = left):
         * fast horizontal flick throws to the flicked side; gentle drop snaps to nearer edge.
         */
        fun resolveDockSide(
            x: Int,
            width: Int,
            screenWidth: Int,
            velocityX: Float = 0f,
        ): Boolean {
            if (kotlin.math.abs(velocityX) >= FLING_PX_PER_S) {
                return velocityX > 0f
            }
            val center = x + width / 2f
            return center >= screenWidth / 2f
        }

        /** Center `(cx, cy)` of the bottom-center 「×」 dismiss target shown while dragging. */
        fun dismissTargetCenter(
            screenWidth: Int,
            screenHeight: Int,
            targetSizePx: Int,
            bottomGapPx: Int,
        ): Pair<Int, Int> = (screenWidth / 2) to (screenHeight - bottomGapPx - targetSizePx / 2)

        /** Whether the pet's center lies within [hitRadiusPx] of the bottom-center 「×」 target. */
        fun isOverDismissTarget(
            petX: Int,
            petY: Int,
            petW: Int,
            petH: Int,
            targetCenterX: Int,
            targetCenterY: Int,
            hitRadiusPx: Int,
        ): Boolean {
            val dx = (petX + petW / 2 - targetCenterX).toLong()
            val dy = (petY + petH / 2 - targetCenterY).toLong()
            return dx * dx + dy * dy <= hitRadiusPx.toLong() * hitRadiusPx.toLong()
        }

        fun easeOutCubic(rawFraction: Float): Float {
            val t = rawFraction.coerceIn(0f, 1f)
            return 1f - (1f - t).toDouble().pow(3.0).toFloat()
        }

        fun interpolateCoord(start: Int, target: Int, rawFraction: Float): Int {
            val eased = easeOutCubic(rawFraction)
            return (start + (target - start) * eased).toInt()
        }
    }
}
