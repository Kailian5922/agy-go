package io.github.kailian5922.agy_go.system

import org.junit.Assert.assertEquals
import org.junit.Test

class HapticMotorPolicyTest {

    @Test
    fun classifyMotorTierDistinguishesNoneLinearAndRotor() {
        assertEquals(
            HapticMotorPolicy.TIER_NONE,
            HapticMotorPolicy.classifyMotorTier(
                hasVibrator = false,
                supportsClickAndTickPrimitives = true,
                hasAmplitudeControl = true,
            ),
        )
        assertEquals(
            HapticMotorPolicy.TIER_LINEAR,
            HapticMotorPolicy.classifyMotorTier(
                hasVibrator = true,
                supportsClickAndTickPrimitives = true,
                hasAmplitudeControl = false,
            ),
        )
        assertEquals(
            HapticMotorPolicy.TIER_LINEAR,
            HapticMotorPolicy.classifyMotorTier(
                hasVibrator = true,
                supportsClickAndTickPrimitives = false,
                hasAmplitudeControl = true,
            ),
        )
        assertEquals(
            HapticMotorPolicy.TIER_ROTOR,
            HapticMotorPolicy.classifyMotorTier(
                hasVibrator = true,
                supportsClickAndTickPrimitives = false,
                hasAmplitudeControl = false,
            ),
        )
    }
}
