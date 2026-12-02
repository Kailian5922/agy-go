import 'package:agy_go/state/settings_state.dart';
import 'package:agy_go/ui/common/search_capsule.dart';
import 'package:agy_go/ui/common/segmented_pill.dart';
import 'package:agy_go/ui/settings/settings_screen.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('GlassMaterialStyle & DshSurfaces optics', () {
    test('GlassMaterialStyle.parse handles all modes and legacy blur flag', () {
      expect(GlassMaterialStyle.parse('liquid'), GlassMaterialStyle.liquid);
      expect(GlassMaterialStyle.parse('frosted'), GlassMaterialStyle.frosted);
      expect(GlassMaterialStyle.parse('mist'), GlassMaterialStyle.frosted);
      expect(GlassMaterialStyle.parse('solid'), GlassMaterialStyle.solid);
      expect(
        GlassMaterialStyle.parse(null, fallbackBlur: true),
        GlassMaterialStyle.liquid,
      );
      expect(
        GlassMaterialStyle.parse(null, fallbackBlur: false),
        GlassMaterialStyle.solid,
      );
    });

    test('DshSurfaces exposes Liquid Glass optics only in liquid mode', () {
      final lightLiquid = DshSurfaces.light(
        AppAccent.mist,
        glassStyle: GlassMaterialStyle.liquid,
        liquidDispersion: true,
        liquidIntensity: 1.2,
      );
      expect(lightLiquid.isLiquidGlass, isTrue);
      expect(lightLiquid.blurEnabled, isTrue);
      expect(lightLiquid.chrome.optics.enabled, isTrue);
      expect(lightLiquid.sheet.optics.enabled, isTrue);
      expect(lightLiquid.card.optics.enabled, isFalse);
      expect(lightLiquid.chrome.rimSecondary.a, greaterThan(0));
      expect(lightLiquid.chrome.dispersionTint.a, greaterThan(0));
      expect(lightLiquid.liquidIntensity, closeTo(1.2, 1e-6));

      final darkFrosted = DshSurfaces.dark(
        AppAccent.dusk,
        glassStyle: GlassMaterialStyle.frosted,
      );
      expect(darkFrosted.isLiquidGlass, isFalse);
      expect(darkFrosted.blurEnabled, isTrue);
      expect(darkFrosted.chrome.optics.enabled, isFalse);
      expect(darkFrosted.chrome.rimSecondary.a, equals(0));

      final solid = DshSurfaces.light(AppAccent.mist, blurEnabled: false);
      expect(solid.glassStyle, GlassMaterialStyle.solid);
      expect(solid.blurEnabled, isFalse);
      expect(solid.isLiquidGlass, isFalse);

      final lerped = lightLiquid.lerp(darkFrosted, 0.5);
      expect(lerped.chrome.optics.refractionAmount, greaterThan(0));
    });

    test('SettingsController persists Liquid Glass style, dispersion & intensity', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Wait for initial async _load().
      container.read(settingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final notifier = container.read(settingsProvider.notifier);
      expect(container.read(settingsProvider).glassStyle, GlassMaterialStyle.liquid);
      expect(container.read(settingsProvider).liquidDispersion, isTrue);
      expect(container.read(settingsProvider).liquidIntensity, closeTo(1.0, 1e-6));

      await notifier.setLiquidDispersion(false);
      await notifier.setLiquidIntensity(1.4);
      await notifier.setGlassStyle(GlassMaterialStyle.frosted);

      final updated = container.read(settingsProvider);
      expect(updated.glassStyle, GlassMaterialStyle.frosted);
      expect(updated.glassBlur, isTrue);
      expect(updated.liquidDispersion, isFalse);
      expect(updated.liquidIntensity, closeTo(1.4, 1e-6));

      await notifier.setGlassBlur(false);
      expect(container.read(settingsProvider).glassStyle, GlassMaterialStyle.solid);
      expect(container.read(settingsProvider).glassBlur, isFalse);

      // Re-open container to verify SharedPreferences reload.
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      container2.read(settingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final reloaded = container2.read(settingsProvider);
      expect(reloaded.glassStyle, GlassMaterialStyle.solid);
      expect(reloaded.liquidDispersion, isFalse);
      expect(reloaded.liquidIntensity, closeTo(1.4, 1e-6));
    });
  });

  group('Liquid Glass widget rendering', () {
    testWidgets('GlassSurface renders all tiers cleanly across modes and brightness', (
      tester,
    ) async {
      for (final style in GlassMaterialStyle.values) {
        for (final dark in [false, true]) {
          final theme = dark
              ? buildDarkTheme(accent: AppAccent.mist, glassStyle: style)
              : buildLightTheme(accent: AppAccent.mist, glassStyle: style);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: AppBackdrop(
                child: Scaffold(
                  backgroundColor: Colors.transparent,
                  body: Column(
                    children: [
                      const GlassSurface(
                        tier: GlassTier.chrome,
                        stadium: true,
                        padding: EdgeInsets.all(10),
                        child: Text('chrome-pill'),
                      ),
                      const GlassSurface(
                        tier: GlassTier.chrome,
                        circle: true,
                        child: SizedBox.square(dimension: 40, child: Icon(AppIcons.add)),
                      ),
                      const GlassSurface(
                        tier: GlassTier.sheet,
                        padding: EdgeInsets.all(10),
                        child: Text('sheet-surface'),
                      ),
                      const GlassSurface(
                        tier: GlassTier.card,
                        padding: EdgeInsets.all(10),
                        child: Text('card-surface'),
                      ),
                      const GlassSurface(
                        tier: GlassTier.pill,
                        padding: EdgeInsets.all(8),
                        child: Text('pill-surface'),
                      ),
                      SegmentedPill<int>(
                        segments: const [
                          PillSegment(0, 'A'),
                          PillSegment(1, 'B'),
                        ],
                        selected: 0,
                        onChanged: (_) {},
                      ),
                      SearchCapsuleButton(hint: '搜索测试', onTap: () {}),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(find.text('chrome-pill'), findsOneWidget);
          expect(find.text('sheet-surface'), findsOneWidget);
          expect(find.text('card-surface'), findsOneWidget);
          expect(find.text('pill-surface'), findsOneWidget);
        }
      }
    });

    testWidgets('AppearancePage renders live Liquid Glass preview and switches modes', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, ref, _) {
              final s = ref.watch(settingsProvider);
              return MaterialApp(
                theme: buildLightTheme(
                  accent: AppAccent.fromId(s.accent),
                  glassStyle: s.glassStyle,
                  liquidDispersion: s.liquidDispersion,
                  liquidIntensity: s.liquidIntensity,
                ),
                home: const AppearancePage(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('liquid-glass-preview')), findsOneWidget);
      expect(find.text('玻璃材质与光学（Liquid Glass）'), findsOneWidget);
      expect(find.text('边缘棱镜色散'), findsOneWidget);
      expect(find.text('折射与高光强度'), findsOneWidget);

      // Drag the floating preview capsule to verify gesture + repaint stability.
      await tester.drag(find.text('拖动胶囊体验实时透镜折射'), const Offset(28, 12));
      await tester.pump();

      final stylePill = find.byType(SegmentedPill<GlassMaterialStyle>);
      expect(stylePill, findsOneWidget);

      // Switch to Frosted mode — liquid-only controls collapse cleanly.
      final frostedBtn = find.descendant(
        of: stylePill,
        matching: find.text('柔雾磨砂'),
      );
      await tester.ensureVisible(frostedBtn);
      await tester.tap(frostedBtn);
      await tester.pumpAndSettle();
      expect(find.text('边缘棱镜色散'), findsNothing);

      // Switch back to Liquid Glass mode.
      final liquidBtn = find.descendant(
        of: stylePill,
        matching: find.text('液态玻璃'),
      );
      await tester.ensureVisible(liquidBtn);
      await tester.tap(liquidBtn);
      await tester.pumpAndSettle();
      expect(find.text('边缘棱镜色散'), findsOneWidget);
    });
  });
}
