// Interactive Liquid Glass controls (LiquidToggle, LiquidSlider, LiquidDragPhysics,
// and LiquidDropletLens) adapted from Kyant0/AndroidLiquidGlass (Apache-2.0) —
// see THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// Single-ticker multi-spring physics engine ported from Kyant0/AndroidLiquidGlass
/// (`DampedDragAnimation.kt`):
/// - Uses ONE [Ticker] + ONE [ChangeNotifier] notification per vsync frame (zero
///   per-frame allocations and zero multi-controller rebuild storms).
/// - 1:1 direct finger tracking during active drag for instant tactile response,
///   combined with damped spring press/scale pop and velocity squash-and-stretch.
/// - Automatically stops its [Ticker] the moment all springs settle (0 idle CPU).
class LiquidDragPhysics extends ChangeNotifier {
  LiquidDragPhysics({
    required TickerProvider vsync,
    required double initialValue,
    double minValue = 0.0,
    double maxValue = 1.0,
    this.pressedScaleX = 1.46,
    this.pressedScaleY = 1.46,
    this.velocityDivisor = 28.0,
  }) : _minValue = minValue,
       _maxValue = maxValue,
       _value = initialValue.clamp(minValue, maxValue),
       _valueTarget = initialValue.clamp(minValue, maxValue) {
    _ticker = vsync.createTicker(_onTick);
  }

  double _minValue;
  double _maxValue;
  double get minValue => _minValue;
  double get maxValue => _maxValue;
  final double pressedScaleX;
  final double pressedScaleY;
  final double velocityDivisor;

  late final Ticker _ticker;
  Duration? _lastElapsed;
  DateTime? _lastDragStamp;
  bool _disposed = false;
  bool _pendingAutoRelease = false;

  // Position spring (stiffness=760, critical damping ratio=1.0)
  double _value;
  double _valueTarget;
  double _valueVel = 0.0;

  // Press progress spring 0..1 (stiffness=880, critical damping ratio=1.0)
  double _press = 0.0;
  double _pressTarget = 0.0;
  double _pressVel = 0.0;

  // X/Y scale springs (stiffness=260, underdamped ratios 0.60 / 0.70)
  double _scaleX = 1.0;
  double _scaleXTarget = 1.0;
  double _scaleXVel = 0.0;

  double _scaleY = 1.0;
  double _scaleYTarget = 1.0;
  double _scaleYVel = 0.0;

  // Normalized drag velocity for liquid squash-and-stretch
  double _dragVel = 0.0;
  double _dragVelTarget = 0.0;

  double get value => _value.clamp(minValue, maxValue);
  double get targetValue => _valueTarget;
  double get span => math.max(maxValue - minValue, 1e-6);
  double get progress => ((value - minValue) / span).clamp(0.0, 1.0);
  double get pressProgress => _press.clamp(0.0, 1.0);
  Listenable get listenable => this;

  double get effectiveScaleX {
    final v = (_dragVel.abs() / velocityDivisor).clamp(0.0, 1.0);
    final stretch = 1.0 - (v * 0.70).clamp(0.0, 0.20);
    return (_scaleX / stretch).clamp(0.78, pressedScaleX * 1.28);
  }

  double get effectiveScaleY {
    final v = (_dragVel.abs() / velocityDivisor).clamp(0.0, 1.0);
    final squash = 1.0 - (v * 0.25).clamp(0.0, 0.14);
    return (_scaleY * squash).clamp(0.74, pressedScaleY * 1.15);
  }

  void _ensureTicking() {
    if (_disposed || _ticker.isActive) return;
    _lastElapsed = null;
    _ticker.start();
  }

  void press() {
    _pendingAutoRelease = false;
    _lastDragStamp = DateTime.now();
    _pressTarget = 1.0;
    _scaleXTarget = pressedScaleX;
    _scaleYTarget = pressedScaleY;
    _ensureTicking();
  }

  void release() {
    _pendingAutoRelease = false;
    _lastDragStamp = null;
    _pressTarget = 0.0;
    _scaleXTarget = 1.0;
    _scaleYTarget = 1.0;
    _dragVelTarget = 0.0;
    _ensureTicking();
  }

  /// Tracks finger position 1:1 immediately with smooth velocity squash/stretch.
  void dragTo(double nextValue) {
    final clamped = nextValue.clamp(minValue, maxValue);
    final now = DateTime.now();
    final dtMs = _lastDragStamp == null
        ? 16
        : now.difference(_lastDragStamp!).inMilliseconds.clamp(4, 60);
    _lastDragStamp = now;
    final normDelta = (clamped - _value) / span;
    final normVel = (normDelta / (dtMs / 1000.0)).clamp(-36.0, 36.0);
    _value = clamped;
    _valueTarget = clamped;
    _valueVel = 0.0;
    _dragVelTarget = normVel;
    _ensureTicking();
    if (!_disposed) notifyListeners();
  }

  /// Syncs value instantly without popping the droplet.
  void jumpTo(double nextValue, {bool notify = true}) {
    final clamped = nextValue.clamp(minValue, maxValue);
    if ((_value - clamped).abs() < 1e-6 &&
        (_valueTarget - clamped).abs() < 1e-6) {
      return;
    }
    _value = clamped;
    _valueTarget = clamped;
    _valueVel = 0.0;
    _pendingAutoRelease = false;
    if (notify && !_disposed) notifyListeners();
  }

  /// Updates [minValue]/[maxValue] and snaps cleanly to [value] in-place so
  /// callers using [SingleTickerProviderStateMixin] never recreate a [Ticker].
  void reconfigureBounds({
    required double minValue,
    required double maxValue,
    required double value,
  }) {
    _minValue = minValue;
    _maxValue = maxValue;
    final clamped = value.clamp(minValue, maxValue);
    _value = clamped;
    _valueTarget = clamped;
    _valueVel = 0.0;
    _press = 0.0;
    _pressTarget = 0.0;
    _pressVel = 0.0;
    _scaleX = 1.0;
    _scaleXTarget = 1.0;
    _scaleXVel = 0.0;
    _scaleY = 1.0;
    _scaleYTarget = 1.0;
    _scaleYVel = 0.0;
    _dragVel = 0.0;
    _dragVelTarget = 0.0;
    _pendingAutoRelease = false;
    _lastDragStamp = null;
    if (_ticker.isActive) _ticker.stop();
  }

  /// Full tap/external transition: pops into crystal droplet, glides across
  /// with spring + velocity stretch, and releases smoothly on arrival.
  void animateToValue(double nextValue, {bool withDroplet = true}) {
    final clamped = nextValue.clamp(minValue, maxValue);
    final normJump = ((clamped - _value) / span).abs();
    _valueTarget = clamped;
    if (withDroplet) {
      press();
      _pendingAutoRelease = true;
      if (normJump > 0.05) {
        _dragVel = (normJump * 16.0).clamp(4.0, 20.0);
        _dragVelTarget = 0.0;
      }
      if ((_value - clamped).abs() <= span * 0.025) {
        release();
      }
    } else {
      release();
    }
    _ensureTicking();
  }

  void _onTick(Duration elapsed) {
    if (_disposed) return;
    final prev = _lastElapsed;
    _lastElapsed = elapsed;
    if (prev == null) return;

    final rawDt = (elapsed - prev).inMicroseconds / 1e6;
    if (rawDt <= 0) return;
    final dt = rawDt.clamp(0.001, 0.032);
    final steps = dt > 0.012 ? 2 : 1;
    final h = dt / steps;

    // Precomputed damping = 2 * ratio * sqrt(stiffness)
    const kVal = 760.0;
    const cVal = 55.136; // ratio 1.0
    const kPress = 880.0;
    const cPress = 59.330; // ratio 1.0
    const kScale = 260.0;
    const cScaleX = 19.349; // ratio 0.60
    const cScaleY = 22.574; // ratio 0.70

    // Semi-implicit Euler substeps (unconditionally stable for h <= 0.016s).
    for (var i = 0; i < steps; i++) {
      _valueVel += (kVal * (_valueTarget - _value) - cVal * _valueVel) * h;
      _value += _valueVel * h;

      _pressVel += (kPress * (_pressTarget - _press) - cPress * _pressVel) * h;
      _press += _pressVel * h;

      _scaleXVel +=
          (kScale * (_scaleXTarget - _scaleX) - cScaleX * _scaleXVel) * h;
      _scaleX += _scaleXVel * h;

      _scaleYVel +=
          (kScale * (_scaleYTarget - _scaleY) - cScaleY * _scaleYVel) * h;
      _scaleY += _scaleYVel * h;
    }

    // Exponential velocity decay / smoothing (zero oscillation).
    final velAlpha = 1.0 - math.exp(-16.0 * dt);
    _dragVel += (_dragVelTarget - _dragVel) * velAlpha;
    _dragVelTarget *= math.exp(-10.0 * dt);

    if (_pendingAutoRelease && (_value - _valueTarget).abs() <= span * 0.055) {
      _pendingAutoRelease = false;
      _pressTarget = 0.0;
      _scaleXTarget = 1.0;
      _scaleYTarget = 1.0;
      _dragVelTarget = 0.0;
    }

    final valTol = span * 0.0015;
    final settled =
        (_value - _valueTarget).abs() <= valTol &&
        _valueVel.abs() <= valTol * 12 &&
        (_press - _pressTarget).abs() <= 0.003 &&
        _pressVel.abs() <= 0.03 &&
        (_scaleX - _scaleXTarget).abs() <= 0.003 &&
        _scaleXVel.abs() <= 0.03 &&
        (_scaleY - _scaleYTarget).abs() <= 0.003 &&
        _scaleYVel.abs() <= 0.03 &&
        _dragVel.abs() <= 0.08;

    if (settled) {
      _value = _valueTarget;
      _valueVel = 0.0;
      _press = _pressTarget;
      _pressVel = 0.0;
      _scaleX = _scaleXTarget;
      _scaleXVel = 0.0;
      _scaleY = _scaleYTarget;
      _scaleYVel = 0.0;
      _dragVel = 0.0;
      _dragVelTarget = 0.0;
      _ticker.stop();
    }

    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker.dispose();
    super.dispose();
  }
}

/// Crystal-clear magnifying water-droplet capsule lens ported from
/// Kyant0/AndroidLiquidGlass (`LiquidToggle` / `LiquidSlider` / `LiquidBottomTabs`).
///
/// Performance-critical design for locked 60–120fps on mobile Impeller:
/// - At rest (`pressProgress <= 0.01`): zero `BackdropFilter`, zero `Transform`,
///   zero `CustomPaint` (pure lightweight `DecoratedBox` pill).
/// - Active (`pressProgress > 0.01`): single-pass GPU `LiquidGlassBackdrop`
///   (`blurRadius: 0`, high-curvature meniscus refraction + 7-band dispersion)
///   plus zero-`MaskFilter.blur` Fresnel rim & interior depth sheen.
class LiquidDropletLens extends StatelessWidget {
  const LiquidDropletLens({
    super.key,
    required this.width,
    required this.height,
    required this.pressProgress,
    required this.scaleX,
    required this.scaleY,
    required this.repaint,
    this.refractionHeight = 7.5,
    this.refractionAmount = 15.0,
    this.depthEffect = 1.0,
    this.chromaticAberration = 1.25,
    this.restColor = Colors.white,
    this.overlayOnly = false,
  });

  final double width;
  final double height;
  final double pressProgress;
  final double scaleX;
  final double scaleY;
  final Listenable repaint;
  final double refractionHeight;
  final double refractionAmount;
  final double depthEffect;
  final double chromaticAberration;
  final Color restColor;
  final bool overlayOnly;

  @override
  Widget build(BuildContext context) {
    final p = pressProgress.clamp(0.0, 1.0);
    if (overlayOnly && p <= 0.01) {
      return SizedBox(width: width, height: height);
    }

    final surfaces = DshSurfaces.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    // Fast path at rest: zero shader, zero Transform, zero CustomPaint.
    if (p <= 0.01 &&
        (scaleX - 1.0).abs() <= 0.005 &&
        (scaleY - 1.0).abs() <= 0.005) {
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: restColor,
          shape: const StadiumBorder(),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.30 : 0.14),
              blurRadius: 5,
              offset: const Offset(0, 1.5),
            ),
          ],
        ),
        child: SizedBox(width: width, height: height),
      );
    }

    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final shaderSuspended = LiquidGlassMotionScope.isShaderSuspendedOf(context);
    final canRunShader =
        p > 0.01 &&
        surfaces.isLiquidGlass &&
        surfaces.blurEnabled &&
        !highContrast &&
        !shaderSuspended &&
        LiquidGlassShader.isSupported;

    if (canRunShader && LiquidGlassShader.program == null) {
      unawaited(LiquidGlassShader.precache());
    }

    final intensity = surfaces.liquidIntensity;
    final restAlpha = overlayOnly ? 0.0 : (1.0 - p).clamp(0.0, 1.0);
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;

    Widget dropletBody;
    if (canRunShader) {
      final program = LiquidGlassShader.program;
      if (program != null) {
        final optics = LiquidGlassOptics(
          refractionHeight: math.max(1.0, refractionHeight * p),
          refractionAmount: refractionAmount * p,
          depthEffect: depthEffect,
          chromaticAberration: chromaticAberration * p,
          blurRadius: 0.0,
          vibrancyBrightness: (dark ? 0.025 : 0.012) * p,
          causticStrength: (dark ? 0.28 : 0.22) * p,
        );
        final tint = overlayOnly
            ? Colors.white.withValues(alpha: (dark ? 0.05 : 0.03) * p)
            : restColor.withValues(alpha: restColor.a * restAlpha);
        dropletBody = ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          child: LiquidGlassBackdrop(
            program: program,
            enabled: true,
            optics: optics,
            saturation: 1.0 + 0.16 * p,
            tint: tint,
            circle: false,
            stadium: true,
            borderRadius: const BorderRadius.all(Radius.circular(999)),
            textDirection: textDirection,
            strength: intensity,
            dispersionEnabled: surfaces.liquidDispersion,
            trackScroll: false,
            repaint: repaint,
            child: CustomPaint(
              foregroundPainter: _DropletGlassRimPainter(
                pressProgress: p,
                dark: dark,
                dispersion: surfaces.liquidDispersion,
                intensity: intensity,
              ),
              child: SizedBox(width: width, height: height),
            ),
          ),
        );
      } else {
        dropletBody = _fallbackDroplet(
          p: p,
          dark: dark,
          restAlpha: restAlpha,
          dispersion: surfaces.liquidDispersion,
          intensity: intensity,
        );
      }
    } else if (p <= 0.01) {
      dropletBody = DecoratedBox(
        decoration: ShapeDecoration(
          color: restColor,
          shape: const StadiumBorder(),
        ),
        child: SizedBox(width: width, height: height),
      );
    } else {
      dropletBody = _fallbackDroplet(
        p: p,
        dark: dark,
        restAlpha: restAlpha,
        dispersion: surfaces.liquidDispersion,
        intensity: intensity,
      );
    }

    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.diagonal3Values(scaleX, scaleY, 1.0),
      child: dropletBody,
    );
  }

  Widget _fallbackDroplet({
    required double p,
    required bool dark,
    required double restAlpha,
    required bool dispersion,
    required double intensity,
  }) {
    final fillColor = overlayOnly
        ? Colors.white.withValues(alpha: (dark ? 0.14 : 0.22) * p)
        : restColor.withValues(
            alpha: (restAlpha + (1.0 - restAlpha) * (dark ? 0.18 : 0.26))
                .clamp(0.0, 1.0),
          );
    return ClipRRect(
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      child: CustomPaint(
        foregroundPainter: _DropletGlassRimPainter(
          pressProgress: p,
          dark: dark,
          dispersion: dispersion,
          intensity: intensity,
        ),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: fillColor,
            shape: const StadiumBorder(),
          ),
          child: SizedBox(width: width, height: height),
        ),
      ),
    );
  }
}

/// Pure gradient-based Fresnel rim & interior glass bevel sheen (zero MaskFilter.blur
/// offscreen passes so Impeller stays locked at 60–120fps during rapid drags).
class _DropletGlassRimPainter extends CustomPainter {
  const _DropletGlassRimPainter({
    required this.pressProgress,
    required this.dark,
    required this.dispersion,
    required this.intensity,
  });

  final double pressProgress;
  final bool dark;
  final bool dispersion;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || pressProgress <= 0.005) return;
    final p = pressProgress.clamp(0.0, 1.0);
    final gain = (p * intensity).clamp(0.0, 1.4);
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.shortestSide * 0.5),
    );
    final innerStrokeRRect = rrect.deflate(0.6);

    // 1. Interior dome sheen + bottom glass thickness bevel (no MaskFilter.blur).
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: (dark ? 0.24 : 0.34) * p),
            Colors.transparent,
            Colors.black.withValues(alpha: (dark ? 0.22 : 0.09) * p),
          ],
          stops: const [0.0, 0.42, 1.0],
        ).createShader(rect),
    );
    canvas.restore();

    // 2. Soft dark outer depth contour (replaces expensive MaskFilter exterior blur).
    canvas.drawRRect(
      rrect.deflate(0.25),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Colors.black.withValues(alpha: (dark ? 0.26 : 0.12) * p),
    );

    // 3. Ambient Fresnel rim highlight (top-left + bottom-right dual lobe).
    canvas.drawRRect(
      innerStrokeRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: (0.90 * gain).clamp(0.0, 0.96)),
            Colors.white.withValues(alpha: (0.12 * gain).clamp(0.0, 0.30)),
            Colors.white.withValues(alpha: (0.62 * gain).clamp(0.0, 0.80)),
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(rect),
    );

    // 4. Delicate opposing prismatic rim shimmer when dispersion is enabled.
    if (dispersion) {
      canvas.drawRRect(
        innerStrokeRRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [
              const Color(0xFF7ADFFF)
                  .withValues(alpha: (0.34 * gain).clamp(0.0, 0.55)),
              Colors.transparent,
              Colors.transparent,
              const Color(0xFFFFD479)
                  .withValues(alpha: (0.28 * gain).clamp(0.0, 0.48)),
            ],
            stops: const [0.0, 0.32, 0.68, 1.0],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_DropletGlassRimPainter old) =>
      (old.pressProgress - pressProgress).abs() > 0.008 ||
      old.dark != dark ||
      old.dispersion != dispersion ||
      old.intensity != intensity;
}

/// Interactive Liquid Glass switch ported from Kyant0/AndroidLiquidGlass (`LiquidToggle.kt`):
/// - Supports both **tap-to-toggle** and **1:1 horizontal sliding drag**
/// - Isolated in a [RepaintBoundary] so sliding never dirties surrounding rows.
/// - Automatically falls back to `Switch.adaptive` outside Liquid Glass material mode.
class LiquidToggle extends StatefulWidget {
  const LiquidToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;

  static const trackWidth = 60.0;
  static const trackHeight = 28.0;
  static const thumbWidth = 36.0;
  static const thumbHeight = 24.0;
  static const thumbPadding = 2.0;
  static const dragTravel = trackWidth - thumbWidth - thumbPadding * 2; // 20.0

  @override
  State<LiquidToggle> createState() => _LiquidToggleState();
}

class _LiquidToggleState extends State<LiquidToggle>
    with SingleTickerProviderStateMixin {
  late final LiquidDragPhysics _physics;
  bool _isDragging = false;
  bool _didMoveDuringDrag = false;
  double _dragFraction = 0.0;
  bool _lastHalf = false;

  @override
  void initState() {
    super.initState();
    _dragFraction = widget.value ? 1.0 : 0.0;
    _lastHalf = widget.value;
    _physics = LiquidDragPhysics(
      vsync: this,
      initialValue: _dragFraction,
      minValue: 0.0,
      maxValue: 1.0,
      pressedScaleX: 1.46,
      pressedScaleY: 1.46,
      velocityDivisor: 34.0,
    );
  }

  bool _reconcileScheduled = false;

  @override
  void didUpdateWidget(LiquidToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isDragging) {
      final target = widget.value ? 1.0 : 0.0;
      _dragFraction = target;
      _lastHalf = widget.value;
      if ((_physics.targetValue - target).abs() > 1e-4) {
        _physics.animateToValue(
          target,
          withDroplet:
              oldWidget.value != widget.value && !AppMotion.reduced(context),
        );
      }
    }
  }

  void _scheduleControlledReconcile() {
    if (_reconcileScheduled) return;
    _reconcileScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reconcileScheduled = false;
      if (!mounted || _isDragging) return;
      final target = widget.value ? 1.0 : 0.0;
      if ((_physics.targetValue - target).abs() > 1e-4) {
        _dragFraction = target;
        _lastHalf = widget.value;
        _physics.animateToValue(target, withDroplet: false);
      }
    });
  }

  @override
  void dispose() {
    _physics.dispose();
    super.dispose();
  }

  void _emitToggle(bool next) {
    final cb = widget.onChanged;
    if (cb == null) return;
    if (next != widget.value) {
      if (!AppMotion.reduced(context)) {
        HapticFeedback.selectionClick();
      }
      cb(next);
      _scheduleControlledReconcile();
    }
  }

  void _handleTapDown(TapDownDetails _) {
    if (widget.onChanged == null) return;
    _physics.press();
  }

  void _handleTapCancel() {
    if (!_isDragging) {
      _physics.release();
    }
  }

  void _handleTap() {
    if (widget.onChanged == null) return;
    final next = !widget.value;
    _dragFraction = next ? 1.0 : 0.0;
    _lastHalf = next;
    _physics.animateToValue(
      _dragFraction,
      withDroplet: !AppMotion.reduced(context),
    );
    _emitToggle(next);
  }

  void _handleDragStart(DragStartDetails _) {
    if (widget.onChanged == null) return;
    _isDragging = true;
    _didMoveDuringDrag = false;
    _dragFraction = _physics.value;
    _lastHalf = _dragFraction >= 0.5;
    _physics.press();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!_isDragging || widget.onChanged == null) return;
    final dx = details.delta.dx;
    if (dx.abs() > 0.25) _didMoveDuringDrag = true;
    final isRtl = Directionality.maybeOf(context) == TextDirection.rtl;
    final delta = (isRtl ? -dx : dx) / LiquidToggle.dragTravel;
    _dragFraction = (_dragFraction + delta).clamp(0.0, 1.0);
    final half = _dragFraction >= 0.5;
    if (half != _lastHalf) {
      _lastHalf = half;
      if (!AppMotion.reduced(context)) {
        HapticFeedback.selectionClick();
      }
    }
    _physics.dragTo(_dragFraction);
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    final vx = details.primaryVelocity ?? 0.0;
    final isRtl = Directionality.maybeOf(context) == TextDirection.rtl;
    final signedVx = isRtl ? -vx : vx;
    final bool next;
    if (!_didMoveDuringDrag) {
      next = !widget.value;
    } else if (signedVx.abs() > 260) {
      next = signedVx > 0;
    } else {
      next = _dragFraction >= 0.5;
    }
    _dragFraction = next ? 1.0 : 0.0;
    _lastHalf = next;
    _physics.animateToValue(
      _dragFraction,
      withDroplet: !AppMotion.reduced(context),
    );
    _emitToggle(next);
  }

  void _handleDragCancel() {
    if (!_isDragging) return;
    _isDragging = false;
    _dragFraction = widget.value ? 1.0 : 0.0;
    _physics.animateToValue(_dragFraction, withDroplet: false);
    _physics.release();
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    if (!surfaces.isLiquidGlass) {
      return Switch.adaptive(value: widget.value, onChanged: widget.onChanged);
    }

    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final activeTrack = widget.activeColor ?? theme.colorScheme.primary;
    final inactiveTrack = dark
        ? const Color(0xFF787880).withValues(alpha: 0.36)
        : const Color(0xFF787880).withValues(alpha: 0.22);
    final isRtl = Directionality.maybeOf(context) == TextDirection.rtl;

    return RepaintBoundary(
      child: Semantics(
        toggled: widget.value,
        enabled: enabled,
        onTap: enabled ? _handleTap : null,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: enabled ? _handleTapDown : null,
            onTapUp: enabled ? (_) {} : null,
            onTapCancel: enabled ? _handleTapCancel : null,
            onTap: enabled ? _handleTap : null,
            onHorizontalDragStart: enabled ? _handleDragStart : null,
            onHorizontalDragUpdate: enabled ? _handleDragUpdate : null,
            onHorizontalDragEnd: enabled ? _handleDragEnd : null,
            onHorizontalDragCancel: enabled ? _handleDragCancel : null,
            child: SizedBox(
              width: LiquidToggle.trackWidth,
              height: 36,
              child: Center(
                child: AnimatedBuilder(
                  animation: _physics,
                  builder: (context, _) {
                    final frac = _physics.value;
                    final trackColor = Color.lerp(
                      inactiveTrack,
                      activeTrack,
                      frac,
                    )!;
                    final offsetX = ui.lerpDouble(
                      LiquidToggle.thumbPadding,
                      LiquidToggle.thumbPadding + LiquidToggle.dragTravel,
                      isRtl ? 1.0 - frac : frac,
                    )!;
                    return SizedBox(
                      width: LiquidToggle.trackWidth,
                      height: LiquidToggle.trackHeight,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.centerLeft,
                        children: [
                          DecoratedBox(
                            decoration: ShapeDecoration(
                              color: trackColor,
                              shape: StadiumBorder(
                                side: BorderSide(
                                  color: dark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : Colors.black.withValues(alpha: 0.05),
                                  width: 0.5,
                                ),
                              ),
                            ),
                            child: const SizedBox(
                              width: LiquidToggle.trackWidth,
                              height: LiquidToggle.trackHeight,
                            ),
                          ),
                          Positioned(
                            left: offsetX,
                            top: (LiquidToggle.trackHeight -
                                    LiquidToggle.thumbHeight) /
                                2,
                            child: LiquidDropletLens(
                              width: LiquidToggle.thumbWidth,
                              height: LiquidToggle.thumbHeight,
                              pressProgress: _physics.pressProgress,
                              scaleX: _physics.effectiveScaleX,
                              scaleY: _physics.effectiveScaleY,
                              repaint: _physics,
                              refractionHeight: 7.5,
                              refractionAmount: 15.0,
                              depthEffect: 1.0,
                              chromaticAberration: 1.25,
                              restColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive Liquid Glass slider ported from Kyant0/AndroidLiquidGlass (`LiquidSlider.kt`):
/// - Pressing, dragging, or tapping the track pops the `38×24dp` capsule thumb to
///   `1.44×` and morphs it into a crystal-clear refracting water droplet with 7-band
///   chromatic dispersion and 1:1 finger tracking.
/// - Isolated in a [RepaintBoundary] and supports [onChangeEnd] to defer heavy persistence.
/// - Automatically falls back to `Slider.adaptive` outside Liquid Glass material mode.
class LiquidSlider extends StatefulWidget {
  const LiquidSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.activeColor,
  }) : assert(max > min);

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final Color? activeColor;

  static const thumbWidth = 38.0;
  static const thumbHeight = 24.0;
  static const trackHeight = 6.0;

  @override
  State<LiquidSlider> createState() => _LiquidSliderState();
}

class _LiquidSliderState extends State<LiquidSlider>
    with SingleTickerProviderStateMixin {
  late LiquidDragPhysics _physics;
  bool _isDragging = false;
  int? _lastDivisionIndex;
  double _lastReportedValue = 0.0;

  double _quantize(double raw) {
    final clamped = raw.clamp(widget.min, widget.max);
    final divs = widget.divisions;
    if (divs == null || divs <= 0) return clamped;
    final step = (widget.max - widget.min) / divs;
    final idx = ((clamped - widget.min) / step).round().clamp(0, divs);
    return (widget.min + idx * step).clamp(widget.min, widget.max);
  }

  int? _divisionIndex(double val) {
    final divs = widget.divisions;
    if (divs == null || divs <= 0) return null;
    final step = (widget.max - widget.min) / divs;
    return ((val - widget.min) / step).round().clamp(0, divs);
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.value.clamp(widget.min, widget.max);
    _lastReportedValue = initial;
    _lastDivisionIndex = _divisionIndex(initial);
    _physics = _buildPhysics(initial);
  }

  LiquidDragPhysics _buildPhysics(double initial) => LiquidDragPhysics(
    vsync: this,
    initialValue: initial,
    minValue: widget.min,
    maxValue: widget.max,
    pressedScaleX: 1.44,
    pressedScaleY: 1.44,
    velocityDivisor: 14.0,
  );

  @override
  void didUpdateWidget(LiquidSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.min != widget.min || oldWidget.max != widget.max) {
      final next = widget.value.clamp(widget.min, widget.max);
      _lastReportedValue = next;
      _physics.reconfigureBounds(
        minValue: widget.min,
        maxValue: widget.max,
        value: next,
      );
      return;
    }
    if (!_isDragging && (oldWidget.value - widget.value).abs() > 1e-6) {
      final clamped = widget.value.clamp(widget.min, widget.max);
      _lastReportedValue = clamped;
      if ((_physics.targetValue - clamped).abs() > 1e-4) {
        _physics.jumpTo(clamped, notify: false);
      }
    }
  }

  @override
  void dispose() {
    _physics.dispose();
    super.dispose();
  }

  double _valueFromLocalX(double localX, double trackWidth, bool isRtl) {
    final frac = (localX / math.max(trackWidth, 1.0)).clamp(0.0, 1.0);
    final normalized = isRtl ? 1.0 - frac : frac;
    return widget.min + normalized * (widget.max - widget.min);
  }

  void _notifyValue(double next, {bool tickDivisions = true}) {
    final cb = widget.onChanged;
    if (cb == null) return;
    final snapped = _quantize(next);
    if (tickDivisions && widget.divisions != null) {
      final idx = _divisionIndex(snapped);
      if (idx != _lastDivisionIndex) {
        _lastDivisionIndex = idx;
        if (!AppMotion.reduced(context)) {
          HapticFeedback.selectionClick();
        }
      }
    }
    if ((snapped - _lastReportedValue).abs() > 1e-6) {
      _lastReportedValue = snapped;
      cb(snapped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    if (!surfaces.isLiquidGlass) {
      return Slider.adaptive(
        value: widget.value.clamp(widget.min, widget.max),
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        onChanged: widget.onChanged,
        onChangeEnd: widget.onChangeEnd,
      );
    }

    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final enabled = widget.onChanged != null;
    final accent = widget.activeColor ?? theme.colorScheme.primary;
    final trackBg = dark
        ? const Color(0xFF787880).withValues(alpha: 0.36)
        : const Color(0xFF787880).withValues(alpha: 0.22);
    final isRtl = Directionality.maybeOf(context) == TextDirection.rtl;

    return RepaintBoundary(
      child: Semantics(
        slider: true,
        enabled: enabled,
        value: '${(_physics.progress * 100).round()}%',
        increasedValue:
            '${((_physics.progress + 0.1).clamp(0.0, 1.0) * 100).round()}%',
        decreasedValue:
            '${((_physics.progress - 0.1).clamp(0.0, 1.0) * 100).round()}%',
        onIncrease: enabled
            ? () {
                final step = widget.divisions != null
                    ? (widget.max - widget.min) / widget.divisions!
                    : (widget.max - widget.min) * 0.1;
                final next = _quantize(widget.value + step);
                _physics.animateToValue(next);
                _notifyValue(next, tickDivisions: false);
                widget.onChangeEnd?.call(next);
              }
            : null,
        onDecrease: enabled
            ? () {
                final step = widget.divisions != null
                    ? (widget.max - widget.min) / widget.divisions!
                    : (widget.max - widget.min) * 0.1;
                final next = _quantize(widget.value - step);
                _physics.animateToValue(next);
                _notifyValue(next, tickDivisions: false);
                widget.onChangeEnd?.call(next);
              }
            : null,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : 180.0;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: enabled
                      ? (_) {
                          _physics.press();
                        }
                      : null,
                  onTapUp: enabled
                      ? (d) {
                          final target = _quantize(
                            _valueFromLocalX(d.localPosition.dx, width, isRtl),
                          );
                          _physics.animateToValue(
                            target,
                            withDroplet: !AppMotion.reduced(context),
                          );
                          _notifyValue(target);
                          widget.onChangeEnd?.call(target);
                        }
                      : null,
                  onTapCancel: enabled
                      ? () {
                          if (!_isDragging) {
                            _physics.release();
                          }
                        }
                      : null,
                  onHorizontalDragStart: enabled
                      ? (d) {
                          _isDragging = true;
                          _physics.press();
                          final target = _valueFromLocalX(
                            d.localPosition.dx,
                            width,
                            isRtl,
                          );
                          _physics.dragTo(target);
                          _notifyValue(target);
                        }
                      : null,
                  onHorizontalDragUpdate: enabled
                      ? (d) {
                          if (!_isDragging) return;
                          final target = _valueFromLocalX(
                            d.localPosition.dx,
                            width,
                            isRtl,
                          );
                          _physics.dragTo(target);
                          _notifyValue(target);
                        }
                      : null,
                  onHorizontalDragEnd: enabled
                      ? (_) {
                          _isDragging = false;
                          final snapped = _quantize(_physics.value);
                          _physics.animateToValue(snapped, withDroplet: false);
                          _physics.release();
                          widget.onChangeEnd?.call(snapped);
                        }
                      : null,
                  onHorizontalDragCancel: enabled
                      ? () {
                          _isDragging = false;
                          final snapped = _quantize(_physics.value);
                          _physics.animateToValue(snapped, withDroplet: false);
                          _physics.release();
                          widget.onChangeEnd?.call(snapped);
                        }
                      : null,
                  child: SizedBox(
                    height: 44,
                    width: width,
                    child: AnimatedBuilder(
                      animation: _physics,
                      builder: (context, _) {
                        final prog = _physics.progress;
                        final visualProg = isRtl ? 1.0 - prog : prog;
                        final thumbLeft = (visualProg * width -
                                LiquidSlider.thumbWidth * 0.5)
                            .clamp(
                              -LiquidSlider.thumbWidth * 0.12,
                              width - LiquidSlider.thumbWidth * 0.88,
                            );
                        final activeW = (width * prog).clamp(0.0, width);
                        return Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.centerLeft,
                          children: [
                            Positioned(
                              left: 0,
                              right: 0,
                              top: (44 - LiquidSlider.trackHeight) / 2,
                              height: LiquidSlider.trackHeight,
                              child: DecoratedBox(
                                decoration: ShapeDecoration(
                                  color: trackBg,
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ),
                            Positioned(
                              left: isRtl ? width - activeW : 0,
                              width: activeW,
                              top: (44 - LiquidSlider.trackHeight) / 2,
                              height: LiquidSlider.trackHeight,
                              child: DecoratedBox(
                                decoration: ShapeDecoration(
                                  color: accent,
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ),
                            if (widget.divisions != null &&
                                widget.divisions! > 1 &&
                                widget.divisions! <= 24)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _SliderDivisionsPainter(
                                      divisions: widget.divisions!,
                                      progress: prog,
                                      isRtl: isRtl,
                                      activeDotColor: Colors.white.withValues(
                                        alpha: 0.45,
                                      ),
                                      inactiveDotColor: (dark
                                              ? Colors.white
                                              : Colors.black)
                                          .withValues(alpha: 0.14),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              left: thumbLeft,
                              top: (44 - LiquidSlider.thumbHeight) / 2,
                              child: LiquidDropletLens(
                                width: LiquidSlider.thumbWidth,
                                height: LiquidSlider.thumbHeight,
                                pressProgress: _physics.pressProgress,
                                scaleX: _physics.effectiveScaleX,
                                scaleY: _physics.effectiveScaleY,
                                repaint: _physics,
                                refractionHeight: 9.0,
                                refractionAmount: 14.0,
                                depthEffect: 0.95,
                                chromaticAberration: 1.15,
                                restColor: Colors.white,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SliderDivisionsPainter extends CustomPainter {
  const _SliderDivisionsPainter({
    required this.divisions,
    required this.progress,
    required this.isRtl,
    required this.activeDotColor,
    required this.inactiveDotColor,
  });

  final int divisions;
  final double progress;
  final bool isRtl;
  final Color activeDotColor;
  final Color inactiveDotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final activePaint = Paint()..color = activeDotColor;
    final inactivePaint = Paint()..color = inactiveDotColor;
    for (var i = 1; i < divisions; i++) {
      final t = i / divisions;
      final x = (isRtl ? 1.0 - t : t) * size.width;
      final isActive = t <= progress + 1e-4;
      canvas.drawCircle(
        Offset(x, cy),
        1.1,
        isActive ? activePaint : inactivePaint,
      );
    }
  }

  @override
  bool shouldRepaint(_SliderDivisionsPainter old) =>
      old.divisions != divisions ||
      (old.progress - progress).abs() > 0.005 ||
      old.isRtl != isRtl;
}
