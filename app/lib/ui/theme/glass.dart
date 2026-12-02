// Adapted from DSH Go (AGPL-3.0) and Kyant0/AndroidLiquidGlass (Apache-2.0) —
// see THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../common/pressable.dart';
import 'liquid_glass.dart';
import 'motion.dart';
import 'shapes.dart';
import 'surfaces.dart';

/// Optical glass surface:
/// - In Liquid Glass mode (on Impeller): live GPU SDF lens refraction + 7-band
///   chromatic dispersion + single-pass optical blur + vibrancy + dual-lobe 45°
///   Fresnel specular rim + inner bevel caustic + exterior shadow.
/// - In Frosted mode (or Skia/test fallback): Gaussian backdrop blur + vibrancy
///   color matrix + crisp specular rim + exterior shadow.
/// - In Solid / reduced-transparency / high-contrast mode: crisp opaque fill.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    this.tier = GlassTier.card,
    this.borderRadius,
    this.circle = false,
    this.stadium = false,
    this.padding,
    this.blur,
    this.grouped = false,
    this.settled,
    this.style,
    this.repaint,
    this.onTap,
    this.onLongPress,
    this.child,
  }) : assert(!(circle && stadium), 'circle and stadium are mutually exclusive');

  final GlassTier tier;
  final BorderRadiusGeometry? borderRadius;
  final bool circle;
  final bool stadium;
  final EdgeInsetsGeometry? padding;
  final bool? blur;
  final bool grouped;
  final double? settled;
  final GlassStyle? style;
  final Listenable? repaint;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? child;

  BorderRadiusGeometry get _radius =>
      borderRadius ??
      switch (tier) {
        GlassTier.chrome || GlassTier.sheet => AppShape.radiusXl,
        GlassTier.card => AppShape.radiusMd,
        GlassTier.pill => AppShape.radiusLg,
      };

  bool get _isStadium =>
      stadium || (!circle && borderRadius == null && tier == GlassTier.pill);

  ShapeBorder get _shape {
    if (circle) return const CircleBorder();
    if (_isStadium) return const StadiumBorder();
    return RoundedSuperellipseBorder(borderRadius: _radius);
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    final s = style ?? surfaces.glass(tier);
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;
    final reduce = !surfaces.blurEnabled || highContrast;
    final useBlur = !reduce && (blur ?? s.blurs);
    final settleFactor = (settled ?? 1.0).clamp(0.0, 1.0);
    final fill = useBlur
        ? Color.lerp(s.fallbackFill, s.fill, settleFactor)!
        : (reduce || s.blurs ? s.fallbackFill : s.fill);
    final shape = _shape;
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    final isLiquid = surfaces.isLiquidGlass && !reduce;
    final intensity = surfaces.liquidIntensity;

    final effectiveOptics = s.optics;
    final shaderSuspended = LiquidGlassMotionScope.isShaderSuspendedOf(context);
    final canRunShader =
        useBlur &&
        isLiquid &&
        !shaderSuspended &&
        effectiveOptics.enabled &&
        LiquidGlassShader.isSupported;

    if (canRunShader && LiquidGlassShader.program == null) {
      unawaited(LiquidGlassShader.precache());
    }

    Widget inner = child ?? const SizedBox.shrink();
    if (padding != null) inner = Padding(padding: padding!, child: inner);
    if (onTap != null || onLongPress != null) {
      inner = Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Pressable(behavior: HitTestBehavior.translucent, child: inner),
        ),
      );
    }

    Widget decorateSurface(Widget child, {required bool shaderProvidesFill}) {
      final ShapeDecoration decoration;
      if (shaderProvidesFill) {
        decoration = ShapeDecoration(shape: shape, color: Colors.transparent);
      } else if (isLiquid && !useBlur && s.innerGlow.a > 0) {
        // Lightweight liquid sheen gradient for list cards/pills (zero BackdropFilter cost).
        decoration = ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(
                s.innerGlow.withValues(alpha: (s.innerGlow.a * 0.28).clamp(0.0, 1.0)),
                fill,
              ),
              fill,
              Color.alphaBlend(
                s.innerShadow.withValues(alpha: (s.innerShadow.a * 0.25).clamp(0.0, 1.0)),
                fill,
              ),
            ],
            stops: const [0.0, 0.48, 1.0],
          ),
        );
      } else {
        decoration = ShapeDecoration(shape: shape, color: fill);
      }

      return CustomPaint(
        foregroundPainter: _GlassEdgePainter(
          shape: shape,
          hairline: s.hairline,
          hairlineWidth: s.hairlineWidth,
          rim: s.rim,
          rimSecondary: isLiquid ? s.rimSecondary : Colors.transparent,
          innerGlow: isLiquid ? s.innerGlow : Colors.transparent,
          innerShadow: isLiquid ? s.innerShadow : Colors.transparent,
          dispersionTint:
              isLiquid && surfaces.liquidDispersion
                  ? s.dispersionTint
                  : Colors.transparent,
          intensity: isLiquid ? intensity : 1.0,
          textDirection: textDirection,
        ),
        child: DecoratedBox(decoration: decoration, child: child),
      );
    }

    Widget surface;
    if (useBlur) {
      final sampling = settled != 0;
      if (canRunShader) {
        surface = ValueListenableBuilder<ui.FragmentProgram?>(
          valueListenable: LiquidGlassShader.programListenable,
          builder: (context, program, _) {
            if (program != null && sampling) {
              return _clip(
                LiquidGlassBackdrop(
                  program: program,
                  enabled: true,
                  optics: effectiveOptics,
                  saturation: s.saturation,
                  tint: fill,
                  circle: circle,
                  stadium: _isStadium,
                  borderRadius: _radius,
                  textDirection: textDirection,
                  strength: settleFactor * intensity,
                  dispersionEnabled: surfaces.liquidDispersion,
                  repaint: repaint,
                  child: decorateSurface(inner, shaderProvidesFill: true),
                ),
              );
            }
            return _clip(
              _frostedBackdrop(
                sigma: s.blurSigma > 0 ? s.blurSigma : 14,
                saturation: s.saturation,
                sampling: sampling,
                child: decorateSurface(inner, shaderProvidesFill: false),
              ),
            );
          },
        );
      } else {
        surface = _clip(
          _frostedBackdrop(
            sigma: s.blurSigma > 0 ? s.blurSigma : 14,
            saturation: s.saturation,
            sampling: sampling,
            child: decorateSurface(inner, shaderProvidesFill: false),
          ),
        );
      }
    } else {
      surface = decorateSurface(inner, shaderProvidesFill: false);
    }

    if (s.shadows.isNotEmpty) {
      surface = CustomPaint(
        painter: _GlassShadowPainter(
          shape: shape,
          shadows: s.shadows,
          textDirection: textDirection,
        ),
        child: surface,
      );
    }
    return surface;
  }

  Widget _frostedBackdrop({
    required double sigma,
    required double saturation,
    required bool sampling,
    required Widget child,
  }) {
    final config = _filterFor(sigma, saturation);
    return grouped
        ? BackdropFilter.grouped(
            filterConfig: config,
            enabled: sampling,
            child: child,
          )
        : BackdropFilter(
            filterConfig: config,
            enabled: sampling,
            child: child,
          );
  }

  Widget _clip(Widget child) {
    if (circle) return ClipOval(child: child);
    if (_isStadium) {
      return ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(999)),
        child: child,
      );
    }
    return ClipRSuperellipse(borderRadius: _radius, child: child);
  }

  static ImageFilterConfig _filterFor(double sigma, double saturation) {
    final blur = ImageFilterConfig.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      bounded: true,
    );
    if (saturation == 1) return blur;
    return ImageFilterConfig.compose(
      outer: ImageFilterConfig(ColorFilter.matrix(_saturate(saturation))),
      inner: blur,
    );
  }

  static List<double> _saturate(double s) {
    final r = 0.2126 * (1 - s);
    final g = 0.7152 * (1 - s);
    final b = 0.0722 * (1 - s);
    return <double>[
      r + s, g, b, 0, 0, //
      r, g + s, b, 0, 0, //
      r, g, b + s, 0, 0, //
      0, 0, 0, 1, 0, //
    ];
  }
}

class _GlassEdgePainter extends CustomPainter {
  _GlassEdgePainter({
    required this.shape,
    required this.hairline,
    required this.hairlineWidth,
    required this.rim,
    required this.rimSecondary,
    required this.innerGlow,
    required this.innerShadow,
    required this.dispersionTint,
    required this.intensity,
    required this.textDirection,
  });

  final ShapeBorder shape;
  final Color hairline;
  final double hairlineWidth;
  final Color rim;
  final Color rimSecondary;
  final Color innerGlow;
  final Color innerShadow;
  final Color dispersionTint;
  final double intensity;
  final TextDirection? textDirection;

  Color _scaled(Color c, double factor) =>
      c.withValues(alpha: (c.a * factor).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final width = math.max(hairlineWidth, 0.5);
    final fullPath = shape.getOuterPath(rect, textDirection: textDirection);
    final strokePath = shape.getOuterPath(
      rect.deflate(width / 2),
      textDirection: textDirection,
    );
    final gain = intensity.clamp(0.5, 1.4);

    // 1. Interior glass crown caustic glow + subtle bottom bevel thickness shadow.
    if (innerGlow.a > 0 || innerShadow.a > 0) {
      canvas.save();
      canvas.clipPath(fullPath);
      if (innerGlow.a > 0) {
        final crownColor = _scaled(innerGlow, 0.42 * gain);
        canvas.drawRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                crownColor,
                crownColor.withValues(alpha: crownColor.a * 0.25),
                crownColor.withValues(alpha: 0),
              ],
              stops: const [0.0, 0.14, 0.34],
            ).createShader(rect),
        );
      }
      if (innerShadow.a > 0) {
        final depthColor = _scaled(innerShadow, 0.85);
        canvas.drawRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [depthColor, depthColor.withValues(alpha: 0)],
              stops: const [0.0, 0.22],
            ).createShader(rect),
        );
      }
      canvas.restore();
    }

    // 2. Structural hairline border.
    if (hairline.a > 0) {
      canvas.drawPath(
        strokePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = hairline,
      );
    }

    // 3. Directional Fresnel specular rim (dual-lobe 45° for Liquid Glass,
    //    or classic top-down rim for Frosted mode).
    if (rimSecondary.a > 0) {
      final keyColor = _scaled(rim, gain);
      final bounceColor = _scaled(rimSecondary, gain);

      // Top-left 45° key Fresnel specular lobe.
      canvas.drawPath(
        strokePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(width * 1.65, 1.15)
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: const Alignment(0.32, 0.32),
            colors: [
              keyColor,
              keyColor.withValues(alpha: keyColor.a * 0.38),
              keyColor.withValues(alpha: 0),
            ],
            stops: const [0.0, 0.42, 1.0],
          ).createShader(rect),
      );

      // Bottom-right opposite bounced Fresnel specular lobe.
      canvas.drawPath(
        strokePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(width * 1.25, 0.9)
          ..shader = LinearGradient(
            begin: Alignment.bottomRight,
            end: const Alignment(-0.22, -0.22),
            colors: [
              bounceColor,
              bounceColor.withValues(alpha: bounceColor.a * 0.28),
              bounceColor.withValues(alpha: 0),
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(rect),
      );

      // Subtle prismatic dispersion shimmer along opposing diagonal edges.
      if (dispersionTint.a > 0) {
        final prismA = _scaled(dispersionTint, gain);
        final prismB = Color.lerp(
          prismA,
          const Color(0xFF9AD8FF).withValues(alpha: prismA.a),
          0.5,
        )!;
        canvas.drawPath(
          strokePath,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(width * 1.1, 0.85)
            ..shader = LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                prismA,
                prismA.withValues(alpha: 0),
                prismB.withValues(alpha: 0),
                prismB,
              ],
              stops: const [0.0, 0.34, 0.66, 1.0],
            ).createShader(rect),
        );
      }
    } else if (rim.a > 0) {
      final highlight = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(width, 0.8)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [rim, rim.withValues(alpha: 0)],
          stops: const [0, 0.45],
        ).createShader(rect);
      canvas.drawPath(strokePath, highlight);
    }
  }

  @override
  bool shouldRepaint(_GlassEdgePainter old) =>
      old.shape != shape ||
      old.hairline != hairline ||
      old.hairlineWidth != hairlineWidth ||
      old.rim != rim ||
      old.rimSecondary != rimSecondary ||
      old.innerGlow != innerGlow ||
      old.innerShadow != innerShadow ||
      old.dispersionTint != dispersionTint ||
      old.intensity != intensity ||
      old.textDirection != textDirection;
}

class _GlassShadowPainter extends CustomPainter {
  _GlassShadowPainter({
    required this.shape,
    required this.shadows,
    required this.textDirection,
  });

  final ShapeBorder shape;
  final List<BoxShadow> shadows;
  final TextDirection? textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    var extent = 0.0;
    for (final s in shadows) {
      extent = math.max(
        extent,
        s.blurRadius * 2 + s.spreadRadius.abs() + s.offset.distance,
      );
    }
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(extent + 2))
      ..addPath(
        shape.getOuterPath(rect, textDirection: textDirection),
        Offset.zero,
      );
    canvas.save();
    canvas.clipPath(outside);
    for (final s in shadows) {
      canvas.drawPath(
        shape.getOuterPath(
          rect.shift(s.offset).inflate(s.spreadRadius),
          textDirection: textDirection,
        ),
        s.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassShadowPainter old) =>
      old.shape != shape ||
      !_sameShadows(old.shadows, shadows) ||
      old.textDirection != textDirection;

  static bool _sameShadows(List<BoxShadow> a, List<BoxShadow> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Sliding panel glass: opaque while moving to keep 60/120fps, smoothly settles into glass at rest.
class SlidingGlass extends StatefulWidget {
  const SlidingGlass({
    super.key,
    required this.motion,
    required this.tier,
    required this.borderRadius,
    this.child,
  });

  final Animation<double> motion;
  final GlassTier tier;
  final BorderRadiusGeometry borderRadius;
  final Widget? child;

  @override
  State<SlidingGlass> createState() => _SlidingGlassState();
}

class _SlidingGlassState extends State<SlidingGlass>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settled = AnimationController(
    vsync: this,
    duration: AppMotion.glassIn,
    value: widget.motion.value == 1 ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    widget.motion.addListener(_sync);
  }

  @override
  void didUpdateWidget(SlidingGlass old) {
    super.didUpdateWidget(old);
    if (identical(old.motion, widget.motion)) return;
    old.motion.removeListener(_sync);
    widget.motion.addListener(_sync);
    _sync();
  }

  @override
  void dispose() {
    widget.motion.removeListener(_sync);
    _settled.dispose();
    super.dispose();
  }

  void _sync() {
    final value = widget.motion.value;
    if (value == 0) {
      if (_settled.value != 0) _settled.value = 0;
    } else if (AppMotion.reduced(context)) {
      _settled.value = value == 1 ? 1 : 0;
    } else if (value == 1) {
      if (!_settled.isForwardOrCompleted) _settled.forward();
    } else if (_settled.isForwardOrCompleted) {
      _settled.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _settled,
    builder: (context, child) => GlassSurface(
      tier: widget.tier,
      borderRadius: widget.borderRadius,
      settled: _settled.value,
      child: child,
    ),
    child: widget.child,
  );
}
