// Optical Liquid Glass engine for Flutter Impeller.
// Refraction SDF math & 7-band chromatic dispersion adapted from
// Kyant0/AndroidLiquidGlass (Apache-2.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Physical optical parameters for the GPU Liquid Glass lens shader.
@immutable
class LiquidGlassOptics {
  const LiquidGlassOptics({
    this.refractionHeight = 0,
    this.refractionAmount = 0,
    this.depthEffect = 0,
    this.chromaticAberration = 0,
    this.blurRadius = 0,
    this.vibrancyBrightness = 0,
    this.causticStrength = 0,
  });

  static const none = LiquidGlassOptics();

  /// Width (logical dp) of the curved meniscus bevel inward from the edge.
  final double refractionHeight;

  /// Optical distortion magnitude (logical dp) bending background pixels inward.
  final double refractionAmount;

  /// Blend weight [0..1] for spherical radial dome normal.
  final double depthEffect;

  /// 7-band prismatic RGB dispersion strength along curved bevel corners.
  final double chromaticAberration;

  /// Soft optical frost blur radius (logical dp) applied inside the single-pass shader.
  final double blurRadius;

  /// Subtle vibrancy luminance lift applied to sampled backdrop colors.
  final double vibrancyBrightness;

  /// Internal directional caustic sheen along the 45-degree key/bounce light axis.
  final double causticStrength;

  bool get enabled => refractionHeight > 0 && refractionAmount > 0;

  LiquidGlassOptics copyWith({
    double? refractionHeight,
    double? refractionAmount,
    double? depthEffect,
    double? chromaticAberration,
    double? blurRadius,
    double? vibrancyBrightness,
    double? causticStrength,
  }) => LiquidGlassOptics(
    refractionHeight: refractionHeight ?? this.refractionHeight,
    refractionAmount: refractionAmount ?? this.refractionAmount,
    depthEffect: depthEffect ?? this.depthEffect,
    chromaticAberration: chromaticAberration ?? this.chromaticAberration,
    blurRadius: blurRadius ?? this.blurRadius,
    vibrancyBrightness: vibrancyBrightness ?? this.vibrancyBrightness,
    causticStrength: causticStrength ?? this.causticStrength,
  );

  static LiquidGlassOptics lerp(
    LiquidGlassOptics a,
    LiquidGlassOptics b,
    double t,
  ) => LiquidGlassOptics(
    refractionHeight: ui.lerpDouble(a.refractionHeight, b.refractionHeight, t)!,
    refractionAmount: ui.lerpDouble(a.refractionAmount, b.refractionAmount, t)!,
    depthEffect: ui.lerpDouble(a.depthEffect, b.depthEffect, t)!,
    chromaticAberration: ui.lerpDouble(
      a.chromaticAberration,
      b.chromaticAberration,
      t,
    )!,
    blurRadius: ui.lerpDouble(a.blurRadius, b.blurRadius, t)!,
    vibrancyBrightness: ui.lerpDouble(
      a.vibrancyBrightness,
      b.vibrancyBrightness,
      t,
    )!,
    causticStrength: ui.lerpDouble(a.causticStrength, b.causticStrength, t)!,
  );

  @override
  bool operator ==(Object other) =>
      other is LiquidGlassOptics &&
      other.refractionHeight == refractionHeight &&
      other.refractionAmount == refractionAmount &&
      other.depthEffect == depthEffect &&
      other.chromaticAberration == chromaticAberration &&
      other.blurRadius == blurRadius &&
      other.vibrancyBrightness == vibrancyBrightness &&
      other.causticStrength == causticStrength;

  @override
  int get hashCode => Object.hash(
    refractionHeight,
    refractionAmount,
    depthEffect,
    chromaticAberration,
    blurRadius,
    vibrancyBrightness,
    causticStrength,
  );
}

/// Shared cache & preloader for `shaders/liquid_glass.frag`.
abstract final class LiquidGlassShader {
  static const assetPath = 'shaders/liquid_glass.frag';

  static final ValueNotifier<ui.FragmentProgram?> programListenable =
      ValueNotifier<ui.FragmentProgram?>(null);

  static Future<ui.FragmentProgram?>? _inflight;
  static bool _failed = false;

  static ui.FragmentProgram? get program => programListenable.value;

  static bool get isSupported => ui.ImageFilter.isShaderFilterSupported;

  /// Preloads the compiled Impeller fragment shader asynchronously.
  /// Safe to call on Skia or in widget tests (returns null silently).
  static Future<ui.FragmentProgram?> precache() {
    if (!isSupported) return Future<ui.FragmentProgram?>.value(null);
    final ready = programListenable.value;
    if (ready != null) return Future<ui.FragmentProgram?>.value(ready);
    if (_failed) return Future<ui.FragmentProgram?>.value(null);
    return _inflight ??= _load();
  }

  static Future<ui.FragmentProgram?> _load() async {
    try {
      final loaded = await ui.FragmentProgram.fromAsset(assetPath);
      programListenable.value = loaded;
      return loaded;
    } catch (_) {
      _failed = true;
      _inflight = null;
      return null;
    }
  }
}

/// Propagates ancestor translation/parallax animations (such as side-drawer
/// parallax) to descendant [LiquidGlassBackdrop] instances so their GPU scene
/// rects stay frame-accurate, and optionally suspends nested GPU shader layers
/// while an overlaid modal/sidebar is open.
class LiquidGlassMotionScope extends InheritedWidget {
  const LiquidGlassMotionScope({
    super.key,
    required this.repaint,
    this.suspendShader = false,
    required super.child,
  });

  final Listenable repaint;
  final bool suspendShader;

  static Listenable? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiquidGlassMotionScope>()?.repaint;

  static bool isShaderSuspendedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<LiquidGlassMotionScope>()
          ?.suspendShader ??
      false;

  @override
  bool updateShouldNotify(LiquidGlassMotionScope oldWidget) =>
      !identical(oldWidget.repaint, repaint) ||
      oldWidget.suspendShader != suspendShader;
}

/// Applies the GPU Liquid Glass refraction + dispersion fragment shader to the
/// live backdrop beneath [child] via a composited [BackdropFilterLayer].
class LiquidGlassBackdrop extends SingleChildRenderObjectWidget {
  const LiquidGlassBackdrop({
    super.key,
    required this.program,
    required this.enabled,
    required this.optics,
    required this.saturation,
    required this.tint,
    required this.circle,
    required this.stadium,
    required this.borderRadius,
    required this.textDirection,
    this.strength = 1.0,
    this.dispersionEnabled = true,
    this.repaint,
    super.child,
  });

  final ui.FragmentProgram program;
  final bool enabled;
  final LiquidGlassOptics optics;
  final double saturation;
  final Color tint;
  final bool circle;
  final bool stadium;
  final BorderRadiusGeometry? borderRadius;
  final TextDirection textDirection;
  final double strength;
  final bool dispersionEnabled;
  final Listenable? repaint;

  Listenable? _collectRouteAnimations(BuildContext context) {
    final animations = <Listenable>[];
    final local = ModalRoute.of(context);
    if (local?.animation case final anim?) animations.add(anim);
    if (local?.secondaryAnimation case final anim?) animations.add(anim);
    if (animations.isEmpty) return null;
    if (animations.length == 1) return animations.first;
    return Listenable.merge(animations);
  }

  Listenable? _collectRepaintSources(BuildContext context) {
    final sources = <Listenable>[];
    if (repaint case final custom?) sources.add(custom);
    if (LiquidGlassMotionScope.maybeOf(context) case final scope?) {
      sources.add(scope);
    }
    if (sources.isEmpty) return null;
    if (sources.length == 1) return sources.first;
    return Listenable.merge(sources);
  }

  @override
  RenderLiquidGlassBackdrop createRenderObject(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scroll = Scrollable.maybeOf(context)?.position;
    final route = _collectRouteAnimations(context);
    return RenderLiquidGlassBackdrop(
      program: program,
      enabled: enabled,
      optics: optics,
      saturation: saturation,
      tint: tint,
      circle: circle,
      stadium: stadium,
      borderRadius: borderRadius,
      textDirection: textDirection,
      strength: strength,
      dispersionEnabled: dispersionEnabled,
      devicePixelRatio: dpr,
      scrollPosition: scroll,
      routeAnimations: route,
      extraRepaint: _collectRepaintSources(context),
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderLiquidGlassBackdrop renderObject,
  ) {
    renderObject
      ..program = program
      ..enabled = enabled
      ..optics = optics
      ..saturation = saturation
      ..tint = tint
      ..circle = circle
      ..stadium = stadium
      ..borderRadius = borderRadius
      ..textDirection = textDirection
      ..strength = strength
      ..dispersionEnabled = dispersionEnabled
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context)
      ..scrollPosition = Scrollable.maybeOf(context)?.position
      ..routeAnimations = _collectRouteAnimations(context)
      ..extraRepaint = _collectRepaintSources(context);
  }

  @override
  void didUnmountRenderObject(
    covariant RenderLiquidGlassBackdrop renderObject,
  ) {
    renderObject.detachRepaintSources();
  }
}

/// Render object backing [LiquidGlassBackdrop], pushing a composited
/// [BackdropFilterLayer] driven by `shaders/liquid_glass.frag`.
class RenderLiquidGlassBackdrop extends RenderProxyBox {
  RenderLiquidGlassBackdrop({
    required ui.FragmentProgram program,
    required bool enabled,
    required LiquidGlassOptics optics,
    required double saturation,
    required Color tint,
    required bool circle,
    required bool stadium,
    required BorderRadiusGeometry? borderRadius,
    required TextDirection textDirection,
    required double strength,
    required bool dispersionEnabled,
    required double devicePixelRatio,
    ScrollPosition? scrollPosition,
    Listenable? routeAnimations,
    Listenable? extraRepaint,
  }) : _program = program,
       _enabled = enabled,
       _optics = optics,
       _saturation = saturation,
       _tint = tint,
       _circle = circle,
       _stadium = stadium,
       _borderRadius = borderRadius,
       _textDirection = textDirection,
       _strength = strength,
       _dispersionEnabled = dispersionEnabled,
       _devicePixelRatio = devicePixelRatio,
       _scrollPosition = scrollPosition,
       _routeAnimations = routeAnimations,
       _extraRepaint = extraRepaint {
    _scrollPosition?.addListener(_onRepaintTrigger);
    _routeAnimations?.addListener(_onRepaintTrigger);
    _extraRepaint?.addListener(_onRepaintTrigger);
  }

  ui.FragmentProgram _program;
  ui.FragmentShader? _shader;
  bool _enabled;
  LiquidGlassOptics _optics;
  double _saturation;
  Color _tint;
  bool _circle;
  bool _stadium;
  BorderRadiusGeometry? _borderRadius;
  TextDirection _textDirection;
  double _strength;
  bool _dispersionEnabled;
  double _devicePixelRatio;
  ScrollPosition? _scrollPosition;
  Listenable? _routeAnimations;
  Listenable? _extraRepaint;

  void _onRepaintTrigger() {
    if (attached) markNeedsPaint();
  }

  set program(ui.FragmentProgram value) {
    if (identical(_program, value)) return;
    _program = value;
    _shader?.dispose();
    _shader = null;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  set optics(LiquidGlassOptics value) {
    if (_optics == value) return;
    _optics = value;
    markNeedsPaint();
  }

  set saturation(double value) {
    if (_saturation == value) return;
    _saturation = value;
    markNeedsPaint();
  }

  set tint(Color value) {
    if (_tint == value) return;
    _tint = value;
    markNeedsPaint();
  }

  set circle(bool value) {
    if (_circle == value) return;
    _circle = value;
    markNeedsPaint();
  }

  set stadium(bool value) {
    if (_stadium == value) return;
    _stadium = value;
    markNeedsPaint();
  }

  set borderRadius(BorderRadiusGeometry? value) {
    if (_borderRadius == value) return;
    _borderRadius = value;
    markNeedsPaint();
  }

  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsPaint();
  }

  set strength(double value) {
    if (_strength == value) return;
    _strength = value;
    markNeedsPaint();
  }

  set dispersionEnabled(bool value) {
    if (_dispersionEnabled == value) return;
    _dispersionEnabled = value;
    markNeedsPaint();
  }

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  set scrollPosition(ScrollPosition? value) {
    if (identical(_scrollPosition, value)) return;
    _scrollPosition?.removeListener(_onRepaintTrigger);
    _scrollPosition = value;
    _scrollPosition?.addListener(_onRepaintTrigger);
    markNeedsPaint();
  }

  set routeAnimations(Listenable? value) {
    if (identical(_routeAnimations, value)) return;
    _routeAnimations?.removeListener(_onRepaintTrigger);
    _routeAnimations = value;
    _routeAnimations?.addListener(_onRepaintTrigger);
    markNeedsPaint();
  }

  set extraRepaint(Listenable? value) {
    if (identical(_extraRepaint, value)) return;
    _extraRepaint?.removeListener(_onRepaintTrigger);
    _extraRepaint = value;
    _extraRepaint?.addListener(_onRepaintTrigger);
    markNeedsPaint();
  }

  void detachRepaintSources() {
    _scrollPosition?.removeListener(_onRepaintTrigger);
    _scrollPosition = null;
    _routeAnimations?.removeListener(_onRepaintTrigger);
    _routeAnimations = null;
    _extraRepaint?.removeListener(_onRepaintTrigger);
    _extraRepaint = null;
  }

  @override
  void dispose() {
    detachRepaintSources();
    _shader?.dispose();
    _shader = null;
    super.dispose();
  }

  @override
  bool get alwaysNeedsCompositing =>
      _enabled && _optics.enabled && ui.ImageFilter.isShaderFilterSupported;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!alwaysNeedsCompositing || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }

    final rect = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    if (rect.isEmpty || !rect.isFinite) {
      layer = null;
      super.paint(context, offset);
      return;
    }

    final shader = _shader ??= _program.fragmentShader();
    final dpr = _devicePixelRatio;
    final halfW = rect.width * 0.5;
    final halfH = rect.height * 0.5;
    final maxR = math.min(halfW, halfH);

    double tl;
    double tr;
    double br;
    double bl;
    if (_circle || _stadium) {
      tl = tr = br = bl = maxR;
    } else {
      final resolved = _borderRadius?.resolve(_textDirection) ?? BorderRadius.zero;
      tl = resolved.topLeft.x.clamp(0.0, maxR);
      tr = resolved.topRight.x.clamp(0.0, maxR);
      br = resolved.bottomRight.x.clamp(0.0, maxR);
      bl = resolved.bottomLeft.x.clamp(0.0, maxR);
    }

    final s = _strength.clamp(0.0, 2.0);
    shader
      // uRect (2..5)
      ..setFloat(2, rect.center.dx * dpr)
      ..setFloat(3, rect.center.dy * dpr)
      ..setFloat(4, halfW * dpr)
      ..setFloat(5, halfH * dpr)
      // uCornerRadii (6..9)
      ..setFloat(6, tl * dpr)
      ..setFloat(7, tr * dpr)
      ..setFloat(8, br * dpr)
      ..setFloat(9, bl * dpr)
      // uOptics (10..13)
      ..setFloat(10, _optics.refractionHeight * dpr)
      ..setFloat(11, _optics.refractionAmount * dpr * s)
      ..setFloat(12, _optics.depthEffect)
      ..setFloat(
        13,
        _dispersionEnabled ? _optics.chromaticAberration * s : 0.0,
      )
      // uSurface (14..17)
      ..setFloat(14, _optics.blurRadius * dpr)
      ..setFloat(15, _saturation)
      ..setFloat(16, _optics.vibrancyBrightness)
      ..setFloat(17, _optics.causticStrength * s)
      // uTint (18..21)
      ..setFloat(18, _tint.r)
      ..setFloat(19, _tint.g)
      ..setFloat(20, _tint.b)
      ..setFloat(21, _tint.a);

    final filter = ui.ImageFilter.shader(shader);
    final existing = layer;
    final BackdropFilterLayer filterLayer;
    if (existing is BackdropFilterLayer) {
      filterLayer = existing
        ..filter = filter
        ..blendMode = ui.BlendMode.srcOver;
    } else {
      filterLayer = BackdropFilterLayer(filter: filter);
      layer = filterLayer;
    }
    context.pushLayer(filterLayer, super.paint, offset);
  }
}
