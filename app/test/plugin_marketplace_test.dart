import 'dart:convert';
import 'dart:io';

import 'package:agy_go/app.dart';
import 'package:agy_go/state/plugin_marketplace_state.dart';
import 'package:agy_go/ui/features/agy_customizations_pages.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Official Antigravity Plugin Marketplace catalog & parsers', () {
    test('curated catalog covers all shelves with unique official/partner IDs', () {
      expect(kCuratedMarketplacePlugins.length, greaterThanOrEqualTo(55));
      final keys = <String>{};
      final shelves = <MarketplaceShelf>{};
      var googleCount = 0;
      var partnerCount = 0;
      for (final p in kCuratedMarketplacePlugins) {
        expect(keys.add('${p.id}@${p.marketplace}'), isTrue, reason: 'Duplicate ${p.id}');
        expect(p.cliCommand, 'agy plugin install ${p.id}@${p.marketplace}');
        shelves.add(p.shelf);
        if (p.publisher == MarketplacePublisher.google) googleCount++;
        if (p.publisher == MarketplacePublisher.partner) partnerCount++;
      }
      expect(googleCount, greaterThanOrEqualTo(20));
      expect(partnerCount, greaterThanOrEqualTo(30));
      expect(shelves, containsAll(MarketplaceShelf.values));
    });

    test('parseOfficialMarketplaceHtml merges newly published plugins and preserves metadata', () {
      const sampleHtml = '''
        <div data-plugin='{"id":"brand-new-gcp","displayName":"Brand New GCP","description":"Fresh official GCP tool","shelf":"Build with Google"}'>
          <a href="antigravity://customizations/marketplaces/antigravity-plugins-official/plugins/brand-new-gcp">Open</a>
        </div>
        <code>agy plugin install firebase@antigravity-plugins-official</code>
        <code>agy plugin install brand-new-partner@antigravity-plugins-partners</code>
        <code>antigravity://plugin/my-first-plugin</code>
        <code>antigravity://plugin/plugin-name</code>
      ''';

      final merged = parseOfficialMarketplaceHtml(sampleHtml);
      final byId = {for (final p in merged) p.id: p};

      expect(byId.containsKey('brand-new-gcp'), isTrue);
      expect(byId['brand-new-gcp']!.displayName, 'Brand New GCP');
      expect(byId['brand-new-gcp']!.marketplace, kOfficialMarketplace);
      expect(byId['brand-new-gcp']!.fromLiveSync, isTrue);

      expect(byId.containsKey('brand-new-partner'), isTrue);
      expect(byId['brand-new-partner']!.marketplace, kPartnersMarketplace);
      expect(byId['brand-new-partner']!.publisher, MarketplacePublisher.partner);

      // Curated Chinese subtitle must be preserved when synced.
      expect(byId['firebase']!.zhSubtitle, isNotEmpty);
      expect(byId['firebase']!.fromLiveSync, isTrue);

      // Placeholder documentation examples must be ignored.
      expect(byId.containsKey('my-first-plugin'), isFalse);
      expect(byId.containsKey('plugin-name'), isFalse);
    });

    test('parseCliPluginListJson extracts JSON array even with ANSI banners', () {
      const raw = '''
\x1B[36mChecking plugin registry...\x1B[0m
[
  {
    "name": "flutter",
    "enabled": true,
    "version": "1.0.6",
    "source": "antigravity-plugins-official",
    "path": "/root/.gemini/config/plugins/flutter",
    "skills": ["flutter-add-widget-test", "dart-run-static-analysis"],
    "agents": ["a11y_agent.md"],
    "mcpServers": ["dart-mcp-server"]
  }
]
''';
      final list = parseCliPluginListJson(raw);
      expect(list, hasLength(1));
      expect(list.first.name, 'flutter');
      expect(list.first.enabled, isTrue);
      expect(list.first.version, '1.0.6');
      expect(list.first.sourceLabel, 'Google 官方商店');
      expect(list.first.componentBadges, containsAll(['2 Skills', '1 MCP', '1 Agents']));
    });

    test('normalizePluginInstallTarget strips copied CLI command prefixes and quotes', () {
      expect(
        normalizePluginInstallTarget('  agy plugin install stripe@antigravity-plugins-partners  '),
        'stripe@antigravity-plugins-partners',
      );
      expect(
        normalizePluginInstallTarget('/plugin install "https://github.com/owner/repo"'),
        'https://github.com/owner/repo',
      );
      expect(
        normalizePluginInstallTarget('  ~/my-plugin  '),
        '~/my-plugin',
      );
    });
  });

  group('Plugin credential inspection & namespaced MCP persistence', () {
    test('inspects mcp_config.json variables, oauth, auth.json and writes namespaced override', () async {
      final tmp = await Directory.systemTemp.createTemp('agy_plugin_cred_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final pluginDir = Directory('${tmp.path}/plugins/demo-mcp');
      await pluginDir.create(recursive: true);
      await File('${pluginDir.path}/mcp_config.json').writeAsString(jsonEncode({
        'mcpServers': {
          'api': {
            'serverUrl': 'https://\${DEMO_HOST}/mcp',
            'headers': {
              'Authorization': 'Bearer \${DEMO_API_TOKEN}',
            },
            'variables': [
              {
                'name': 'DEMO_API_TOKEN',
                'label': 'Demo API Token',
                'description': 'Create a token in Demo settings',
                'helpUrl': 'https://example.com/tokens',
                'required': true,
              },
              {
                'name': 'DEMO_HOST',
                'label': 'Server Host',
                'default': 'mcp.example.com',
                'secret': false,
                'required': true,
              },
            ],
          },
          'oauth_srv': {
            'serverUrl': 'https://oauth.example.com/mcp',
            'oauth': {'clientId': 'demo-client-id'},
          },
        },
      }));
      await File('${pluginDir.path}/auth.json').writeAsString(jsonEncode({
        'providers': [
          {
            'envVar': 'OPTIONAL_EXTRA_KEY',
            'label': 'Optional Extra Key',
            'optional': true,
          },
        ],
      }));

      final cfgPath = '${tmp.path}/config.json';
      final mcpPath = '${tmp.path}/mcp_config.json';
      await File(mcpPath).writeAsString(jsonEncode({
        'mcpServers': {
          'existing_user_server': {'serverUrl': 'https://keep.me/mcp'},
        },
      }));

      final spec = await inspectPluginCredentials(
        pluginId: 'demo-mcp',
        pluginDir: pluginDir.path,
        globalConfigJsonPath: cfgPath,
      );
      expect(spec.hasVariables, isTrue);
      expect(spec.hasOAuth, isTrue);
      expect(spec.missingRequiredVariables, isTrue);
      expect(spec.variables.map((v) => v.name), containsAll(['DEMO_API_TOKEN', 'DEMO_HOST', 'OPTIONAL_EXTRA_KEY']));
      expect(spec.variables.firstWhere((v) => v.name == 'DEMO_HOST').secret, isFalse);
      expect(spec.variables.firstWhere((v) => v.name == 'OPTIONAL_EXTRA_KEY').required, isFalse);
      expect(spec.oauthServers.single.serverKey, 'oauth_srv');

      await persistPluginCredentials(
        pluginId: 'demo-mcp',
        pluginDir: pluginDir.path,
        globalConfigJsonPath: cfgPath,
        globalMcpConfigPath: mcpPath,
        values: {
          'DEMO_API_TOKEN': 'tok_secret_123',
          'DEMO_HOST': 'api.demo.dev',
        },
      );

      final savedCfg = jsonDecode(await File(cfgPath).readAsString()) as Map<String, Object?>;
      final pluginsCfg = savedCfg['plugins'] as Map<String, Object?>;
      final demoCfg = pluginsCfg['demo-mcp'] as Map<String, Object?>;
      expect(demoCfg['enabled'], isTrue);
      expect((demoCfg['variables'] as Map)['DEMO_API_TOKEN'], 'tok_secret_123');

      final savedMcp = jsonDecode(await File(mcpPath).readAsString()) as Map<String, Object?>;
      final servers = savedMcp['mcpServers'] as Map<String, Object?>;
      expect(servers.containsKey('existing_user_server'), isTrue);
      final override = servers['demo-mcp_api'] as Map<String, Object?>;
      expect(override['serverUrl'], 'https://api.demo.dev/mcp');
      expect((override['headers'] as Map)['Authorization'], 'Bearer tok_secret_123');
      expect(override.containsKey('variables'), isFalse);

      final reloaded = await inspectPluginCredentials(
        pluginId: 'demo-mcp',
        pluginDir: pluginDir.path,
        globalConfigJsonPath: cfgPath,
      );
      expect(reloaded.missingRequiredVariables, isFalse);
      expect(reloaded.savedValues['DEMO_API_TOKEN'], 'tok_secret_123');
    });
  });

  group('PluginsPage Marketplace UI', () {
    testWidgets('renders official Marketplace, filters catalog, and dispatches install commands', (
      tester,
    ) async {
      final tmpDir = Directory.systemTemp.createTempSync('agy_mp_ui_test_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final fakeHome = Directory('${tmpDir.path}/home')..createSync();
      final fakeWs = Directory('${fakeHome.path}/workspace')..createSync();

      final pluginCommands = <List<String>>[];
      const runtimeChannel = MethodChannel('agy/runtime');
      const runtimeEventsChannel = MethodChannel('agy/runtime/events');
      const phoneEventsChannel = MethodChannel('agy/phone/events');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(runtimeEventsChannel, (_) async => null);
      messenger.setMockMethodCallHandler(phoneEventsChannel, (_) async => null);
      messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
        if (call.method == 'getStatus') {
          return <String, Object?>{
            'phase': 'installed',
            'appineInstalled': true,
            'homePath': fakeHome.path,
            'workspacePath': fakeWs.path,
          };
        }
        if (call.method == 'getLogs') return const <String>[];
        if (call.method == 'storageStatus') return const <String, Object?>{};
        if (call.method == 'runPluginCommand') {
          final args = List<String>.from(
            (call.arguments as Map)['args'] as List,
          );
          pluginCommands.add(args);
          if (args.first == 'list') {
            return {'exitCode': 0, 'stdout': '[]', 'stderr': ''};
          }
          return {
            'exitCode': 0,
            'stdout': 'Installed plugin "flutter" from antigravity-plugins-official',
            'stderr': '',
          };
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(runtimeChannel, null);
        messenger.setMockMethodCallHandler(runtimeEventsChannel, null);
        messenger.setMockMethodCallHandler(phoneEventsChannel, null);
      });

      Future<void> drainAsync() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        const ProviderScope(child: AgyGoApp(home: PluginsPage())),
      );
      await drainAsync();

      // Default tab is the official Marketplace with featured plugins visible.
      expect(find.text('Plugins 插件管理'), findsWidgets);
      expect(find.byKey(const ValueKey('marketplace-plugin-flutter')), findsOneWidget);
      expect(find.byKey(const ValueKey('marketplace-plugin-firebase')), findsOneWidget);

      // Search filters down to matching official/partner plugins.
      await tester.enterText(
        find.byKey(const ValueKey('marketplace-search-input')),
        'Supabase',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('marketplace-plugin-supabase')), findsOneWidget);
      expect(find.byKey(const ValueKey('marketplace-plugin-firebase')), findsNothing);

      // Clear search and tap install on Dart & Flutter.
      await tester.enterText(
        find.byKey(const ValueKey('marketplace-search-input')),
        '',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('marketplace-install-flutter')));
      await drainAsync();

      expect(
        pluginCommands.any(
          (cmd) =>
              cmd.length == 2 &&
              cmd[0] == 'install' &&
              cmd[1] == 'flutter@antigravity-plugins-official',
        ),
        isTrue,
      );

      // Switch to Custom tab and install via GitHub URL.
      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('custom-plugin-target-input')),
        'https://github.com/google-gemini/gemini-skills',
      );
      await tester.tap(find.byKey(const ValueKey('custom-plugin-install-btn')));
      await drainAsync();

      expect(
        pluginCommands.any(
          (cmd) =>
              cmd.length == 2 &&
              cmd[0] == 'install' &&
              cmd[1] == 'https://github.com/google-gemini/gemini-skills',
        ),
        isTrue,
      );
    });
  });
}
