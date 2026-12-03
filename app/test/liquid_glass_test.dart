import 'package:agy_go/app.dart';
import 'package:agy_go/state/settings_state.dart';
import 'package:agy_go/ui/common/liquid_controls.dart';
import 'package:agy_go/ui/common/search_capsule.dart';
import 'package:agy_go/ui/common/segmented_pill.dart';
import 'package:agy_go/ui/settings/settings_screen.dart';
import 'package:agy_go/ui/shell/home_shell.dart';
import 'package:agy_go/ui/shell/page_frame.dart';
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

    test('DshSurfaces exposes Liquid Glass optics on chrome and scales fill with glassTransparency', () {
      final lightLiquid = DshSurfaces.light(
        AppAccent.mist,
        glassStyle: GlassMaterialStyle.liquid,
        glassTransparency: 0.2,
        liquidDispersion: true,
        liquidIntensity: 1.2,
      );
      final lightCrystal = DshSurfaces.light(
        AppAccent.mist,
        glassStyle: GlassMaterialStyle.liquid,
        glassTransparency: 0.95,
        liquidDispersion: true,
        liquidIntensity: 1.2,
      );
      expect(lightLiquid.isLiquidGlass, isTrue);
      expect(lightLiquid.blurEnabled, isTrue);
      expect(lightLiquid.chrome.optics.enabled, isTrue);
      // Large sheets/drawers use native Gaussian blur (no nested shader) + Fresnel rims.
      expect(lightLiquid.sheet.optics.enabled, isFalse);
      expect(lightLiquid.sheet.blurs, isTrue);
      expect(lightLiquid.sheet.rimSecondary.a, greaterThan(0));
      expect(lightLiquid.card.optics.enabled, isFalse);
      expect(lightLiquid.chrome.rimSecondary.a, greaterThan(0));
      expect(lightLiquid.chrome.dispersionTint.a, greaterThan(0));
      expect(lightLiquid.liquidIntensity, closeTo(1.2, 1e-6));
      // Higher glassTransparency produces clearer (lower alpha) glass across all tiers.
      expect(lightCrystal.chrome.fill.a, lessThan(lightLiquid.chrome.fill.a));
      expect(lightCrystal.sheet.fill.a, lessThan(lightLiquid.sheet.fill.a));
      expect(lightCrystal.card.fill.a, lessThan(lightLiquid.card.fill.a));
      expect(
        lightCrystal.chrome.optics.blurRadius,
        lessThan(lightLiquid.chrome.optics.blurRadius),
      );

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

    test('SettingsController persists Liquid Glass style, transparency, dispersion & intensity', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Wait for initial async _load().
      container.read(settingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final notifier = container.read(settingsProvider.notifier);
      expect(container.read(settingsProvider).glassStyle, GlassMaterialStyle.liquid);
      expect(container.read(settingsProvider).glassTransparency, closeTo(1.0, 1e-6));
      expect(container.read(settingsProvider).liquidDispersion, isFalse);
      expect(container.read(settingsProvider).liquidIntensity, closeTo(0.7, 1e-6));
      expect(container.read(settingsProvider).hideStatusBar, isTrue);
      expect(container.read(settingsProvider).fluidMotion, isTrue);

      await notifier.setGlassTransparency(0.85);
      await notifier.setLiquidDispersion(true);
      await notifier.setLiquidIntensity(1.4);
      await notifier.setGlassStyle(GlassMaterialStyle.frosted);

      final updated = container.read(settingsProvider);
      expect(updated.glassStyle, GlassMaterialStyle.frosted);
      expect(updated.glassBlur, isTrue);
      expect(updated.glassTransparency, closeTo(0.85, 1e-6));
      expect(updated.liquidDispersion, isTrue);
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
      expect(reloaded.glassTransparency, closeTo(0.85, 1e-6));
      expect(reloaded.liquidDispersion, isTrue);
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

    testWidgets('AppearancePage renders live Liquid Glass preview, transparency slider, and switches modes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, ref, _) {
              final s = ref.watch(settingsProvider);
              return MaterialApp(
                theme: buildLightTheme(
                  accent: AppAccent.fromId(s.accent),
                  glassStyle: s.glassStyle,
                  glassTransparency: s.glassTransparency,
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
      expect(find.byKey(const ValueKey('glass-transparency-slider')), findsOneWidget);
      expect(find.text('边缘棱镜色散'), findsOneWidget);

      // Drag the floating preview capsule to verify gesture + repaint stability.
      await tester.drag(find.text('拖动胶囊体验实时透镜折射'), const Offset(28, 12));
      await tester.pump();

      final stylePill = find.byType(SegmentedPill<GlassMaterialStyle>);
      expect(stylePill, findsOneWidget);

      // Switch to Frosted mode — transparency slider remains, liquid-only controls collapse.
      final frostedBtn = find.descendant(
        of: stylePill,
        matching: find.text('柔雾磨砂'),
      );
      await tester.ensureVisible(frostedBtn);
      await tester.tap(frostedBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('glass-transparency-slider')), findsOneWidget);
      expect(find.text('边缘棱镜色散'), findsNothing);

      // Switch to Solid mode — transparency slider hides cleanly.
      final solidBtn = find.descendant(
        of: stylePill,
        matching: find.text('纯色省电'),
      );
      await tester.ensureVisible(solidBtn);
      await tester.tap(solidBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('glass-transparency-slider')), findsNothing);

      // Switch back to Liquid Glass mode.
      final liquidBtn = find.descendant(
        of: stylePill,
        matching: find.text('液态玻璃'),
      );
      await tester.ensureVisible(liquidBtn);
      await tester.tap(liquidBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('glass-transparency-slider')), findsOneWidget);
      expect(find.text('边缘棱镜色散'), findsOneWidget);
    });

    testWidgets('HomeShell keeps home Liquid Glass active when opening sidebar', (
      tester,
    ) async {
      bool? suspended;
      Listenable? repaintSource;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildLightTheme(
              accent: AppAccent.mist,
              glassStyle: GlassMaterialStyle.liquid,
              glassTransparency: 0.75,
            ),
            home: HomeShell(
              initiallyOpen: true,
              chatBuilder: (openDrawer) => Builder(
                builder: (context) {
                  suspended = LiquidGlassMotionScope.isShaderSuspendedOf(context);
                  repaintSource = LiquidGlassMotionScope.maybeOf(context);
                  return const Center(child: Text('chat-body'));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('chat-body'), findsOneWidget);
      expect(suspended, isFalse);
      expect(repaintSource, isNotNull);
    });

    testWidgets('Custom wallpaper propagates globally across HomeShell and secondary AppPage routes', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'agy.wallpaperPath': '/tmp/custom-global-bg.png',
        'agy.wallpaperOpacity': 0.36,
      });

      await tester.pumpWidget(
        ProviderScope(
          child: AgyGoApp(
            home: Builder(
              builder: (context) => AppPage.list(
                title: '二级页面测试',
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SettingsScreen(),
                      ),
                    ),
                    child: const Text('打开设置'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Secondary AppPage receives global wallpaper via AppWallpaperScope.
      final firstBackdropImages = tester
          .widgetList<Image>(
            find.descendant(
              of: find.byType(AppBackdrop),
              matching: find.byType(Image),
            ),
          )
          .toList();
      expect(firstBackdropImages, isNotEmpty);
      expect(
        firstBackdropImages.first.opacity?.value,
        closeTo(0.36, 1e-6),
      );

      // Pushing another secondary page (SettingsScreen) also inherits the same wallpaper.
      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();

      final settingsBackdrops = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(AppBackdrop),
      );
      expect(settingsBackdrops, findsOneWidget);
      final settingsImages = tester
          .widgetList<Image>(
            find.descendant(
              of: settingsBackdrops,
              matching: find.byType(Image),
            ),
          )
          .toList();
      expect(settingsImages, hasLength(1));
      expect(settingsImages.first.opacity?.value, closeTo(0.36, 1e-6));
    });

    testWidgets('SlidingGlass stays translucent while mid-slide without flashing opaque', (
      tester,
    ) async {
      final motion = ValueNotifier<double>(0.0);
      addTearDown(motion.dispose);
      final anim = Animation.fromValueListenable(motion);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(
            accent: AppAccent.mist,
            glassStyle: GlassMaterialStyle.liquid,
            glassTransparency: 0.8,
          ),
          home: Scaffold(
            body: SlidingGlass(
              motion: anim,
              tier: GlassTier.sheet,
              borderRadius: AppShape.radiusXl,
              child: const Text('drawer-body'),
            ),
          ),
        ),
      );

      // Closed (motion == 0): sampling disabled to save GPU.
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isFalse,
      );

      // Mid-slide (motion == 0.35): translucent glass already active (no white flash).
      motion.value = 0.35;
      await tester.pump();
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
        isTrue,
      );
      final glass = tester.widget<GlassSurface>(find.byType(GlassSurface));
      expect(glass.settled, equals(1.0));
    });

    testWidgets(
      'LiquidToggle supports tap and horizontal slide with droplet lens in Liquid Glass mode and falls back to Switch in Solid mode',
      (tester) async {
        var value = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(
              accent: AppAccent.mist,
              glassStyle: GlassMaterialStyle.liquid,
            ),
            home: Scaffold(
              body: Center(
                child: StatefulBuilder(
                  builder: (context, setState) => LiquidToggle(
                    value: value,
                    onChanged: (v) => setState(() => value = v),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LiquidDropletLens), findsOneWidget);
        expect(find.byType(Switch), findsNothing);

        // 1. Tap toggles false -> true and engages droplet pressProgress mid-animation.
        await tester.tap(find.byType(LiquidToggle));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 35));
        expect(value, isTrue);
        final midLens = tester.widget<LiquidDropletLens>(
          find.byType(LiquidDropletLens),
        );
        expect(midLens.pressProgress, greaterThan(0.05));
        await tester.pumpAndSettle();

        // 2. Horizontal drag left slides toggle true -> false cleanly.
        await tester.drag(find.byType(LiquidToggle), const Offset(-40, 0));
        await tester.pumpAndSettle();
        expect(value, isFalse);

        // 3. Horizontal drag right slides toggle false -> true cleanly.
        await tester.drag(find.byType(LiquidToggle), const Offset(40, 0));
        await tester.pumpAndSettle();
        expect(value, isTrue);

        // 4. Outside Liquid Glass mode, falls back cleanly to standard Switch.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(
              accent: AppAccent.mist,
              glassStyle: GlassMaterialStyle.solid,
            ),
            home: Scaffold(
              body: Center(
                child: LiquidToggle(value: value, onChanged: (_) {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Switch), findsOneWidget);
      },
    );

    testWidgets(
      'LiquidSlider supports track tap and drag with divisions in Liquid Glass mode and falls back to Slider in Frosted mode',
      (tester) async {
        var val = 0.2;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(
              accent: AppAccent.mist,
              glassStyle: GlassMaterialStyle.liquid,
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 240,
                  child: StatefulBuilder(
                    builder: (context, setState) => LiquidSlider(
                      value: val,
                      min: 0.0,
                      max: 1.0,
                      divisions: 10,
                      onChanged: (v) => setState(() => val = v),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LiquidDropletLens), findsOneWidget);
        expect(find.byType(Slider), findsNothing);

        // Tap near right side -> snaps to high division & animates droplet.
        final box = tester.getRect(find.byType(LiquidSlider));
        await tester.tapAt(Offset(box.left + box.width * 0.85, box.center.dy));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 35));
        expect(val, greaterThanOrEqualTo(0.7));
        await tester.pumpAndSettle();

        // Drag left toward start -> lowers value cleanly.
        await tester.drag(find.byType(LiquidSlider), const Offset(-140, 0));
        await tester.pumpAndSettle();
        expect(val, lessThanOrEqualTo(0.4));

        // Frosted mode falls back to standard Slider.
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(
              accent: AppAccent.mist,
              glassStyle: GlassMaterialStyle.frosted,
            ),
            home: Scaffold(
              body: Center(
                child: LiquidSlider(
                  value: val,
                  min: 0.0,
                  max: 1.0,
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Slider), findsOneWidget);
      },
    );

    testWidgets(
      'SegmentedPill raises magnifying LiquidDropletLens overlay above labels during drag and tap in Liquid Glass mode',
      (tester) async {
        var selected = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildLightTheme(
              accent: AppAccent.mist,
              glassStyle: GlassMaterialStyle.liquid,
            ),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 280,
                  child: StatefulBuilder(
                    builder: (context, setState) => SegmentedPill<int>(
                      segments: const [
                        PillSegment(0, '规则'),
                        PillSegment(1, '全局'),
                        PillSegment(2, '直连'),
                      ],
                      selected: selected,
                      onChanged: (v) => setState(() => selected = v),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // At rest: zero-shader resting pill (no overlay droplet).
        expect(find.byType(LiquidDropletLens), findsNothing);

        // Tap third segment -> droplet overlay rises mid-transition and settles cleanly.
        await tester.tap(find.text('直连'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 35));
        expect(selected, 2);
        expect(find.byType(LiquidDropletLens), findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.byType(LiquidDropletLens), findsNothing);

        // Drag left across segments -> switches back to index 0 or 1 cleanly.
        await tester.drag(
          find.byType(SegmentedPill<int>),
          const Offset(-160, 0),
        );
        await tester.pumpAndSettle();
        expect(selected, lessThan(2));
      },
    );
  });

  group('Homepage flowing Prism Aurora (no-wallpaper mode)', () {
    test('PrismAuroraMode exposes welcome and calmer conversation reach/presence presets', () {
      expect(PrismAuroraMode.welcome.presence, closeTo(1.0, 1e-6));
      expect(PrismAuroraMode.welcome.reach, closeTo(0.47, 1e-6));
      expect(PrismAuroraMode.conversation.presence, closeTo(0.56, 1e-6));
      expect(PrismAuroraMode.conversation.reach, closeTo(0.34, 1e-6));
      expect(
        PrismAuroraMode.conversation.presence,
        lessThan(PrismAuroraMode.welcome.presence),
      );
      expect(
        PrismAuroraMode.conversation.reach,
        lessThan(PrismAuroraMode.welcome.reach),
      );
    });

    testWidgets(
      'HomeShell mounts PrismAuroraLayer in no-wallpaper mode and unmounts it when custom wallpaper is active',
      (tester) async {
        // 1. No-wallpaper mode -> HomeShell renders PrismAuroraLayer.
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildDarkTheme(
                accent: AppAccent.mist,
                glassStyle: GlassMaterialStyle.liquid,
              ),
              home: AppWallpaperScope(
                path: null,
                opacity: 0.22,
                child: HomeShell(
                  chatBuilder: (_) => const Center(child: Text('home-body')),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.byType(PrismAuroraLayer), findsOneWidget);
        expect(find.byKey(const ValueKey('home-prism-aurora')), findsOneWidget);

        // 2. Custom wallpaper active -> PrismAuroraLayer yields cleanly (0 GPU cost).
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildDarkTheme(
                accent: AppAccent.mist,
                glassStyle: GlassMaterialStyle.liquid,
              ),
              home: AppWallpaperScope(
                path: '/tmp/user-bg.png',
                opacity: 0.28,
                child: HomeShell(
                  chatBuilder: (_) => const Center(child: Text('home-body')),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(PrismAuroraLayer), findsNothing);
      },
    );

    testWidgets(
      'PrismAuroraLayer pauses cleanly under reduced motion and disabled TickerMode, and stays off on secondary AppPage backdrops',
      (tester) async {
        // Secondary AppPage does NOT activate homepage PrismAuroraLayer.
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: buildLightTheme(accent: AppAccent.amber),
              home: AppPage.list(
                title: '子页面',
                children: const [Text('secondary')],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PrismAuroraLayer), findsNothing);

        // Reduced motion disables continuous ticks so pumpAndSettle finishes immediately.
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: buildDarkTheme(accent: AppAccent.dusk),
              home: const AppBackdrop(
                prismAurora: true,
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PrismAuroraLayer), findsOneWidget);

        // Disabled TickerMode (e.g. covered by pushed route) also settles at 0fps.
        await tester.pumpWidget(
          TickerMode(
            enabled: false,
            child: MaterialApp(
              theme: buildLightTheme(accent: AppAccent.turquoise),
              home: const AppBackdrop(
                prismAurora: true,
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PrismAuroraLayer), findsOneWidget);
      },
    );
  });
}
