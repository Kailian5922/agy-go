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
    this.trackScroll = true,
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
  final bool trackScroll;
  final Listenable? repaint;

  @override
  RenderLiquidGlassBackdrop createRenderObject(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scroll = trackScroll ? Scrollable.maybeOf(context)?.position : null;
    final route = ModalRoute.of(context);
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
      routeAnimation: route?.animation,
      secondaryRouteAnimation: route?.secondaryAnimation,
      customRepaint: repaint,
      scopeRepaint: LiquidGlassMotionScope.maybeOf(context),
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderLiquidGlassBackdrop renderObject,
  ) {
    final route = ModalRoute.of(context);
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
      ..scrollPosition = trackScroll
          ? Scrollable.maybeOf(context)?.position
          : null
      ..routeAnimation = route?.animation
      ..secondaryRouteAnimation = route?.secondaryAnimation
      ..customRepaint = repaint
      ..scopeRepaint = LiquidGlassMotionScope.maybeOf(context);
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
    Listenable? routeAnimation,
    Listenable? secondaryRouteAnimation,
    Listenable? customRepaint,
    Listenable? scopeRepaint,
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
       _routeAnimation = routeAnimation,
       _secondaryRouteAnimation = secondaryRouteAnimation,
       _customRepaint = customRepaint,
       _scopeRepaint = scopeRepaint {
    _scrollPosition?.addListener(_onRepaintTrigger);
    _routeAnimation?.addListener(_onRepaintTrigger);
    _secondaryRouteAnimation?.addListener(_onRepaintTrigger);
    _customRepaint?.addListener(_onRepaintTrigger);
    _scopeRepaint?.addListener(_onRepaintTrigger);
  }

  ui.FragmentProgram _program;
  ui.FragmentShader? _shader;
  ui.ImageFilter? _lastFilter;
  _LiquidGlassUniforms? _lastUniforms;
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
  Listenable? _routeAnimation;
  Listenable? _secondaryRouteAnimation;
  Listenable? _customRepaint;
  Listenable? _scopeRepaint;

  void _onRepaintTrigger() {
    if (attached) markNeedsPaint();
  }

  void _disposeShaders() {
    _shader?.dispose();
    _shader = null;
    _lastFilter = null;
    _lastUniforms = null;
  }

  set program(ui.FragmentProgram value) {
    if (identical(_program, value)) return;
    _program = value;
    _disposeShaders();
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
  }

  set routeAnimation(Listenable? value) {
    if (identical(_routeAnimation, value)) return;
    _routeAnimation?.removeListener(_onRepaintTrigger);
    _routeAnimation = value;
    _routeAnimation?.addListener(_onRepaintTrigger);
  }

  set secondaryRouteAnimation(Listenable? value) {
    if (identical(_secondaryRouteAnimation, value)) return;
    _secondaryRouteAnimation?.removeListener(_onRepaintTrigger);
    _secondaryRouteAnimation = value;
    _secondaryRouteAnimation?.addListener(_onRepaintTrigger);
  }

  set customRepaint(Listenable? value) {
    if (identical(_customRepaint, value)) return;
    _customRepaint?.removeListener(_onRepaintTrigger);
    _customRepaint = value;
    _customRepaint?.addListener(_onRepaintTrigger);
  }

  set scopeRepaint(Listenable? value) {
    if (identical(_scopeRepaint, value)) return;
    _scopeRepaint?.removeListener(_onRepaintTrigger);
    _scopeRepaint = value;
    _scopeRepaint?.addListener(_onRepaintTrigger);
  }

  void detachRepaintSources() {
    _scrollPosition?.removeListener(_onRepaintTrigger);
    _scrollPosition = null;
    _routeAnimation?.removeListener(_onRepaintTrigger);
    _routeAnimation = null;
    _secondaryRouteAnimation?.removeListener(_onRepaintTrigger);
    _secondaryRouteAnimation = null;
    _customRepaint?.removeListener(_onRepaintTrigger);
    _customRepaint = null;
    _scopeRepaint?.removeListener(_onRepaintTrigger);
    _scopeRepaint = null;
  }

  @override
  void dispose() {
    detachRepaintSources();
    _disposeShaders();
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
    // Quantize geometry uniforms to 0.25px to skip redundant ImageFilter rebuilds.
    double q(double v) => (v * 4.0).roundToDouble() * 0.25;
    final isScrolling = _scrollPosition?.isScrollingNotifier.value ?? false;
    final uniforms = _LiquidGlassUniforms(
      centerX: q(rect.center.dx * dpr),
      centerY: q(rect.center.dy * dpr),
      halfW: q(halfW * dpr),
      halfH: q(halfH * dpr),
      tl: q(tl * dpr),
      tr: q(tr * dpr),
      br: q(br * dpr),
      bl: q(bl * dpr),
      refractionHeight: q(_optics.refractionHeight * dpr),
      refractionAmount: q(_optics.refractionAmount * dpr * s),
      depthEffect: _optics.depthEffect,
      chromatic: (_dispersionEnabled && !isScrolling)
          ? _optics.chromaticAberration * s
          : 0.0,
      blurPx: q((isScrolling ? _optics.blurRadius * 0.55 : _optics.blurRadius) * dpr),
      saturation: _saturation,
      vibrancyBrightness: _optics.vibrancyBrightness,
      caustic: _optics.causticStrength * s,
      tintR: _tint.r,
      tintG: _tint.g,
      tintB: _tint.b,
      tintA: _tint.a,
    );

    final ui.ImageFilter filter;
    if (_lastFilter != null && _lastUniforms == uniforms) {
      filter = _lastFilter!;
    } else {
      // Reuse a single FragmentShader instance; ui.ImageFilter.shader() copies
      // the uniform float buffer immediately into the native Impeller filter.
      final shader = _shader ??= _program.fragmentShader();
      shader
        // uRect (2..5)
        ..setFloat(2, uniforms.centerX)
        ..setFloat(3, uniforms.centerY)
        ..setFloat(4, uniforms.halfW)
        ..setFloat(5, uniforms.halfH)
        // uCornerRadii (6..9)
        ..setFloat(6, uniforms.tl)
        ..setFloat(7, uniforms.tr)
        ..setFloat(8, uniforms.br)
        ..setFloat(9, uniforms.bl)
        // uOptics (10..13)
        ..setFloat(10, uniforms.refractionHeight)
        ..setFloat(11, uniforms.refractionAmount)
        ..setFloat(12, uniforms.depthEffect)
        ..setFloat(13, uniforms.chromatic)
        // uSurface (14..17)
        ..setFloat(14, uniforms.blurPx)
        ..setFloat(15, uniforms.saturation)
        ..setFloat(16, uniforms.vibrancyBrightness)
        ..setFloat(17, uniforms.caustic)
        // uTint (18..21)
        ..setFloat(18, uniforms.tintR)
        ..setFloat(19, uniforms.tintG)
        ..setFloat(20, uniforms.tintB)
        ..setFloat(21, uniforms.tintA);
      filter = ui.ImageFilter.shader(shader);
      _lastFilter = filter;
      _lastUniforms = uniforms;
    }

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

@immutable
class _LiquidGlassUniforms {
  const _LiquidGlassUniforms({
    required this.centerX,
    required this.centerY,
    required this.halfW,
    required this.halfH,
    required this.tl,
    required this.tr,
    required this.br,
    required this.bl,
    required this.refractionHeight,
    required this.refractionAmount,
    required this.depthEffect,
    required this.chromatic,
    required this.blurPx,
    required this.saturation,
    required this.vibrancyBrightness,
    required this.caustic,
    required this.tintR,
    required this.tintG,
    required this.tintB,
    required this.tintA,
  });

  final double centerX;
  final double centerY;
  final double halfW;
  final double halfH;
  final double tl;
  final double tr;
  final double br;
  final double bl;
  final double refractionHeight;
  final double refractionAmount;
  final double depthEffect;
  final double chromatic;
  final double blurPx;
  final double saturation;
  final double vibrancyBrightness;
  final double caustic;
  final double tintR;
  final double tintG;
  final double tintB;
  final double tintA;

  @override
  bool operator ==(Object other) =>
      other is _LiquidGlassUniforms &&
      other.centerX == centerX &&
      other.centerY == centerY &&
      other.halfW == halfW &&
      other.halfH == halfH &&
      other.tl == tl &&
      other.tr == tr &&
      other.br == br &&
      other.bl == bl &&
      other.refractionHeight == refractionHeight &&
      other.refractionAmount == refractionAmount &&
      other.depthEffect == depthEffect &&
      other.chromatic == chromatic &&
      other.blurPx == blurPx &&
      other.saturation == saturation &&
      other.vibrancyBrightness == vibrancyBrightness &&
      other.caustic == caustic &&
      other.tintR == tintR &&
      other.tintG == tintG &&
      other.tintB == tintB &&
      other.tintA == tintA;

  @override
  int get hashCode => Object.hashAll([
    centerX,
    centerY,
    halfW,
    halfH,
    tl,
    tr,
    br,
    bl,
    refractionHeight,
    refractionAmount,
    depthEffect,
    chromatic,
    blurPx,
    saturation,
    vibrancyBrightness,
    caustic,
    tintR,
    tintG,
    tintB,
    tintA,
  ]);
}
