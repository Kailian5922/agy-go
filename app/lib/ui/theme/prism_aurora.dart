// Pure Horizon Optical Background for AGY Go (Volumetric fBm Aurora +
// Perspective Halftone Dot-Matrix Wave + IGN anti-banding dithering).
// Visual shader adapted from Obsidian Prism (GPL-3.0) and agy-claude-style (MIT)
// — see THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Display mode for [PrismAuroraLayer], matching `horizon-bg`'s dual mode:
/// - [welcome]: fuller, higher horizon glow (`presence = 1.0`, `reach = 0.47`)
/// - [conversation]: calmer, lower horizon glow (`presence = 0.56`, `reach = 0.34`)
enum PrismAuroraMode {
  welcome(presence: 1.0, reach: 0.47),
  conversation(presence: 0.56, reach: 0.34);

  const PrismAuroraMode({required this.presence, required this.reach});

  final double presence;
  final double reach;
}

/// Shared cache & preloader for `shaders/prism_aurora.frag`.
abstract final class PrismAuroraShader {
  static const assetPath = 'shaders/prism_aurora.frag';

  static final ValueNotifier<ui.FragmentProgram?> programListenable =
      ValueNotifier<ui.FragmentProgram?>(null);

  static Future<ui.FragmentProgram?>? _inflight;
  static bool _failed = false;

  static ui.FragmentProgram? get program => programListenable.value;

  static bool get isSupported => !kIsWeb && !_failed;

  static Future<ui.FragmentProgram?> precache() {
    if (program != null) return Future.value(program);
    if (!isSupported) return Future.value(null);
    return _inflight ??= ui.FragmentProgram.fromAsset(assetPath).then(
      (loaded) {
        programListenable.value = loaded;
        return loaded;
      },
      onError: (Object _, StackTrace _) {
        _failed = true;
        _inflight = null;
        return null;
      },
    );
  }
}

/// Full-bleed, bottom-anchored volumetric fBm horizon aurora + curved
/// perspective halftone dot-matrix wave background for no-wallpaper home mode.
///
/// Performance & battery invariants:
/// - Isolated in its own [RepaintBoundary] and drives repaints purely through
///   a [ValueNotifier] passed to [CustomPainter.repaint] (zero `setState()` or
///   widget rebuilds per frame).
/// - Throttled to ~30 fps (`34ms` cadence) matching `horizon-bg.js`.
/// - Automatically pauses at `0 fps` when backgrounded, under reduced motion,
///   or when covered by another route (`TickerMode` disabled).
/// - Renders full-bleed so shader coordinates match `(0..size.width, 0..size.height)`
///   1:1 with zero vertical clipping; upper clear sky exits early in the shader.
class PrismAuroraLayer extends StatefulWidget {
  const PrismAuroraLayer({
    super.key,
    required this.brightness,
    this.mode = PrismAuroraMode.welcome,
    this.reachOverride,
    this.presenceOverride,
    this.animate = true,
  });

  final Brightness brightness;
  final PrismAuroraMode mode;

  /// Optional override for compact preview containers (e.g. Appearance card).
  final double? reachOverride;
  final double? presenceOverride;

  /// Whether continuous flowing animation is enabled (`false` in static previews).
  final bool animate;

  @override
  State<PrismAuroraLayer> createState() => _PrismAuroraLayerState();
}

class _PrismAuroraLayerState extends State<PrismAuroraLayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // ~30 fps budget matching horizon-bg.js (34ms interval).
  static const _minTickInterval = Duration(milliseconds: 34);

  late final Ticker _ticker;
  final ValueNotifier<double> _flowSec = ValueNotifier<double>(0.0);
  late final Listenable _repaintListenable;

  AppLifecycleState _lifecycle = AppLifecycleState.resumed;
  Duration _lastTickElapsed = Duration.zero;
  Duration _lastEmitElapsed = Duration.zero;
  double _accumulatedSec = 0.0;
  bool _reducedMotion = false;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick);
    _repaintListenable = Listenable.merge([
      _flowSec,
      PrismAuroraShader.programListenable,
    ]);
    if (PrismAuroraShader.isSupported && PrismAuroraShader.program == null) {
      unawaited(PrismAuroraShader.precache());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = AppMotion.reduced(context);
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant PrismAuroraLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncTicker();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    _syncTicker();
  }

  bool get _shouldAnimate =>
      widget.animate &&
      !_reducedMotion &&
      _tickerEnabled &&
      _lifecycle == AppLifecycleState.resumed;

  void _syncTicker() {
    if (_shouldAnimate) {
      if (!_ticker.isActive) {
        _lastTickElapsed = Duration.zero;
        _lastEmitElapsed = Duration.zero;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (_lastTickElapsed == Duration.zero) {
      _lastTickElapsed = elapsed;
      _lastEmitElapsed = elapsed;
      return;
    }
    final sinceEmit = elapsed - _lastEmitElapsed;
    if (sinceEmit < _minTickInterval) return;

    final rawDt = (elapsed - _lastTickElapsed).inMicroseconds / 1000000.0;
    _lastTickElapsed = elapsed;
    _lastEmitElapsed = elapsed;

    // Clamp dt <= 0.05s just like horizon-bg.js so resume never jumps abruptly.
    final clampedDt = rawDt.clamp(0.0, 0.05);
    _accumulatedSec = (_accumulatedSec + clampedDt) % 6283.185307;
    _flowSec.value = _accumulatedSec;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _flowSec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final still = !widget.animate || _reducedMotion;
    final presence = widget.presenceOverride ?? widget.mode.presence;
    final reach = widget.reachOverride ?? widget.mode.reach;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('home-prism-aurora'),
          painter: _HorizonAuroraPainter(
            flowSec: _flowSec,
            repaint: _repaintListenable,
            isDark: widget.brightness == Brightness.dark,
            dpr: dpr,
            still: still,
            presence: presence,
            reach: reach,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _HorizonAuroraPainter extends CustomPainter {
  const _HorizonAuroraPainter({
    required this.flowSec,
    required Listenable repaint,
    required this.isDark,
    required this.dpr,
    required this.still,
    required this.presence,
    required this.reach,
  }) : super(repaint: repaint);

  final ValueNotifier<double> flowSec;
  final bool isDark;
  final double dpr;
  final bool still;
  final double presence;
  final double reach;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || presence <= 0.001) return;
    final sec = flowSec.value;
    final timeSec = 12.0 + sec;
    final breath = still
        ? 0.58
        : 0.48 +
            0.24 * math.sin(sec * 1.15) +
            0.06 * math.sin(sec * 2.05 + 0.9);

    final program = PrismAuroraShader.program;
    if (program != null) {
      final shader = program.fragmentShader();
      try {
        // 0..1: uSize (logical dp)
        shader.setFloat(0, size.width);
        shader.setFloat(1, size.height);
        // 2..5: uMetrics (dpr, timeSec, isDark, reach)
        shader.setFloat(2, dpr.clamp(1.0, 4.0));
        shader.setFloat(3, timeSec);
        shader.setFloat(4, isDark ? 1.0 : 0.0);
        shader.setFloat(5, reach);
        // 6..7: uEnergy (intensity/breath, presence)
        shader.setFloat(6, breath);
        shader.setFloat(7, presence);
        canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
        return;
      } finally {
        shader.dispose();
      }
    }

    _paintFallback(canvas, size, timeSec, breath);
  }

  /// Lightweight Canvas 2D radial gradient fallback matching `horizon-bg.js`
  /// when the GPU FragmentProgram is still compiling or unavailable in tests.
  void _paintFallback(Canvas canvas, Size size, double timeSec, double breath) {
    final w = size.width;
    final h = size.height;
    final cx = w * (0.5 + 0.08 * math.sin(timeSec * 0.35));
    final radius = math.max(w, h) * 0.72;
    final a = ((isDark ? 0.36 : 0.24) * presence * (0.85 + 0.25 * breath))
        .clamp(0.0, 0.85);
    final rect = Rect.fromCircle(center: Offset(cx, h * 0.98), radius: radius);
    final colors = isDark
        ? [
            const Color(0xFF5CC6FC).withValues(alpha: a),
            const Color(0xFF736EE6).withValues(alpha: a * 0.55),
            const Color(0x000E0E12),
          ]
        : [
            const Color(0xFF3898FF).withValues(alpha: a),
            const Color(0xFF7C3AED).withValues(alpha: a * 0.45),
            const Color(0x00F6F8FC),
          ];
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: colors,
          stops: const [0.0, 0.45, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_HorizonAuroraPainter old) =>
      old.isDark != isDark ||
      old.dpr != dpr ||
      old.still != still ||
      old.presence != presence ||
      old.reach != reach;
}
