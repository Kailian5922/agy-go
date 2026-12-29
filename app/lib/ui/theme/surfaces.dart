import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../state/settings_state.dart' show GlassMaterialStyle;
import 'accent.dart';
import 'liquid_glass.dart';
import 'palette.dart';

export '../../state/settings_state.dart' show GlassMaterialStyle;

/// 玻璃层级。决定填充透明度、是否模糊、透镜折射、描边与阴影。
///
/// | 层级 | 用在哪 | 模糊 / 折射 |
/// |---|---|---|
/// | [chrome] | 顶栏胶囊、圆钮、输入条、底栏 —— 浮在滚动内容上的 | 液态折射 + 模糊 |
/// | [sheet] | 底部弹层、菜单、抽屉 | 液态折射 + 模糊 |
/// | [card] | 设置卡、审批卡、工具组 —— 躺在页面背景上的 | 轻量高光镜面 |
/// | [pill] | 思考胶囊、模型胶囊、状态 chip —— 滚动列表里的小件 | 轻量高光镜面 |
///
/// 只有 chrome / sheet 真做实时背景采样与透镜折射：它们背后是会滚动的内容，
/// 折射和模糊才有光学意义；card / pill 放在列表里，走轻量菲涅尔高光与通透填充，
/// 保证 60/120fps 顺滑滚动不烧 GPU。
enum GlassTier { chrome, sheet, card, pill }

/// 一种玻璃材质的全部参数。
@immutable
class GlassStyle {
  const GlassStyle({
    required this.fill,
    required this.fallbackFill,
    required this.hairline,
    required this.rim,
    this.rimSecondary = Colors.transparent,
    this.innerGlow = Colors.transparent,
    this.innerShadow = Colors.transparent,
    this.dispersionTint = Colors.transparent,
    this.blurSigma = 0,
    this.saturation = 1,
    this.hairlineWidth = 0.5,
    this.shadows = const [],
    this.optics = LiquidGlassOptics.none,
  });

  /// 开启模糊/液态玻璃时的填充（带透明度）。
  final Color fill;

  /// 关闭模糊时的填充（低端机、省电、"减少透明度"、高对比度模式）。
  /// 必须接近不透明，否则没有模糊时背后的字会透出来干扰阅读。
  final Color fallbackFill;

  /// 发丝描边：界定玻璃边缘。
  final Color hairline;
  final double hairlineWidth;

  /// 主镜面高光起始色（液态玻璃下为左上 45° 菲涅尔主高光；柔雾模式下为顶边高光）。
  final Color rim;

  /// 液态玻璃对角反射高光（右下 45° 回弹高光）。透明时退回单向顶光。
  final Color rimSecondary;

  /// 玻璃内部顶缘柔和焦散光泽。
  final Color innerGlow;

  /// 玻璃内部底缘柔和厚度内阴影（参考 Kyant0 InnerShadow）。
  final Color innerShadow;

  /// 边缘微棱镜色散色调（用于液态玻璃高光边缘微光）。
  final Color dispersionTint;

  /// 高斯模糊 σ（逻辑像素，用于柔雾模式及非 Impeller 回退）。0 = 不模糊。
  final double blurSigma;

  /// 模糊/折射后的饱和度增益（1 = 不变，参考 Kyant0 vibrancy）。
  final double saturation;

  /// 只画在形状**外部**的投影（玻璃内部不被阴影弄脏）。
  final List<BoxShadow> shadows;

  /// Impeller GPU 液态玻璃光学透镜参数（折射厚度、折射量、色散、柔和模糊）。
  final LiquidGlassOptics optics;

  bool get blurs => blurSigma > 0 || optics.enabled;

  GlassStyle copyWith({
    Color? fill,
    Color? fallbackFill,
    Color? hairline,
    Color? rim,
    Color? rimSecondary,
    Color? innerGlow,
    Color? innerShadow,
    Color? dispersionTint,
    double? blurSigma,
    double? saturation,
    double? hairlineWidth,
    List<BoxShadow>? shadows,
    LiquidGlassOptics? optics,
  }) {
    return GlassStyle(
      fill: fill ?? this.fill,
      fallbackFill: fallbackFill ?? this.fallbackFill,
      hairline: hairline ?? this.hairline,
      rim: rim ?? this.rim,
      rimSecondary: rimSecondary ?? this.rimSecondary,
      innerGlow: innerGlow ?? this.innerGlow,
      innerShadow: innerShadow ?? this.innerShadow,
      dispersionTint: dispersionTint ?? this.dispersionTint,
      blurSigma: blurSigma ?? this.blurSigma,
      saturation: saturation ?? this.saturation,
      hairlineWidth: hairlineWidth ?? this.hairlineWidth,
      shadows: shadows ?? this.shadows,
      optics: optics ?? this.optics,
    );
  }

  static GlassStyle lerp(GlassStyle a, GlassStyle b, double t) {
    return GlassStyle(
      fill: Color.lerp(a.fill, b.fill, t)!,
      fallbackFill: Color.lerp(a.fallbackFill, b.fallbackFill, t)!,
      hairline: Color.lerp(a.hairline, b.hairline, t)!,
      rim: Color.lerp(a.rim, b.rim, t)!,
      rimSecondary: Color.lerp(a.rimSecondary, b.rimSecondary, t)!,
      innerGlow: Color.lerp(a.innerGlow, b.innerGlow, t)!,
      innerShadow: Color.lerp(a.innerShadow, b.innerShadow, t)!,
      dispersionTint: Color.lerp(a.dispersionTint, b.dispersionTint, t)!,
      blurSigma: lerpDouble(a.blurSigma, b.blurSigma, t)!,
      saturation: lerpDouble(a.saturation, b.saturation, t)!,
      hairlineWidth: lerpDouble(a.hairlineWidth, b.hairlineWidth, t)!,
      shadows: BoxShadow.lerpList(a.shadows, b.shadows, t) ?? const [],
      optics: LiquidGlassOptics.lerp(a.optics, b.optics, t),
    );
  }
}

/// 页面材质扩展：背景渐变、光晕、用户气泡、四种玻璃与液态光学配置。
class DshSurfaces extends ThemeExtension<DshSurfaces> {
  const DshSurfaces({
    required this.backdropTop,
    required this.backdropBottom,
    required this.glowPrimary,
    required this.glowSecondary,
    required this.userBubble,
    required this.onUserBubble,
    required this.scrim,
    required this.chrome,
    required this.sheet,
    required this.card,
    required this.pill,
    this.accent = AppAccent.mist,
    this.glassStyle = GlassMaterialStyle.liquid,
    this.glassTransparency = 1.0,
    this.liquidDispersion = false,
    this.liquidIntensity = 0.7,
    this.reducedGlass = false,
  });

  /// 页面竖向渐变的顶 / 底。
  final Color backdropTop;
  final Color backdropBottom;

  /// 右上角主色光晕（已含透明度）。
  final Color glowPrimary;

  /// 左下角光晕（已含透明度）：配主色的邻近色，雾蓝配暮紫。
  final Color glowSecondary;

  /// 用户气泡：比页面深一档的主色调（"按进去"的软气泡）。
  final Color userBubble;
  final Color onUserBubble;

  /// 抽屉 / 模态遮罩（已含透明度）。
  final Color scrim;

  final GlassStyle chrome;
  final GlassStyle sheet;
  final GlassStyle card;
  final GlassStyle pill;

  /// 这套材质出自哪套配色。
  final AppAccent accent;

  /// 当前玻璃材质模式：液态玻璃 / 柔雾磨砂 / 纯色省电。
  final GlassMaterialStyle glassStyle;

  /// 玻璃通透度（0.0 = 偏实浓雾，1.0 = 极透水晶玻璃，默认 0.58）。
  final double glassTransparency;

  /// 液态玻璃下是否启用边缘 7 段棱镜色散。
  final bool liquidDispersion;

  /// 液态玻璃折射与高光强度倍率（0.4..1.6，默认 1.0）。
  final double liquidIntensity;
  final bool reducedGlass;

  /// 总开关：非纯色模式时启用实时模糊 / 液态折射。
  bool get blurEnabled => glassStyle != GlassMaterialStyle.solid;

  /// 是否处于液态玻璃模式。
  bool get isLiquidGlass => glassStyle == GlassMaterialStyle.liquid;

  static DshSurfaces of(BuildContext context) =>
      Theme.of(context).extension<DshSurfaces>()!;

  GlassStyle glass(GlassTier tier) => switch (tier) {
    GlassTier.chrome => chrome,
    GlassTier.sheet => sheet,
    GlassTier.card => card,
    GlassTier.pill => pill,
  };

  /// 浅色：晨雾渐变 + 液态白玻璃 / 柔雾白玻璃。
  factory DshSurfaces.light(
    AppAccent accent, {
    bool blurEnabled = true,
    GlassMaterialStyle? glassStyle,
    double glassTransparency = 1.0,
    bool liquidDispersion = false,
    double liquidIntensity = 0.7,
    bool reducedGlass = false,
  }) {
    final style =
        glassStyle ??
        (blurEnabled ? GlassMaterialStyle.liquid : GlassMaterialStyle.solid);
    final liquid = style == GlassMaterialStyle.liquid;
    final t = glassTransparency.clamp(0.0, 1.0);
    final n = NeutralTones.forAccent(accent);
    final ink = n.shadowInk;
    const white = Color(0xFFFFFFFF);
    final disp = liquid && liquidDispersion
        ? accent.seed.withValues(alpha: 0.16)
        : Colors.transparent;

    final chromeAlpha = liquid
        ? lerpDouble(0.76, 0.12, t)!
        : lerpDouble(0.88, 0.28, t)!;
    final sheetAlpha = liquid
        ? lerpDouble(0.92, 0.40, t)!
        : lerpDouble(0.94, 0.46, t)!;
    final cardAlpha = liquid
        ? lerpDouble(0.84, 0.22, t)!
        : lerpDouble(0.86, 0.30, t)!;
    final pillAlpha = liquid
        ? lerpDouble(0.78, 0.18, t)!
        : lerpDouble(0.82, 0.26, t)!;
    final chromeBlurPx = lerpDouble(6.2, 2.2, t)!;
    final sheetBlurSigma = lerpDouble(26.0, 14.0, t)!;

    return DshSurfaces(
      backdropTop: n.mistTop,
      backdropBottom: n.mistBottom,
      glowPrimary: accent.glow.withValues(alpha: liquid ? 0.56 : 0.42),
      glowSecondary: accent.haze.withValues(alpha: liquid ? 0.50 : 0.38),
      userBubble: accent.bubble,
      onUserBubble: n.ink,
      scrim: n.scrim.withValues(alpha: liquid ? 0.16 : 0.32),
      accent: accent,
      glassStyle: style,
      glassTransparency: t,
      liquidDispersion: liquidDispersion,
      liquidIntensity: liquidIntensity,
      reducedGlass: reducedGlass,
      chrome: liquid
          ? GlassStyle(
              fill: white.withValues(alpha: chromeAlpha),
              fallbackFill: n.mistLowest.withValues(alpha: 0.96),
              hairline: ink.withValues(alpha: 0.08),
              hairlineWidth: 0.7,
              rim: white.withValues(alpha: 0.96),
              rimSecondary: white.withValues(alpha: 0.62),
              innerGlow: white.withValues(alpha: 0.46),
              innerShadow: ink.withValues(alpha: 0.045),
              dispersionTint: disp,
              blurSigma: lerpDouble(20.0, 9.0, t)!,
              saturation: 1.48,
              optics: LiquidGlassOptics(
                refractionHeight: 13,
                refractionAmount: 22,
                depthEffect: 0.42,
                chromaticAberration: 0.95,
                blurRadius: chromeBlurPx,
                vibrancyBrightness: 0.035,
                causticStrength: 0.44,
              ),
              shadows: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.10),
                  blurRadius: 26,
                  offset: const Offset(0, 10),
                ),
                BoxShadow(
                  color: ink.withValues(alpha: 0.06),
                  blurRadius: 4,
                  offset: const Offset(0, 1.5),
                ),
              ],
            )
          : GlassStyle(
              fill: white.withValues(alpha: chromeAlpha),
              fallbackFill: n.mistLowest.withValues(alpha: 0.96),
              hairline: ink.withValues(alpha: 0.08),
              rim: white.withValues(alpha: 0.85),
              blurSigma: lerpDouble(22.0, 11.0, t)!,
              saturation: 1.3,
              shadows: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.08),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: ink.withValues(alpha: 0.05),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
      // Large sheets/drawers use native hardware separable Gaussian blur +
      // Liquid Glass Fresnel rims (zero sparse-ring ghosting or nested-shader artifacts).
      sheet: liquid
          ? GlassStyle(
              fill: n.mistLow.withValues(alpha: sheetAlpha),
              fallbackFill: n.mistLow,
              hairline: ink.withValues(alpha: 0.075),
              hairlineWidth: 0.7,
              rim: white.withValues(alpha: 0.96),
              rimSecondary: white.withValues(alpha: 0.42),
              innerGlow: white.withValues(alpha: 0.34),
              innerShadow: ink.withValues(alpha: 0.035),
              dispersionTint: liquidDispersion
                  ? accent.seed.withValues(alpha: 0.12)
                  : Colors.transparent,
              blurSigma: sheetBlurSigma,
              saturation: 1.45,
              shadows: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.12),
                  blurRadius: 34,
                  offset: const Offset(0, 10),
                ),
              ],
            )
          : GlassStyle(
              fill: n.mistLow.withValues(alpha: sheetAlpha),
              fallbackFill: n.mistLow,
              hairline: ink.withValues(alpha: 0.07),
              rim: white.withValues(alpha: 0.90),
              blurSigma: sheetBlurSigma,
              saturation: 1.4,
              shadows: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.10),
                  blurRadius: 32,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
      card: liquid
          ? GlassStyle(
              fill: white.withValues(alpha: cardAlpha),
              fallbackFill: white.withValues(alpha: 0.78),
              hairline: ink.withValues(alpha: 0.065),
              hairlineWidth: 0.65,
              rim: white.withValues(alpha: 0.94),
              rimSecondary: white.withValues(alpha: 0.46),
              innerGlow: white.withValues(alpha: 0.34),
              innerShadow: ink.withValues(alpha: 0.025),
              dispersionTint: liquidDispersion
                  ? accent.seed.withValues(alpha: 0.08)
                  : Colors.transparent,
              shadows: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.05),
                  blurRadius: 16,
                  offset: const Offset(0, 5),
                ),
              ],
            )
          : GlassStyle(
              fill: white.withValues(alpha: cardAlpha),
              fallbackFill: white.withValues(alpha: 0.72),
              hairline: ink.withValues(alpha: 0.06),
              rim: white.withValues(alpha: 0.70),
            ),
      pill: liquid
          ? GlassStyle(
              fill: white.withValues(alpha: pillAlpha),
              fallbackFill: white.withValues(alpha: 0.72),
              hairline: ink.withValues(alpha: 0.075),
              hairlineWidth: 0.65,
              rim: white.withValues(alpha: 0.94),
              rimSecondary: white.withValues(alpha: 0.50),
              innerGlow: white.withValues(alpha: 0.36),
              dispersionTint: liquidDispersion
                  ? accent.seed.withValues(alpha: 0.10)
                  : Colors.transparent,
              shadows: [
                BoxShadow(
                  color: ink.withValues(alpha: 0.045),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            )
          : GlassStyle(
              fill: white.withValues(alpha: pillAlpha),
              fallbackFill: white.withValues(alpha: 0.66),
              hairline: ink.withValues(alpha: 0.07),
              rim: white.withValues(alpha: 0.75),
            ),
    );
  }

  /// 深色：深海石板渐变 + 液态烟灰玻璃 / 柔雾烟灰玻璃。
  factory DshSurfaces.dark(
    AppAccent accent, {
    bool blurEnabled = true,
    GlassMaterialStyle? glassStyle,
    double glassTransparency = 1.0,
    bool liquidDispersion = false,
    double liquidIntensity = 0.7,
    bool reducedGlass = false,
  }) {
    final style =
        glassStyle ??
        (blurEnabled ? GlassMaterialStyle.liquid : GlassMaterialStyle.solid);
    final liquid = style == GlassMaterialStyle.liquid;
    final t = glassTransparency.clamp(0.0, 1.0);
    final n = NeutralTones.forAccent(accent);
    const white = Color(0xFFFFFFFF);
    const black = Color(0xFF000000);
    final smoke = n.smoke;
    final disp = liquid && liquidDispersion
        ? accent.seedDark.withValues(alpha: 0.22)
        : Colors.transparent;

    final chromeAlpha = liquid
        ? lerpDouble(0.80, 0.16, t)!
        : lerpDouble(0.90, 0.32, t)!;
    final sheetAlpha = liquid
        ? lerpDouble(0.94, 0.44, t)!
        : lerpDouble(0.95, 0.52, t)!;
    final cardAlpha = liquid
        ? lerpDouble(0.16, 0.035, t)!
        : lerpDouble(0.14, 0.03, t)!;
    final pillAlpha = liquid
        ? lerpDouble(0.20, 0.045, t)!
        : lerpDouble(0.16, 0.035, t)!;
    final chromeBlurPx = lerpDouble(6.5, 2.4, t)!;
    final sheetBlurSigma = lerpDouble(26.0, 14.0, t)!;

    return DshSurfaces(
      backdropTop: n.nightTop,
      backdropBottom: n.nightBottom,
      glowPrimary: accent.glowDark.withValues(alpha: liquid ? 0.40 : 0.28),
      glowSecondary: accent.hazeDark.withValues(alpha: liquid ? 0.34 : 0.24),
      userBubble: accent.bubbleDark,
      onUserBubble: n.paper,
      scrim: black.withValues(alpha: liquid ? 0.34 : 0.48),
      accent: accent,
      glassStyle: style,
      glassTransparency: t,
      liquidDispersion: liquidDispersion,
      liquidIntensity: liquidIntensity,
      reducedGlass: reducedGlass,
      chrome: liquid
          ? GlassStyle(
              fill: smoke.withValues(alpha: chromeAlpha),
              fallbackFill: smoke.withValues(alpha: 0.97),
              hairline: white.withValues(alpha: 0.12),
              hairlineWidth: 0.7,
              rim: white.withValues(alpha: 0.44),
              rimSecondary: white.withValues(alpha: 0.22),
              innerGlow: white.withValues(alpha: 0.14),
              innerShadow: black.withValues(alpha: 0.24),
              dispersionTint: disp,
              blurSigma: lerpDouble(20.0, 9.0, t)!,
              saturation: 1.34,
              optics: LiquidGlassOptics(
                refractionHeight: 13,
                refractionAmount: 22,
                depthEffect: 0.42,
                chromaticAberration: 0.95,
                blurRadius: chromeBlurPx,
                vibrancyBrightness: 0.028,
                causticStrength: 0.26,
              ),
              shadows: [
                BoxShadow(
                  color: black.withValues(alpha: 0.42),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
                BoxShadow(
                  color: black.withValues(alpha: 0.28),
                  blurRadius: 4,
                  offset: const Offset(0, 1.5),
                ),
              ],
            )
          : GlassStyle(
              fill: smoke.withValues(alpha: chromeAlpha),
              fallbackFill: smoke.withValues(alpha: 0.97),
              hairline: white.withValues(alpha: 0.09),
              rim: white.withValues(alpha: 0.12),
              blurSigma: lerpDouble(22.0, 11.0, t)!,
              saturation: 1.2,
              shadows: [
                BoxShadow(
                  color: black.withValues(alpha: 0.35),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: black.withValues(alpha: 0.25),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
      sheet: liquid
          ? GlassStyle(
              fill: n.sheetDark.withValues(alpha: sheetAlpha),
              fallbackFill: n.sheetDark,
              hairline: white.withValues(alpha: 0.11),
              hairlineWidth: 0.7,
              rim: white.withValues(alpha: 0.36),
              rimSecondary: white.withValues(alpha: 0.16),
              innerGlow: white.withValues(alpha: 0.10),
              innerShadow: black.withValues(alpha: 0.22),
              dispersionTint: liquidDispersion
                  ? accent.seedDark.withValues(alpha: 0.16)
                  : Colors.transparent,
              blurSigma: sheetBlurSigma,
              saturation: 1.28,
              shadows: [
                BoxShadow(
                  color: black.withValues(alpha: 0.44),
                  blurRadius: 34,
                  offset: const Offset(0, 10),
                ),
              ],
            )
          : GlassStyle(
              fill: n.sheetDark.withValues(alpha: sheetAlpha),
              fallbackFill: n.sheetDark,
              hairline: white.withValues(alpha: 0.08),
              rim: white.withValues(alpha: 0.10),
              blurSigma: sheetBlurSigma,
              saturation: 1.2,
              shadows: [
                BoxShadow(
                  color: black.withValues(alpha: 0.40),
                  blurRadius: 32,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
      card: liquid
          ? GlassStyle(
              fill: white.withValues(alpha: cardAlpha),
              fallbackFill: white.withValues(alpha: 0.08),
              hairline: white.withValues(alpha: 0.10),
              hairlineWidth: 0.65,
              rim: white.withValues(alpha: 0.28),
              rimSecondary: white.withValues(alpha: 0.12),
              innerGlow: white.withValues(alpha: 0.08),
              innerShadow: black.withValues(alpha: 0.18),
              dispersionTint: liquidDispersion
                  ? accent.seedDark.withValues(alpha: 0.10)
                  : Colors.transparent,
              shadows: [
                BoxShadow(
                  color: black.withValues(alpha: 0.22),
                  blurRadius: 16,
                  offset: const Offset(0, 5),
                ),
              ],
            )
          : GlassStyle(
              fill: white.withValues(alpha: cardAlpha),
              fallbackFill: white.withValues(alpha: 0.06),
              hairline: white.withValues(alpha: 0.07),
              rim: white.withValues(alpha: 0.06),
            ),
      pill: liquid
          ? GlassStyle(
              fill: white.withValues(alpha: pillAlpha),
              fallbackFill: white.withValues(alpha: 0.09),
              hairline: white.withValues(alpha: 0.12),
              hairlineWidth: 0.65,
              rim: white.withValues(alpha: 0.32),
              rimSecondary: white.withValues(alpha: 0.14),
              innerGlow: white.withValues(alpha: 0.10),
              dispersionTint: liquidDispersion
                  ? accent.seedDark.withValues(alpha: 0.13)
                  : Colors.transparent,
              shadows: [
                BoxShadow(
                  color: black.withValues(alpha: 0.18),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            )
          : GlassStyle(
              fill: white.withValues(alpha: pillAlpha),
              fallbackFill: white.withValues(alpha: 0.07),
              hairline: white.withValues(alpha: 0.08),
              rim: white.withValues(alpha: 0.08),
            ),
    );
  }

  @override
  DshSurfaces copyWith({
    Color? backdropTop,
    Color? backdropBottom,
    Color? glowPrimary,
    Color? glowSecondary,
    Color? userBubble,
    Color? onUserBubble,
    Color? scrim,
    GlassStyle? chrome,
    GlassStyle? sheet,
    GlassStyle? card,
    GlassStyle? pill,
    AppAccent? accent,
    bool? blurEnabled,
    GlassMaterialStyle? glassStyle,
    double? glassTransparency,
    bool? liquidDispersion,
    double? liquidIntensity,
    bool? reducedGlass,
  }) {
    final resolvedStyle =
        glassStyle ??
        (blurEnabled == null
            ? this.glassStyle
            : (blurEnabled
                  ? (this.glassStyle == GlassMaterialStyle.solid
                        ? GlassMaterialStyle.liquid
                        : this.glassStyle)
                  : GlassMaterialStyle.solid));
    return DshSurfaces(
      backdropTop: backdropTop ?? this.backdropTop,
      backdropBottom: backdropBottom ?? this.backdropBottom,
      glowPrimary: glowPrimary ?? this.glowPrimary,
      glowSecondary: glowSecondary ?? this.glowSecondary,
      userBubble: userBubble ?? this.userBubble,
      onUserBubble: onUserBubble ?? this.onUserBubble,
      scrim: scrim ?? this.scrim,
      chrome: chrome ?? this.chrome,
      sheet: sheet ?? this.sheet,
      card: card ?? this.card,
      pill: pill ?? this.pill,
      accent: accent ?? this.accent,
      glassStyle: resolvedStyle,
      glassTransparency: glassTransparency ?? this.glassTransparency,
      liquidDispersion: liquidDispersion ?? this.liquidDispersion,
      liquidIntensity: liquidIntensity ?? this.liquidIntensity,
      reducedGlass: reducedGlass ?? this.reducedGlass,
    );
  }

  @override
  DshSurfaces lerp(DshSurfaces? other, double t) {
    if (other is! DshSurfaces) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return DshSurfaces(
      backdropTop: mix(backdropTop, other.backdropTop),
      backdropBottom: mix(backdropBottom, other.backdropBottom),
      glowPrimary: mix(glowPrimary, other.glowPrimary),
      glowSecondary: mix(glowSecondary, other.glowSecondary),
      userBubble: mix(userBubble, other.userBubble),
      onUserBubble: mix(onUserBubble, other.onUserBubble),
      scrim: mix(scrim, other.scrim),
      chrome: GlassStyle.lerp(chrome, other.chrome, t),
      sheet: GlassStyle.lerp(sheet, other.sheet, t),
      card: GlassStyle.lerp(card, other.card, t),
      pill: GlassStyle.lerp(pill, other.pill, t),
      accent: t < 0.5 ? accent : other.accent,
      glassStyle: t < 0.5 ? glassStyle : other.glassStyle,
      glassTransparency: lerpDouble(
        glassTransparency,
        other.glassTransparency,
        t,
      )!,
      liquidDispersion: t < 0.5 ? liquidDispersion : other.liquidDispersion,
      liquidIntensity: lerpDouble(liquidIntensity, other.liquidIntensity, t)!,
      reducedGlass: t < 0.5 ? reducedGlass : other.reducedGlass,
    );
  }
}
