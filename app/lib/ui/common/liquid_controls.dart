// Interactive Liquid Glass controls (LiquidToggle, LiquidSlider, LiquidDragPhysics,
// and LiquidDropletLens) adapted from Kyant0/AndroidLiquidGlass (Apache-2.0) —
// see THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// Multi-spring damped drag & press physics ported from Kyant0/AndroidLiquidGlass
/// (`DampedDragAnimation.kt`):
/// - Critically damped position spring (`stiffness: 820, ratio: 1.0`)
/// - Fast press-progress spring (`0..1`) controlling solid ↔ crystal glass morph
/// - Slightly underdamped X/Y scale springs (`ratio: 0.60 / 0.70`) for juicy pop
/// - Velocity-coupled squash-and-stretch along the drag axis
class LiquidDragPhysics {
  LiquidDragPhysics({
    required TickerProvider vsync,
    required double initialValue,
    this.minValue = 0.0,
    this.maxValue = 1.0,
    this.pressedScaleX = 1.48,
    this.pressedScaleY = 1.48,
    this.velocityDivisor = 28.0,
  }) : _targetValue = initialValue.clamp(minValue, maxValue),
       valueCtrl = AnimationController.unbounded(
         vsync: vsync,
         value: initialValue.clamp(minValue, maxValue),
       ),
       pressCtrl = AnimationController.unbounded(vsync: vsync, value: 0.0),
       scaleXCtrl = AnimationController.unbounded(vsync: vsync, value: 1.0),
       scaleYCtrl = AnimationController.unbounded(vsync: vsync, value: 1.0),
       velocityCtrl = AnimationController.unbounded(vsync: vsync, value: 0.0) {
    listenable = Listenable.merge([
      valueCtrl,
      pressCtrl,
      scaleXCtrl,
      scaleYCtrl,
      velocityCtrl,
    ]);
    valueCtrl.addListener(_checkAutoRelease);
  }

  final double minValue;
  final double maxValue;
  final double pressedScaleX;
  final double pressedScaleY;
  final double velocityDivisor;

  final AnimationController valueCtrl;
  final AnimationController pressCtrl;
  final AnimationController scaleXCtrl;
  final AnimationController scaleYCtrl;
  final AnimationController velocityCtrl;

  late final Listenable listenable;

  double _targetValue;
  bool _pendingAutoRelease = false;
  DateTime? _lastDragStamp;

  double get value => valueCtrl.value.clamp(minValue, maxValue);
  double get targetValue => _targetValue;
  double get span => math.max(maxValue - minValue, 1e-6);
  double get progress => ((value - minValue) / span).clamp(0.0, 1.0);
  double get pressProgress => pressCtrl.value.clamp(0.0, 1.0);

  double get effectiveScaleX {
    final v = (velocityCtrl.value.abs() / velocityDivisor).clamp(0.0, 1.0);
    final stretch = 1.0 - (v * 0.75).clamp(0.0, 0.22);
    return (scaleXCtrl.value / stretch).clamp(0.75, pressedScaleX * 1.32);
  }

  double get effectiveScaleY {
    final v = (velocityCtrl.value.abs() / velocityDivisor).clamp(0.0, 1.0);
    final squash = 1.0 - (v * 0.28).clamp(0.0, 0.16);
    return (scaleYCtrl.value * squash).clamp(0.72, pressedScaleY * 1.18);
  }

  static final _valueSpring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 780.0,
    ratio: 1.0,
  );
  static final _pressSpring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 880.0,
    ratio: 1.0,
  );
  static final _scaleXSpring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 260.0,
    ratio: 0.60,
  );
  static final _scaleYSpring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 260.0,
    ratio: 0.70,
  );
  static final _velocitySpring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 260.0,
    ratio: 0.58,
  );

  void press() {
    _pendingAutoRelease = false;
    _lastDragStamp = DateTime.now();
    _springTo(pressCtrl, 1.0, _pressSpring, tolerance: 0.002);
    _springTo(scaleXCtrl, pressedScaleX, _scaleXSpring, tolerance: 0.002);
    _springTo(scaleYCtrl, pressedScaleY, _scaleYSpring, tolerance: 0.002);
  }

  void release() {
    _pendingAutoRelease = false;
    _lastDragStamp = null;
    _springTo(pressCtrl, 0.0, _pressSpring, tolerance: 0.002);
    _springTo(scaleXCtrl, 1.0, _scaleXSpring, tolerance: 0.002);
    _springTo(scaleYCtrl, 1.0, _scaleYSpring, tolerance: 0.002);
    if (velocityCtrl.value.abs() > 0.01) {
      _springTo(velocityCtrl, 0.0, _velocitySpring, tolerance: 0.02);
    }
  }

  /// Smoothly follows finger movement with velocity-coupled liquid squash/stretch.
  void dragTo(double nextValue) {
    final clamped = nextValue.clamp(minValue, maxValue);
    final now = DateTime.now();
    final dtMs = _lastDragStamp == null
        ? 16
        : now.difference(_lastDragStamp!).inMilliseconds.clamp(4, 80);
    _lastDragStamp = now;
    final normDelta = (clamped - _targetValue) / span;
    final normVel = normDelta / (dtMs / 1000.0);
    _targetValue = clamped;
    _springTo(valueCtrl, clamped, _valueSpring, tolerance: span * 0.0005);
    _springTo(
      velocityCtrl,
      normVel.clamp(-40.0, 40.0),
      _velocitySpring,
      tolerance: 0.05,
    );
  }

  /// Snaps value without popping the droplet (e.g. external slider sync during idle).
  void jumpTo(double nextValue) {
    final clamped = nextValue.clamp(minValue, maxValue);
    _targetValue = clamped;
    _pendingAutoRelease = false;
    valueCtrl.value = clamped;
  }

  /// Full tap/external transition: pops into crystal droplet, glides across
  /// with spring + velocity stretch, and releases smoothly on arrival.
  void animateToValue(double nextValue, {bool withDroplet = true}) {
    final clamped = nextValue.clamp(minValue, maxValue);
    final normJump = ((clamped - value) / span).abs();
    _targetValue = clamped;
    if (withDroplet) {
      press();
      _pendingAutoRelease = true;
      if (normJump > 0.05) {
        final impulse = (normJump * 18.0).clamp(4.0, 22.0);
        _springTo(velocityCtrl, impulse, _velocitySpring, tolerance: 0.05);
      }
    }
    _springTo(valueCtrl, clamped, _valueSpring, tolerance: span * 0.0005);
    if (withDroplet && (value - clamped).abs() <= span * 0.025) {
      release();
    }
  }

  void _checkAutoRelease() {
    if (!_pendingAutoRelease) return;
    if ((valueCtrl.value - _targetValue).abs() <= span * 0.055) {
      _pendingAutoRelease = false;
      release();
    }
  }

  void _springTo(
    AnimationController ctrl,
    double target,
    SpringDescription spring, {
    double tolerance = 0.001,
  }) {
    final sim = SpringSimulation(
      spring,
      ctrl.value,
      target,
      ctrl.velocity,
      tolerance: Tolerance(distance: tolerance, velocity: tolerance * 4),
    );
    unawaited(ctrl.animateWith(sim));
  }

  void dispose() {
    valueCtrl.removeListener(_checkAutoRelease);
    valueCtrl.dispose();
    pressCtrl.dispose();
    scaleXCtrl.dispose();
    scaleYCtrl.dispose();
    velocityCtrl.dispose();
  }
}

/// Crystal-clear magnifying water-droplet capsule lens ported from
/// Kyant0/AndroidLiquidGlass (`LiquidToggle` / `LiquidSlider` / `LiquidBottomTabs`).
///
/// - At rest (`pressProgress <= 0.01`): renders a zero-shader lightweight pill
///   (or completely transparent when [overlayOnly] is true).
/// - During press / drag / slide (`pressProgress > 0.01`): activates live GPU
///   `LiquidGlassBackdrop` (`blurRadius: 0`, high curvature meniscus refraction,
///   spherical dome depth, and pure 7-band prismatic chromatic dispersion),
///   smoothly dissolving the solid white rest fill into clear refracting glass.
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
      dropletBody = ValueListenableBuilder<ui.FragmentProgram?>(
        valueListenable: LiquidGlassShader.programListenable,
        builder: (context, program, _) {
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
                ? Colors.white.withValues(alpha: (dark ? 0.06 : 0.04) * p)
                : restColor.withValues(alpha: restColor.a * restAlpha);
            return ClipRRect(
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
          }
          return _fallbackDroplet(
            p: p,
            dark: dark,
            restAlpha: restAlpha,
            dispersion: surfaces.liquidDispersion,
            intensity: intensity,
          );
        },
      );
    } else if (p <= 0.01) {
      // Zero-shader resting capsule pill.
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

    final shadowAlpha = dark
        ? ui.lerpDouble(0.32, 0.42, p)!
        : ui.lerpDouble(0.14, 0.18, p)!;
    final shadowBlur = ui.lerpDouble(5.0, 10.0, p)!;
    final shadowY = ui.lerpDouble(1.5, 3.0, p)!;

    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.diagonal3Values(scaleX, scaleY, 1.0),
      child: CustomPaint(
        painter: _DropletExteriorShadowPainter(
          color: Colors.black.withValues(alpha: shadowAlpha),
          blurRadius: shadowBlur,
          offset: Offset(0, shadowY),
        ),
        child: dropletBody,
      ),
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

    // 1. Subtle interior thickness shadow along bottom/outer rim (Kyant InnerShadow).
    canvas.save();
    canvas.clipRRect(rrect);
    final innerShadowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2)
      ..color = Colors.black.withValues(alpha: (dark ? 0.26 : 0.11) * p);
    canvas.drawRRect(rrect.inflate(0.8), innerShadowPaint);

    // Top dome specular sheen.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: (dark ? 0.24 : 0.34) * p),
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: (dark ? 0.12 : 0.16) * p),
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(rect),
    );
    canvas.restore();

    // 2. Ambient Fresnel rim highlight (top-left + bottom-right dual lobe).
    canvas.drawRRect(
      innerStrokeRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: (0.88 * gain).clamp(0.0, 0.96)),
            Colors.white.withValues(alpha: (0.12 * gain).clamp(0.0, 0.30)),
            Colors.white.withValues(alpha: (0.62 * gain).clamp(0.0, 0.80)),
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(rect),
    );

    // 3. Delicate opposing prismatic edge shimmer when dispersion is enabled.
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
      old.pressProgress != pressProgress ||
      old.dark != dark ||
      old.dispersion != dispersion ||
      old.intensity != intensity;
}

class _DropletExteriorShadowPainter extends CustomPainter {
  const _DropletExteriorShadowPainter({
    required this.color,
    required this.blurRadius,
    required this.offset,
  });

  final Color color;
  final double blurRadius;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || color.a <= 0.001) return;
    final rect = Offset.zero & size;
    final r = Radius.circular(size.shortestSide * 0.5);
    final outer = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(blurRadius * 2.5 + offset.distance + 2))
      ..addRRect(RRect.fromRectAndRadius(rect, r));
    canvas.save();
    canvas.clipPath(outer);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.shift(offset), r),
      Paint()
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurRadius),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DropletExteriorShadowPainter old) =>
      old.color != color ||
      old.blurRadius != blurRadius ||
      old.offset != offset;
}

/// Interactive Liquid Glass switch ported from Kyant0/AndroidLiquidGlass (`LiquidToggle.kt`):
/// - Supports both **tap-to-toggle** and **horizontal sliding drag**
/// - Pressing, sliding, or tapping expands the solid white capsule thumb (`36×24dp`)
///   to `1.48×` and turns it into a crystal-clear magnifying liquid glass droplet with
///   live SDF lens refraction, 7-band prismatic chromatic dispersion, and velocity
///   squash-and-stretch physics over the colored track.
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
    with TickerProviderStateMixin {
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
      pressedScaleX: 1.48,
      pressedScaleY: 1.48,
      velocityDivisor: 34.0,
    );
  }

  @override
  void didUpdateWidget(LiquidToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_isDragging) {
      final target = widget.value ? 1.0 : 0.0;
      _dragFraction = target;
      _lastHalf = widget.value;
      if ((_physics.targetValue - target).abs() > 1e-4) {
        _physics.animateToValue(target, withDroplet: !AppMotion.reduced(context));
      }
    }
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

    return Semantics(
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
                animation: _physics.listenable,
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
                        // Capsule track with subtle interior depth edge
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
                        // Magnifying crystal liquid glass droplet thumb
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
                            repaint: _physics.listenable,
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
    );
  }
}

/// Interactive Liquid Glass slider ported from Kyant0/AndroidLiquidGlass (`LiquidSlider.kt`):
/// - Pressing, dragging, or tapping the track pops the `38×24dp` capsule thumb to
///   `1.45×` and morphs it into a crystal-clear refracting water droplet with 7-band
///   chromatic dispersion and velocity squash-and-stretch.
/// - Automatically falls back to `Slider.adaptive` outside Liquid Glass material mode.
class LiquidSlider extends StatefulWidget {
  const LiquidSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.activeColor,
  }) : assert(max > min);

  final double value;
  final ValueChanged<double>? onChanged;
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
    with TickerProviderStateMixin {
  late LiquidDragPhysics _physics;
  bool _isDragging = false;
  int? _lastDivisionIndex;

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
    _lastDivisionIndex = _divisionIndex(initial);
    _physics = _buildPhysics(initial);
  }

  LiquidDragPhysics _buildPhysics(double initial) => LiquidDragPhysics(
    vsync: this,
    initialValue: initial,
    minValue: widget.min,
    maxValue: widget.max,
    pressedScaleX: 1.45,
    pressedScaleY: 1.45,
    velocityDivisor: 14.0,
  );

  @override
  void didUpdateWidget(LiquidSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.min != widget.min || oldWidget.max != widget.max) {
      _physics.dispose();
      _physics = _buildPhysics(widget.value.clamp(widget.min, widget.max));
      return;
    }
    if (!_isDragging && (oldWidget.value - widget.value).abs() > 1e-6) {
      final clamped = widget.value.clamp(widget.min, widget.max);
      if ((_physics.targetValue - clamped).abs() > 1e-4) {
        _physics.jumpTo(clamped);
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
    if ((snapped - widget.value).abs() > 1e-6) {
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

    return Semantics(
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
              widget.onChanged!(next);
            }
          : null,
      onDecrease: enabled
          ? () {
              final step = widget.divisions != null
                  ? (widget.max - widget.min) / widget.divisions!
                  : (widget.max - widget.min) * 0.1;
              final next = _quantize(widget.value - step);
              _physics.animateToValue(next);
              widget.onChanged!(next);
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
                    ? (d) {
                        final target = _quantize(
                          _valueFromLocalX(d.localPosition.dx, width, isRtl),
                        );
                        _physics.animateToValue(
                          target,
                          withDroplet: !AppMotion.reduced(context),
                        );
                        _notifyValue(target);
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
                        _physics.dragTo(_quantize(target));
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
                        _physics.dragTo(_quantize(target));
                        _notifyValue(target);
                      }
                    : null,
                onHorizontalDragEnd: enabled
                    ? (_) {
                        _isDragging = false;
                        _physics.release();
                      }
                    : null,
                onHorizontalDragCancel: enabled
                    ? () {
                        _isDragging = false;
                        _physics.release();
                      }
                    : null,
                child: SizedBox(
                  height: 44,
                  width: width,
                  child: AnimatedBuilder(
                    animation: _physics.listenable,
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
                          // Inactive capsule track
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
                          // Active progress capsule fill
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
                          // Subtle division marks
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
                          // Crystal magnifying liquid glass droplet thumb
                          Positioned(
                            left: thumbLeft,
                            top: (44 - LiquidSlider.thumbHeight) / 2,
                            child: LiquidDropletLens(
                              width: LiquidSlider.thumbWidth,
                              height: LiquidSlider.thumbHeight,
                              pressProgress: _physics.pressProgress,
                              scaleX: _physics.effectiveScaleX,
                              scaleY: _physics.effectiveScaleY,
                              repaint: _physics.listenable,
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
      old.progress != progress ||
      old.isRtl != isRtl;
}
