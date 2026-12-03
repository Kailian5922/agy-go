import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'accent.dart';
import 'motion.dart';

/// Harmonized 4-stop chromatic palette for the homepage flowing prism aurora,
/// adapted for each [AppAccent] across dark and light brightness modes.
@immutable
class PrismAuroraPalette {
  const PrismAuroraPalette({
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.specular,
  });

  /// Primary sweeping horizon aurora hue (e.g. luminous cobalt / sky blue).
  final Color primary;

  /// Secondary counter-drifting prism harmonic (e.g. iris violet).
  final Color secondary;

  /// Tertiary iridescent accent pool (e.g. ice cyan / warm gold).
  final Color tertiary;

  /// Bright specular light core gliding along the lower rim.
  final Color specular;

  factory PrismAuroraPalette.forAccent(
    AppAccent accent,
    Brightness brightness,
  ) {
    final dark = brightness == Brightness.dark;
    return switch (accent.id) {
      'daiqing' => dark
          ? const PrismAuroraPalette(
              primary: Color(0xFF2294D4),
              secondary: Color(0xFF637EFF),
              tertiary: Color(0xFF34DFC8),
              specular: Color(0xFFC2F0FF),
            )
          : const PrismAuroraPalette(
              primary: Color(0xFF56B7EB),
              secondary: Color(0xFF8EA7FF),
              tertiary: Color(0xFF6AE0D4),
              specular: Color(0xFFDFF6FF),
            ),
      'dusk' => dark
          ? const PrismAuroraPalette(
              primary: Color(0xFF8C6DFF),
              secondary: Color(0xFFD96EB6),
              tertiary: Color(0xFF59A2FF),
              specular: Color(0xFFE8DAFF),
            )
          : const PrismAuroraPalette(
              primary: Color(0xFFA58BFA),
              secondary: Color(0xFFE799CA),
              tertiary: Color(0xFF7BBCFF),
              specular: Color(0xFFF2E8FF),
            ),
      'turquoise' => dark
          ? const PrismAuroraPalette(
              primary: Color(0xFF1FC0AD),
              secondary: Color(0xFF4F8DFF),
              tertiary: Color(0xFF69F0CF),
              specular: Color(0xFFC9FFF4),
            )
          : const PrismAuroraPalette(
              primary: Color(0xFF50D2C3),
              secondary: Color(0xFF7CB6FF),
              tertiary: Color(0xFF8AEEE0),
              specular: Color(0xFFDCFFF8),
            ),
      'amber' => dark
          ? const PrismAuroraPalette(
              primary: Color(0xFFE5984C),
              secondary: Color(0xFFC96E8E),
              tertiary: Color(0xFFF6C96E),
              specular: Color(0xFFFFEBC8),
            )
          : const PrismAuroraPalette(
              primary: Color(0xFFF1B372),
              secondary: Color(0xFFE09AB3),
              tertiary: Color(0xFFF7D48E),
              specular: Color(0xFFFFF2DB),
            ),
      'graphite' => dark
          ? const PrismAuroraPalette(
              primary: Color(0xFF7D97C2),
              secondary: Color(0xFF9F8EC9),
              tertiary: Color(0xFFA6C8E2),
              specular: Color(0xFFE5EFFA),
            )
          : const PrismAuroraPalette(
              primary: Color(0xFF90A9D1),
              secondary: Color(0xFFB5A7DB),
              tertiary: Color(0xFFB0D0E6),
              specular: Color(0xFFECF3FC),
            ),
      _ => dark
          // Default 'mist' — signature obsidian cobalt ↔ ice-cyan ↔ iris-violet prism glow.
          ? const PrismAuroraPalette(
              primary: Color(0xFF2D8CFF),
              secondary: Color(0xFF7D6BFF),
              tertiary: Color(0xFF33DBFA),
              specular: Color(0xFFC4EEFF),
            )
          : const PrismAuroraPalette(
              primary: Color(0xFF5EB5FF),
              secondary: Color(0xFFA68BFA),
              tertiary: Color(0xFF6CE2FA),
              specular: Color(0xFFDEF4FF),
            ),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is PrismAuroraPalette &&
      other.primary == primary &&
      other.secondary == secondary &&
      other.tertiary == tertiary &&
      other.specular == specular;

  @override
  int get hashCode => Object.hash(primary, secondary, tertiary, specular);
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

/// Flowing chromatic horizon aurora + 3D perspective micro-dot wave field for
/// the homepage no-wallpaper mode.
///
/// Performance & battery invariants:
/// - Isolated in its own [RepaintBoundary] anchored to the bottom [heightFactor]
///   of the viewport so upper chrome (`ChatHeader`) never re-rasterizes.
/// - Drives repaints purely through a [ValueNotifier] passed to
///   [CustomPainter.repaint] — zero `setState()` or widget tree rebuilds per frame.
/// - Throttled to ~30 fps (`33ms` cadence) and automatically sleeps at `0 fps`
///   when app is backgrounded, reduced motion is active, or the route is covered
///   (`TickerMode` disabled).
class PrismAuroraLayer extends StatefulWidget {
  const PrismAuroraLayer({
    super.key,
    required this.accent,
    required this.brightness,
    this.intensity = 1.0,
    this.dotOpacity = 1.0,
    this.heightFactor = 0.58,
    this.animate = true,
  });

  final AppAccent accent;
  final Brightness brightness;

  /// Visual intensity multiplier (`1.0` on empty homepage, calmer during active chat).
  final double intensity;

  /// Opacity multiplier for the undulating 3D perspective micro-dot wave layer.
  final double dotOpacity;

  /// Fraction of the parent height occupied by the bottom-anchored aurora canvas.
  final double heightFactor;

  /// Whether continuous flowing animation is enabled (`false` in static previews).
  final bool animate;

  @override
  State<PrismAuroraLayer> createState() => _PrismAuroraLayerState();
}

class _PrismAuroraLayerState extends State<PrismAuroraLayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // ~30 fps budget keeps flowing aurora velvety smooth at 1/4th the GPU cost of 120Hz.
  static const _minTickInterval = Duration(milliseconds: 33);
  static const _initialPhase = 1.85;

  late final Ticker _ticker;
  final ValueNotifier<double> _phase = ValueNotifier<double>(_initialPhase);
  late final Listenable _repaintListenable;

  AppLifecycleState _lifecycle = AppLifecycleState.resumed;
  Duration _lastTickElapsed = Duration.zero;
  Duration _lastEmitElapsed = Duration.zero;
  double _accumulatedSec = _initialPhase;
  bool _reducedMotion = false;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick);
    _repaintListenable = Listenable.merge([
      _phase,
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

    final dt = (elapsed - _lastTickElapsed).inMicroseconds / 1000000.0;
    _lastTickElapsed = elapsed;
    _lastEmitElapsed = elapsed;

    // Clamp dt so waking from a stall/pause never jumps abruptly.
    final clampedDt = dt.clamp(0.0, 0.12);
    _accumulatedSec = (_accumulatedSec + clampedDt) % 6283.185307;
    _phase.value = _accumulatedSec;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = PrismAuroraPalette.forAccent(
      widget.accent,
      widget.brightness,
    );
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          widthFactor: 1.0,
          heightFactor: widget.heightFactor.clamp(0.2, 1.0),
          child: RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('home-prism-aurora'),
              painter: _PrismAuroraPainter(
                phase: _phase,
                repaint: _repaintListenable,
                palette: palette,
                isDark: widget.brightness == Brightness.dark,
                intensity: widget.intensity,
                dotOpacity: widget.dotOpacity,
              ),
              size: Size.infinite,
            ),
          ),
        ),
      ),
    );
  }
}

class _PrismAuroraPainter extends CustomPainter {
  const _PrismAuroraPainter({
    required this.phase,
    required Listenable repaint,
    required this.palette,
    required this.isDark,
    required this.intensity,
    required this.dotOpacity,
  }) : super(repaint: repaint);

  final ValueNotifier<double> phase;
  final PrismAuroraPalette palette;
  final bool isDark;
  final double intensity;
  final double dotOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || intensity <= 0.001) return;
    final t = phase.value;
    final program = PrismAuroraShader.program;
    if (program != null) {
      final shader = program.fragmentShader();
      try {
        _bindUniforms(shader, size, t);
        canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
        return;
      } finally {
        shader.dispose();
      }
    }
    _paintFallback(canvas, size, t);
  }

  void _bindUniforms(ui.FragmentShader shader, Size size, double t) {
    // 0..1: uSize
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    // 2..5: uParams (phaseSec, intensity, isDark, dotOpacity)
    shader.setFloat(2, t);
    shader.setFloat(3, intensity);
    shader.setFloat(4, isDark ? 1.0 : 0.0);
    shader.setFloat(5, dotOpacity);
    // 6..9: uColorA
    _setColor(shader, 6, palette.primary);
    // 10..13: uColorB
    _setColor(shader, 10, palette.secondary);
    // 14..17: uColorC
    _setColor(shader, 14, palette.tertiary);
    // 18..21: uSpecColor
    _setColor(shader, 18, palette.specular);
  }

  static void _setColor(ui.FragmentShader shader, int index, Color color) {
    shader.setFloat(index, color.r);
    shader.setFloat(index + 1, color.g);
    shader.setFloat(index + 2, color.b);
    shader.setFloat(index + 3, color.a);
  }

  /// Lightweight Canvas fallback used briefly before async shader precache
  /// completes and in software test bindings.
  void _paintFallback(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    final k = intensity.clamp(0.0, 1.2);
    final baseAlpha = (isDark ? 0.34 : 0.24) * k;

    void drawLobe(Offset center, double rx, double ry, Color color, double a) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(1.0, ry / math.max(rx, 1.0));
      final rRect = Rect.fromCircle(center: Offset.zero, radius: rx);
      canvas.drawRect(
        rRect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: a.clamp(0.0, 1.0)),
              color.withValues(alpha: 0),
            ],
          ).createShader(rRect),
      );
      canvas.restore();
    }

    final cxA = w * (0.42 + 0.24 * math.sin(t * 0.31));
    final cxB = w * (0.60 + 0.24 * math.cos(t * 0.26 + 0.85));
    final cxC = w * (0.50 + 0.32 * math.sin(t * 0.22 - 1.15));
    final sweepX = w * (0.50 + 0.38 * math.sin(t * 0.45));

    drawLobe(Offset(cxA, h * 0.96), w * 0.62, h * 0.64, palette.primary, baseAlpha);
    drawLobe(Offset(cxB, h * 0.98), w * 0.58, h * 0.60, palette.secondary, baseAlpha * 0.9);
    drawLobe(Offset(cxC, h * 0.95), w * 0.48, h * 0.46, palette.tertiary, baseAlpha * 0.85);
    drawLobe(
      Offset(sweepX, h * 0.98),
      w * 0.36,
      h * 0.20,
      palette.specular,
      (isDark ? 0.38 : 0.22) * k,
    );

    if (dotOpacity > 0.01) {
      final dotPaint = Paint()..strokeCap = StrokeCap.round;
      const rows = 8;
      const cols = 18;
      for (var r = 0; r < rows; r++) {
        final perspY = (r + 0.5) / rows;
        final yBase = h * (0.44 + perspY * 0.54);
        final rowFade = math.sin(perspY * math.pi) * dotOpacity * k;
        for (var c = 0; c < cols; c++) {
          final nx = (c + 0.5) / cols;
          final spread = 0.65 + perspY * 0.55;
          final x = w * (0.5 + (nx - 0.5) * spread);
          final swell = math.sin(nx * 6.0 + perspY * 4.2 - t * 0.9);
          final y = yBase + swell * 4.0 * perspY;
          final hFade = math.sin(nx * math.pi);
          final alpha =
              ((isDark ? 0.42 : 0.24) * rowFade * hFade * (0.5 + 0.5 * swell))
                  .clamp(0.0, 0.7);
          if (alpha <= 0.02) continue;
          final color = Color.lerp(palette.primary, palette.secondary, nx)!;
          dotPaint.color = Color.lerp(color, palette.specular, 0.35)!
              .withValues(alpha: alpha);
          canvas.drawCircle(Offset(x, y), 0.75 + perspY * 0.75, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PrismAuroraPainter old) =>
      old.palette != palette ||
      old.isDark != isDark ||
      old.intensity != intensity ||
      old.dotOpacity != dotOpacity;
}
