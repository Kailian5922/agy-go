// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'accent.dart';
import 'app_icons.dart';
import 'ink_glow.dart';
import 'page_transitions.dart';
import 'palette.dart';
import 'semantic_colors.dart';
import 'shapes.dart';
import 'squircle.dart';
import 'surfaces.dart';
import 'typography.dart';

ThemeData buildLightTheme({
  AppAccent accent = AppAccent.mist,
  bool glassBlur = true,
  GlassMaterialStyle? glassStyle,
  double glassTransparency = 1.0,
  bool liquidDispersion = false,
  double liquidIntensity = 0.7,
  bool reducedGlass = false,
  Locale? glyphLocale,
  bool instantPages = false,
  bool fluid = true,
}) => _build(
  DshPalette.lightScheme(accent),
  DshColors.forAccent(Brightness.light, accent),
  DshSurfaces.light(
    accent,
    blurEnabled: glassBlur,
    glassStyle: glassStyle,
    glassTransparency: glassTransparency,
    liquidDispersion: liquidDispersion,
    liquidIntensity: liquidIntensity,
    reducedGlass: reducedGlass,
  ),
  glyphLocale,
  instantPages,
  fluid,
);

ThemeData buildDarkTheme({
  AppAccent accent = AppAccent.mist,
  bool glassBlur = true,
  GlassMaterialStyle? glassStyle,
  double glassTransparency = 1.0,
  bool liquidDispersion = false,
  double liquidIntensity = 0.7,
  bool reducedGlass = false,
  Locale? glyphLocale,
  bool instantPages = false,
  bool fluid = true,
}) => _build(
  DshPalette.darkScheme(accent),
  DshColors.forAccent(Brightness.dark, accent),
  DshSurfaces.dark(
    accent,
    blurEnabled: glassBlur,
    glassStyle: glassStyle,
    glassTransparency: glassTransparency,
    liquidDispersion: liquidDispersion,
    liquidIntensity: liquidIntensity,
    reducedGlass: reducedGlass,
  ),
  glyphLocale,
  instantPages,
  fluid,
);

SystemUiOverlayStyle dshSystemOverlay(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness:
        dark ? Brightness.light : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
    systemStatusBarContrastEnforced: false,
  );
}

ThemeData _build(
  ColorScheme scheme,
  DshColors colors,
  DshSurfaces surfaces,
  Locale? glyphLocale,
  bool instantPages,
  bool fluid,
) {
  final pages = instantPages
      ? const AppPageTransitionsBuilder.instant()
      : fluid
      ? const AppPageTransitionsBuilder.fluid()
      : const AppPageTransitionsBuilder();
  final transitions = PageTransitionsTheme(
    builders: {for (final platform in TargetPlatform.values) platform: pages},
  );

  final isDark = scheme.brightness == Brightness.dark;
  final hairline = scheme.outlineVariant;
  final lightKnob = isDark ? scheme.onSurface : Colors.white;
  final knobBlends = contrastRatio(lightKnob, scheme.primary) < 1.6;
  final onKnob = knobBlends ? scheme.onPrimary : lightKnob;
  final checkOn = knobBlends
      ? scheme.primary
      : (isDark ? scheme.inversePrimary : scheme.primary);
  final textTheme = AppType.withGlyphLocale(
    AppType.tracked(AppType.textTheme),
    glyphLocale,
  ).apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);

  final fieldFill = surfaces.card.fallbackFill;
  final popupFill =
      isDark ? scheme.surfaceContainerHigh : scheme.surfaceContainerLowest;

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    textTheme: textTheme,
    extensions: [colors, surfaces],
    pageTransitionsTheme: transitions,
    visualDensity: VisualDensity.standard,
    splashFactory: fluid
        ? AppInkGlow.splashFactory
        : (defaultTargetPlatform == TargetPlatform.iOS
              ? NoSplash.splashFactory
              : null),
    splashColor: scheme.primary.withValues(alpha: 0.08),
    highlightColor: scheme.primary.withValues(alpha: 0.04),
    hoverColor: scheme.onSurface.withValues(alpha: 0.04),
    focusColor: scheme.primary.withValues(alpha: 0.12),
    iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 22),
    appBarTheme: AppBarThemeData(
      backgroundColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      titleTextStyle: textTheme.titleMedium?.copyWith(fontSize: 17),
      systemOverlayStyle: dshSystemOverlay(scheme.brightness),
    ),
    cardTheme: CardThemeData(
      color: surfaces.card.fill,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: AppShape.outlined(hairline, radius: AppShape.md, width: 0.5),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: fieldFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: scheme.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: hairline),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: scheme.error, width: 1.6),
      ),
      hintStyle: TextStyle(color: colors.textTertiary),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      floatingLabelStyle: TextStyle(color: scheme.primary),
      helperStyle: TextStyle(color: colors.textTertiary),
      prefixIconColor: scheme.onSurfaceVariant,
      suffixIconColor: scheme.onSurfaceVariant,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 50),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        elevation: 0,
        shape: AppShape.card,
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(64, 50),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        elevation: 0,
        backgroundColor: fieldFill,
        foregroundColor: scheme.onSurface,
        shape: AppShape.outlined(hairline, radius: AppShape.md, width: 1),
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 50),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        foregroundColor: scheme.onSurface,
        shape: AppShape.card,
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
      ).copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: scheme.outline.withValues(
              alpha: states.contains(WidgetState.disabled) ? 0.2 : 0.4,
            ),
          ),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 40),
        foregroundColor: scheme.primary,
        shape: Squircle.border(AppShape.sm),
        textStyle: textTheme.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        foregroundColor: scheme.onSurfaceVariant,
      ),
    ),
    chipTheme: ChipThemeData(
      shape: Squircle.border(AppShape.sm),
      side: BorderSide(color: hairline),
      backgroundColor: fieldFill,
      selectedColor: scheme.primaryContainer,
      checkmarkColor: scheme.onPrimaryContainer,
      labelStyle: textTheme.labelMedium?.copyWith(color: scheme.onSurface),
      secondaryLabelStyle: textTheme.labelMedium?.copyWith(
        color: scheme.onPrimaryContainer,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    dialogTheme: DialogThemeData(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
      elevation: 0,
      backgroundColor: surfaces.isLiquidGlass
          ? popupFill.withValues(alpha: isDark ? 0.92 : 0.94)
          : popupFill,
      surfaceTintColor: Colors.transparent,
      barrierColor: surfaces.scrim,
      shape: AppShape.outlined(
        surfaces.isLiquidGlass ? surfaces.sheet.rim.withValues(alpha: isDark ? 0.28 : 0.72) : hairline,
        radius: AppShape.xl,
        width: surfaces.isLiquidGlass ? 0.85 : 0.5,
      ),
      titleTextStyle: textTheme.headlineSmall,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surfaces.sheet.fallbackFill,
      modalBackgroundColor: surfaces.sheet.fallbackFill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      modalBarrierColor: surfaces.scrim,
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.35),
      dragHandleSize: const Size(36, 4),
      clipBehavior: Clip.antiAlias,
      shape: AppShape.sheet,
      showDragHandle: true,
    ),
    snackBarTheme: SnackBarThemeData(
      elevation: 0,
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      actionTextColor: scheme.inversePrimary,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      shape: AppShape.card,
    ),
    dividerTheme: DividerThemeData(color: hairline, thickness: 0.5, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withValues(alpha: 0.16),
      circularTrackColor: scheme.primary.withValues(alpha: 0.16),
      stopIndicatorColor: scheme.primary,
      linearMinHeight: 4,
      borderRadius: AppShape.radiusXs,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      titleTextStyle: textTheme.bodyLarge,
      subtitleTextStyle: textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      selectedColor: scheme.onPrimaryContainer,
      selectedTileColor: scheme.primaryContainer,
      minVerticalPadding: 10,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      shape: AppShape.card,
    ),
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith(
        (states) => Icon(
          AppIcons.selected,
          size: 14,
          color: states.contains(WidgetState.selected)
              ? checkOn.withValues(
                  alpha: states.contains(WidgetState.disabled) ? 0.5 : 1,
                )
              : Colors.transparent,
        ),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      trackColor: WidgetStateProperty.resolveWith((states) {
        final disabled = states.contains(WidgetState.disabled);
        if (states.contains(WidgetState.selected)) {
          return scheme.primary.withValues(alpha: disabled ? 0.38 : 1);
        }
        return scheme.onSurface.withValues(alpha: disabled ? 0.09 : 0.22);
      }),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final knob = states.contains(WidgetState.selected) ? onKnob : lightKnob;
        if (!states.contains(WidgetState.disabled)) return knob;
        return knob.withValues(alpha: isDark ? 0.5 : 0.8);
      }),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: AppShape.radiusSm,
      ),
      textStyle: textTheme.bodySmall?.copyWith(color: scheme.onInverseSurface),
      waitDuration: const Duration(milliseconds: 400),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: isDark ? 0.28 : 0.24),
      selectionHandleColor: scheme.primary,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(
        scheme.onSurfaceVariant.withValues(alpha: 0.35),
      ),
      radius: const Radius.circular(999),
      thickness: const WidgetStatePropertyAll(4),
      crossAxisMargin: 2,
    ),
  );
}
