// Decoupled live streaming pulse & hysteresis speed gauge for AGY Go.
// Inspired by DSH Go's RunPulse / SpeedGauge architecture: keeps high-frequency
// token-rate sampling out of ChatState so steady streaming never causes
// whole-widget rebuild storms in ActivityStrip or StarlingPetOverlay.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'live_activity_state.dart' show appForegroundProvider;
import 'turn_telemetry.dart' show estimateTokenCount;

/// Sliding-window token throughput meter (tokens/sec) for live streaming.
class TokenRateMeter {
  TokenRateMeter({
    this.window = const Duration(milliseconds: 2500),
    this.minSpan = const Duration(milliseconds: 500),
    this.stallAfter = const Duration(milliseconds: 1500),
  });

  final Duration window;
  final Duration minSpan;
  final Duration stallAfter;

  final List<({DateTime at, double tokens})> _samples = [];
  int _head = 0;
  double _tokenSum = 0;
  DateTime? _burstStart;

  DateTime? get lastAt => _head < _samples.length ? _samples.last.at : null;

  void add(DateTime at, double tokens) {
    if (tokens <= 0) return;
    final last = lastAt;
    if (last == null || at.difference(last) > stallAfter) {
      _burstStart = at;
    }
    final when = last != null && at.isBefore(last) ? last : at;
    _samples.add((at: when, tokens: tokens));
    _tokenSum += tokens;
  }

  void clear() {
    _samples.clear();
    _head = 0;
    _tokenSum = 0;
    _burstStart = null;
  }

  double rateAt(DateTime now) {
    final last = lastAt;
    if (last == null || now.difference(last) > stallAfter) return 0;
    final from = now.subtract(window);
    while (_head < _samples.length && _samples[_head].at.isBefore(from)) {
      _tokenSum -= _samples[_head].tokens;
      _head++;
    }
    if (_head >= _samples.length) {
      clear();
      return 0;
    }
    if (_head >= 64 && _head * 2 >= _samples.length) {
      _samples.removeRange(0, _head);
      _head = 0;
      var sum = 0.0;
      for (final s in _samples) {
        sum += s.tokens;
      }
      _tokenSum = sum;
    }
    final start =
        _burstStart != null && _burstStart!.isAfter(from) ? _burstStart! : from;
    final span = now.difference(start);
    final seconds = (span < minSpan ? minSpan : span).inMicroseconds / 1e6;
    return (_tokenSum > 0 ? _tokenSum : 0.0) / seconds;
  }
}

/// Maps continuous tokens/sec into 4 discrete gears with hysteresis and a
/// minimum dwell time so UI indicators and pet animations never flicker.
///
/// - `1`: idle / no tokens flowing (waiting for first token or running tools)
/// - `2`: slow stream (`> 0` tok/s)
/// - `3`: normal stream (`>= 30` tok/s, exits `< 24` tok/s)
/// - `4`: fast burst (`>= 75` tok/s, exits `< 60` tok/s)
class SpeedGauge {
  SpeedGauge({this.minDwell = const Duration(milliseconds: 900)});

  final Duration minDwell;

  static const Map<int, double> enterAt = <int, double>{3: 30, 4: 75};
  static const double exitRatio = 0.8;

  int _level = 1;
  DateTime? _changedAt;

  int get level => _level;

  int update(double tps, DateTime now) {
    final target = targetFor(tps, _level);
    if (target == _level) return _level;
    final changed = _changedAt;
    if (changed != null && now.difference(changed) < minDwell) {
      return _level;
    }
    _level = target;
    _changedAt = now;
    return _level;
  }

  void reset() {
    _level = 1;
    _changedAt = null;
  }

  static int targetFor(double tps, int current) {
    if (tps <= 0) return 1;
    var level = math.max(current, 2);
    while (level < 4 && tps >= enterAt[level + 1]!) {
      level++;
    }
    while (level > 2 && tps < enterAt[level]! * exitRatio) {
      level--;
    }
    return level;
  }
}

/// Decoupled live pulse channel for the active turn.
///
/// Only calls [notifyListeners] when the discrete [level] gear changes (or on
/// reset), keeping streaming chunks off the widget rebuild hot path.
class RunPulse extends ChangeNotifier {
  RunPulse({
    DateTime Function()? clock,
    this.tick = const Duration(milliseconds: 250),
    TokenRateMeter? meter,
    SpeedGauge? gauge,
  }) : _clock = clock ?? DateTime.now,
       meter = meter ?? TokenRateMeter(),
       gauge = gauge ?? SpeedGauge();

  final DateTime Function() _clock;
  final Duration tick;
  final TokenRateMeter meter;
  final SpeedGauge gauge;

  Timer? _timer;
  bool _disposed = false;
  bool _samplingEnabled = true;

  double _turnEstimatedTokens = 0;
  double _scale = 1.0;
  double _tps = 0.0;

  /// Discrete gear `1..4` (UI may render `0` when waiting for approval).
  int get level => gauge.level;

  /// Latest calibrated tokens/sec (0.0 when paused/idle).
  double get tokensPerSecond => _tps;

  /// Current calibration multiplier learned from server usage events.
  double get calibrationScale => _scale;

  /// Suggested animation tempo multiplier for 极其喵 based on [level].
  double get petTempo => switch (level) {
    4 => 1.45,
    3 => 1.22,
    2 => 1.08,
    _ => 1.0,
  };

  /// Records a streamed thought or reply text chunk.
  void recordChunk(String text, [DateTime? at]) {
    if (_disposed || text.isEmpty) return;
    final tokens = estimateTokenCount(text);
    if (tokens <= 0) return;
    _turnEstimatedTokens += tokens;
    final now = at ?? _clock();
    meter.add(now, tokens);
    _update(now);
    _ensureTimer();
  }

  /// Gently calibrates the local token estimator against server-reported
  /// `usage.generatedTokens` once enough tokens have streamed.
  void calibrateWithUsage(int? actualOutputTokens) {
    if (_disposed || actualOutputTokens == null || actualOutputTokens <= 0) {
      return;
    }
    if (_turnEstimatedTokens < 40) return;
    final ratio = (actualOutputTokens / _turnEstimatedTokens).clamp(0.4, 2.5);
    _scale = _scale * 0.5 + ratio * 0.5;
  }

  /// Clears per-turn samples (preserves learned [_scale] across turns).
  void reset() {
    if (_disposed) return;
    _stopTimer();
    meter.clear();
    _turnEstimatedTokens = 0;
    _tps = 0.0;
    final before = gauge.level;
    gauge.reset();
    if (gauge.level != before) {
      _notify();
    }
  }

  /// Pauses periodic decay ticks while backgrounded without losing calibration.
  void setSamplingEnabled(bool enabled) {
    if (_disposed || enabled == _samplingEnabled) return;
    _samplingEnabled = enabled;
    if (!enabled) {
      _stopTimer();
      return;
    }
    tickNow();
    if (meter.lastAt != null) _ensureTimer();
  }

  @visibleForTesting
  void tickNow([DateTime? at]) {
    if (_disposed) return;
    final now = at ?? _clock();
    _update(now);
    final last = meter.lastAt;
    final idle =
        gauge.level == 1 &&
        (last == null || now.difference(last) > meter.stallAfter);
    if (idle) {
      meter.clear();
      _stopTimer();
    }
  }

  void _update(DateTime now) {
    _tps = meter.rateAt(now) * _scale;
    final before = gauge.level;
    if (gauge.update(_tps, now) != before) {
      _notify();
    }
    if (gauge.level == 1 && meter.lastAt == null) {
      _stopTimer();
    }
  }

  void _ensureTimer() {
    if (_timer != null || _disposed || !_samplingEnabled) return;
    _timer = Timer.periodic(tick, (_) => tickNow());
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimer();
    super.dispose();
  }
}

/// Shared live pulse for the foreground chat session.
final runPulseProvider = Provider<RunPulse>((ref) {
  final pulse = RunPulse();
  ref.listen<bool>(appForegroundProvider, (_, foreground) {
    pulse.setSamplingEnabled(foreground);
  }, fireImmediately: true);
  ref.onDispose(pulse.dispose);
  return pulse;
});
