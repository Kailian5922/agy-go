package io.github.kailian5922.agy_go.system

import android.content.Context
import android.media.AudioManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings

/**
 * Classifies the Android device's haptic actuator (`linear` vs `rotor` vs `none`)
 * and plays distinct outcome patterns (2 crisp pulses for completion, 3 for error)
 * while respecting system silent mode and haptic-feedback preferences.
 *
 * Adapted from DSH Go v2.0.0 motor-tier adaptive haptics (AGPL-3.0).
 */
object HapticMotorPolicy {
    const val TIER_LINEAR = "linear"
    const val TIER_ROTOR = "rotor"
    const val TIER_NONE = "none"

    /** Pure classification helper for JVM unit tests and runtime detection. */
    fun classifyMotorTier(
        hasVibrator: Boolean,
        supportsClickAndTickPrimitives: Boolean,
        hasAmplitudeControl: Boolean,
    ): String {
        if (!hasVibrator) return TIER_NONE
        if (supportsClickAndTickPrimitives || hasAmplitudeControl) return TIER_LINEAR
        return TIER_ROTOR
    }

    /** Detects the device's physical haptic actuator tier safely across API 26–36. */
    fun detectMotorTier(context: Context): String {
        val vibrator = resolveVibrator(context) ?: return TIER_NONE
        val hasVibrator = runCatching { vibrator.hasVibrator() }.getOrDefault(false)
        if (!hasVibrator) return TIER_NONE
        val supportsPrimitives = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            runCatching {
                vibrator.areAllPrimitivesSupported(
                    VibrationEffect.Composition.PRIMITIVE_CLICK,
                    VibrationEffect.Composition.PRIMITIVE_TICK,
                )
            }.getOrDefault(false)
        } else {
            false
        }
        val hasAmplitude = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            runCatching { vibrator.hasAmplitudeControl() }.getOrDefault(false)
        } else {
            false
        }
        return classifyMotorTier(
            hasVibrator = true,
            supportsClickAndTickPrimitives = supportsPrimitives,
            hasAmplitudeControl = hasAmplitude,
        )
    }

    /**
     * Plays a distinct completion (2 pulses: light-then-firm) or error (3 crisp pulses)
     * haptic cue, automatically silenced when Android is in silent/muted mode or when
     * system touch haptics are disabled.
     */
    fun playOutcomeFeedback(
        context: Context,
        kind: String,
        preferredTier: String? = null,
    ): Boolean {
        if (preferredTier == "off" || preferredTier == TIER_NONE) return false
        if (!isHapticsAllowedBySystem(context)) return false
        val vibrator = resolveVibrator(context) ?: return false
        if (!runCatching { vibrator.hasVibrator() }.getOrDefault(false)) return false
        val tier = when (preferredTier) {
            TIER_LINEAR, TIER_ROTOR -> preferredTier
            else -> detectMotorTier(context)
        }
        if (tier == TIER_NONE) return false

        val isError = kind == "error" || kind == "failed"
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = if (tier == TIER_LINEAR) {
                    if (isError) {
                        VibrationEffect.createWaveform(
                            longArrayOf(0, 22, 52, 22, 52, 32),
                            intArrayOf(0, 175, 0, 175, 0, 230),
                            -1,
                        )
                    } else {
                        VibrationEffect.createWaveform(
                            longArrayOf(0, 18, 56, 28),
                            intArrayOf(0, 130, 0, 210),
                            -1,
                        )
                    }
                } else {
                    // Rotor/ERM motors need slightly wider gaps so pulses stay clean and distinct.
                    val timings = if (isError) {
                        longArrayOf(0, 28, 70, 28, 70, 40)
                    } else {
                        longArrayOf(0, 24, 80, 36)
                    }
                    VibrationEffect.createWaveform(timings, -1)
                }
                vibrator.vibrate(effect)
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(
                    if (isError) longArrayOf(0, 28, 70, 28, 70, 40)
                    else longArrayOf(0, 24, 80, 36),
                    -1,
                )
            }
            true
        }.getOrDefault(false)
    }

    private fun isHapticsAllowedBySystem(context: Context): Boolean {
        val am = runCatching {
            context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        }.getOrNull()
        if (am != null && am.ringerMode == AudioManager.RINGER_MODE_SILENT) {
            return false
        }
        val hapticSetting = runCatching {
            Settings.System.getInt(
                context.contentResolver,
                Settings.System.HAPTIC_FEEDBACK_ENABLED,
                1,
            )
        }.getOrDefault(1)
        return hapticSetting != 0
    }

    private fun resolveVibrator(context: Context): Vibrator? {
        return runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
        }.getOrNull()
    }
}
