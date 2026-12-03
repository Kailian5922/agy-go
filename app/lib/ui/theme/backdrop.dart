// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'feather.dart';
import 'prism_aurora.dart';
import 'surfaces.dart';

/// Propagates the user's custom wallpaper image and opacity to every
/// [AppBackdrop] across the entire app (home shell, all secondary [AppPage]
/// routes, terminal, etc.) without triggering theme rebuilds.
class AppWallpaperScope extends InheritedWidget {
  const AppWallpaperScope({
    super.key,
    required this.path,
    required this.opacity,
    required super.child,
  });

  final String? path;
  final double opacity;

  static AppWallpaperScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppWallpaperScope>();

  @override
  bool updateShouldNotify(AppWallpaperScope oldWidget) =>
      oldWidget.path != path || oldWidget.opacity != opacity;
}

/// Full-screen Mist Glass backdrop: vertical low-chroma mist/night gradient plus
/// two subtle ambient corner glows (optional homepage flowing prism aurora in
/// no-wallpaper mode, or custom wallpaper under a mist scrim) so frosted
/// chrome/sheet glass picks up soft colour.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({
    super.key,
    required this.child,
    this.glow = true,
    this.wallpaperPath,
    this.wallpaperOpacity,
    this.prismAurora = false,
    this.prismMode = PrismAuroraMode.welcome,
  });

  final Widget child;
  final bool glow;
  final String? wallpaperPath;
  final double? wallpaperOpacity;

  /// Enables the bottom-anchored volumetric fBm horizon aurora & curved
  /// perspective halftone dot-matrix wave when no custom wallpaper is active.
  final bool prismAurora;
  final PrismAuroraMode prismMode;

  @override
  Widget build(BuildContext context) {
    final s = DshSurfaces.of(context);
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final scope = AppWallpaperScope.maybeOf(context);
    final resolvedPath = wallpaperPath ?? scope?.path;
    final resolvedOpacity = wallpaperOpacity ?? scope?.opacity ?? 0.22;
    final hasWallpaper = resolvedPath != null && resolvedPath.isNotEmpty;
    final showPrismAurora = prismAurora && !hasWallpaper;
    final topColor = showPrismAurora && isDark
        ? Color.lerp(s.backdropTop, const Color(0xFF12131A), 0.55)!
        : s.backdropTop;
    final bottomColor = showPrismAurora && isDark
        ? Color.lerp(s.backdropBottom, const Color(0xFF0E0E12), 0.72)!
        : s.backdropBottom;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _BackdropPainter(
                  top: topColor,
                  bottom: bottomColor,
                  glowPrimary: glow && !showPrismAurora ? s.glowPrimary : null,
                  glowSecondary:
                      glow && !showPrismAurora ? s.glowSecondary : null,
                  liquidAura: glow && s.isLiquidGlass && !showPrismAurora,
                ),
              ),
            ),
          ),
        ),
        if (showPrismAurora)
          Positioned.fill(
            child: PrismAuroraLayer(
              brightness: brightness,
              mode: prismMode,
            ),
          ),
        if (hasWallpaper)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: Image.file(
                  File(resolvedPath),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  opacity: AlwaysStoppedAnimation(
                    resolvedOpacity.clamp(0.05, 0.65),
                  ),
                  cacheWidth: (MediaQuery.sizeOf(context).width *
                          MediaQuery.devicePixelRatioOf(context))
                      .round()
                      .clamp(360, 2160),
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        Material(type: MaterialType.transparency, child: child),
      ],
    );
  }
}

/// Paints the top strip of the page's backdrop feathered smoothly into transparent,
/// keeping scrolled content from clashing with the floating glass header or status bar.
class BackdropVeil extends StatelessWidget {
  const BackdropVeil.top({
    super.key,
    required this.height,
    this.feather = 12,
  });

  final double height;
  final double feather;

  @override
  Widget build(BuildContext context) {
    final s = DshSurfaces.of(context);
    final total = height + feather;
    // In Liquid Glass mode, keep the top veil semi-translucent so scrolling
    // content visibly glides beneath floating chrome pills and refracts cleanly.
    final veilColor = s.isLiquidGlass
        ? s.backdropTop.withValues(alpha: 0.56)
        : s.backdropTop;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: total,
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: featherFade(
                color: veilColor,
                height: total,
                solidUntil: s.isLiquidGlass ? height * 0.45 : height,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({
    required this.top,
    required this.bottom,
    this.glowPrimary,
    this.glowSecondary,
    this.liquidAura = false,
  });

  final Color top;
  final Color bottom;
  final Color? glowPrimary;
  final Color? glowSecondary;
  final bool liquidAura;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ).createShader(rect),
    );
    final longest = size.longestSide;
    if (glowPrimary case final color?) {
      _glow(canvas, Offset(size.width * 0.92, 0), longest * 0.62, color);
      if (liquidAura) {
        // Subtle mid-left caustic ambient orb so scrolling glass chrome bends rich tone.
        _glow(
          canvas,
          Offset(size.width * 0.12, size.height * 0.36),
          longest * 0.44,
          color.withValues(alpha: color.a * 0.52),
        );
      }
    }
    if (glowSecondary case final color?) {
      _glow(canvas, Offset(0, size.height), longest * 0.55, color);
      if (liquidAura) {
        _glow(
          canvas,
          Offset(size.width * 0.88, size.height * 0.78),
          longest * 0.42,
          color.withValues(alpha: color.a * 0.55),
        );
      }
    }
  }

  void _glow(Canvas canvas, Offset center, double radius, Color color) {
    final bounds = Rect.fromCircle(center: center, radius: radius);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
          stops: const [0, 1],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.top != top ||
      old.bottom != bottom ||
      old.glowPrimary != glowPrimary ||
      old.glowSecondary != glowSecondary ||
      old.liquidAura != liquidAura;
}
