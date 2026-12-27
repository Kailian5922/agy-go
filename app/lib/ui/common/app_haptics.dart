import 'dart:async';

import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';

/// Physical vibration actuator class detected on Android.
enum HapticMotorTier {
  linear,
  rotor,
  none;

  static HapticMotorTier parse(String? raw) => switch (raw?.trim().toLowerCase()) {
    'linear' => HapticMotorTier.linear,
    'rotor' => HapticMotorTier.rotor,
    'none' || 'off' => HapticMotorTier.none,
    _ => HapticMotorTier.linear,
  };
}

/// User preference for motor-tier adaptive haptic feedback.
enum HapticPreference {
  auto,
  linear,
  rotor,
  off;

  String get wireValue => name;

  String get label => switch (this) {
    HapticPreference.auto => tr('自动识别', 'Auto Detect'),
    HapticPreference.linear => tr('线性马达', 'Linear Motor'),
    HapticPreference.rotor => tr('转子马达', 'Rotor Motor'),
    HapticPreference.off => tr('关闭', 'Off'),
  };

  String get description => switch (this) {
    HapticPreference.auto => tr(
      '自动识别线性 / 转子马达并匹配清脆细腻或利落单震',
      'Auto-detect linear or rotor motor and tune haptic crispness',
    ),
    HapticPreference.linear => tr(
      '保留滑动刻度、轻点与流转微震（适合 X 轴线性马达）',
      'Keep micro-ticks, light taps & fluid pulses (best for X-axis linear motors)',
    ),
    HapticPreference.rotor => tr(
      '省略高频微震，仅保留清晰单点按与完成提示，避免发糊',
      'Skip rapid micro-ticks; keep clean taps & completion cues to avoid muddiness',
    ),
    HapticPreference.off => tr('关闭应用内触感反馈', 'Disable in-app haptic feedback'),
  };

  static HapticPreference parse(String? raw) => switch (raw?.trim().toLowerCase()) {
    'linear' => HapticPreference.linear,
    'rotor' => HapticPreference.rotor,
    'off' || 'none' => HapticPreference.off,
    _ => HapticPreference.auto,
  };
}

/// Motor-tier adaptive haptic dispatcher (adapted from DSH Go v2.0.0).
///
/// - On **linear** motors: micro selection ticks, light taps, medium confirmations,
///   and 2-pulse success / 3-pulse error outcomes all fire cleanly.
/// - On **rotor** motors: high-frequency micro ticks (`tick()`) are suppressed so
///   ERM actuators don't buzz into a muddy hum, while deliberate taps and outcome
///   pulses remain crisp.
/// - When **off** or **none**: all haptics are silently suppressed.
class AppHaptics {
  AppHaptics._();

  static const _systemChannel = MethodChannel('agy/system');
  static HapticMotorTier _detectedTier = HapticMotorTier.linear;
  static HapticPreference _preference = HapticPreference.auto;

  static HapticMotorTier get detectedTier => _detectedTier;
  static HapticPreference get preference => _preference;

  /// Effective actuator tier combining hardware detection and user override.
  static HapticMotorTier get effectiveTier => switch (_preference) {
    HapticPreference.off => HapticMotorTier.none,
    HapticPreference.linear => HapticMotorTier.linear,
    HapticPreference.rotor => HapticMotorTier.rotor,
    HapticPreference.auto => _detectedTier,
  };

  static void configure({
    HapticMotorTier? detectedTier,
    HapticPreference? preference,
  }) {
    if (detectedTier != null) _detectedTier = detectedTier;
    if (preference != null) _preference = preference;
  }

  /// High-frequency micro-tick for sliders, segmented pills, switches, and scroll detents.
  /// Fires on linear motors only; skipped on rotor motors to prevent muddy buzzing.
  static void tick() {
    if (effectiveTier != HapticMotorTier.linear) return;
    unawaited(HapticFeedback.selectionClick());
  }

  /// Deliberate single tap feedback (buttons, menu items, chips).
  static void tap() {
    switch (effectiveTier) {
      case HapticMotorTier.none:
        return;
      case HapticMotorTier.linear:
        unawaited(HapticFeedback.lightImpact());
      case HapticMotorTier.rotor:
        unawaited(HapticFeedback.selectionClick());
    }
  }

  /// Distinct confirmation feedback (send prompt, approve permission, commit action).
  static void confirm() {
    switch (effectiveTier) {
      case HapticMotorTier.none:
        return;
      case HapticMotorTier.linear:
      case HapticMotorTier.rotor:
        unawaited(HapticFeedback.mediumImpact());
    }
  }

  /// Distinct 2-pulse completion cue (light then firm) via Android Vibrator.
  static Future<void> outcomeSuccess() => _playOutcome('success');

  /// Distinct 3-pulse error cue via Android Vibrator.
  static Future<void> outcomeError() => _playOutcome('error');

  static Future<void> _playOutcome(String kind) async {
    final tier = effectiveTier;
    if (tier == HapticMotorTier.none) return;
    try {
      await _systemChannel.invokeMethod<bool>('playHapticOutcome', {
        'kind': kind,
        'tier': tier.name,
      });
    } on MissingPluginException {
      if (kind == 'error') {
        await HapticFeedback.heavyImpact();
      } else {
        await HapticFeedback.mediumImpact();
      }
    } catch (_) {}
  }
}
