package io.github.kailian5922.agy_go.pet

import kotlin.math.pow

/**
 * Pure 12-mood catalog matching the v13 dual-form Gemini-chan pixel-art sprite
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

    private var poutUntilMs: Long? = null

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
        baseMood = if (parsed == OverlayMood.DRAG) OverlayMood.IDLE else parsed
        if (baseMood.isUrgentAgentMood) {
            poutUntilMs = null
        }
        return effectiveMood()
    }

    fun updateAppearance(isPrism: Boolean? = null, sizeDp: Int? = null): Boolean {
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
        return changed
    }

    fun beginDrag(): OverlayMood {
        pruneExpired(clockMs())
        isDragging = true
        isGlidingToEdge = false
        return effectiveMood()
    }

    fun endDrag(glidingToEdge: Boolean): OverlayMood {
        pruneExpired(clockMs())
        if (!isDragging) return effectiveMood()
        isDragging = false
        isGlidingToEdge = glidingToEdge
        return effectiveMood()
    }

    fun finishGlide(): OverlayMood {
        pruneExpired(clockMs())
        isDragging = false
        isGlidingToEdge = false
        return effectiveMood()
    }

    fun triggerPout(durationMs: Long = DEFAULT_POUT_MS): OverlayMood {
        val now = clockMs()
        pruneExpired(now)
        if (!baseMood.isUrgentAgentMood && !isDragging && !isGlidingToEdge) {
            poutUntilMs = now + durationMs.coerceAtLeast(500L)
        }
        return effectiveMood()
    }

    fun cancelTransient(): OverlayMood {
        isDragging = false
        isGlidingToEdge = false
        poutUntilMs = null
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
        const val DEFAULT_SIZE_DP = 68
        const val MIN_SIZE_DP = 48
        const val MAX_SIZE_DP = 112
        const val DEFAULT_POUT_MS = 3_800L
        const val GLIDE_DURATION_MS = 360L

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
