import 'dart:async';

import 'package:agy_go/runtime/runtime_channel.dart';
import 'package:agy_go/runtime/runtime_models.dart';
import 'package:agy_go/state/agy_config_state.dart';
import 'package:agy_go/state/chat_state.dart';
import 'package:agy_go/state/hosts_state.dart';
import 'package:agy_go/state/hub_state.dart';
import 'package:agy_go/state/plugin_detail_state.dart';
import 'package:agy_go/state/plugin_marketplace_state.dart';
import 'package:agy_go/state/plugin_preflight.dart';
import 'package:agy_go/state/remote_control_state.dart';
import 'package:agy_go/state/runtime_state.dart';
import 'package:agy_go/ui/chat/visual_cards/visual_card_view.dart';
import 'package:agy_go/ui/features/agy_customizations_pages.dart';
import 'package:agy_go/ui/features/plugin_detail_page.dart';
import 'package:agy_go/ui/shell/sessions_drawer.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:agy_go/ui/web/hub_webview_page.dart';
import 'package:agy_go/ui/web/remote_control_sheet.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHubRuntimeChannel extends RuntimeChannel {
  _FakeHubRuntimeChannel({RuntimeStatus? initial})
    : _status =
          initial ??
          const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.6.0',
          );

  final _events = StreamController<RuntimeEvent>.broadcast();
  RuntimeStatus _status;
  int startHubCalls = 0;
  int stopHubCalls = 0;
  int restartAcpCalls = 0;
  Completer<void>? restartAcpGate;
  int mintCalls = 0;
  int runPluginCommandCalls = 0;
  bool omitTokenUntilRestart = false;
  bool asyncRebuildMode = false;
  bool singleUsePerGeneration = false;
  int _generation = 0;
  int _lastConsumedGeneration = -1;
  String? nextHubError;
  int nextPort = 4400;

  @override
  Future<void> restartAcp() async {
    restartAcpCalls++;
    final gate = restartAcpGate;
    if (gate != null) {
      await gate.future;
    }
  }

  @override
  Future<Map<String, Object?>> runPluginCommand(
    List<String> args, {
    int timeoutSeconds = 120,
    String? opId,
  }) async {
    runPluginCommandCalls++;
    return const {'exitCode': 0, 'stdout': '[]', 'stderr': ''};
  }

  void emitHubLog(String line) {
    _emitStatus(
      RuntimeStatus(
        phase: _status.phase,
        nativeInstalled: _status.nativeInstalled,
        installedVersion: _status.installedVersion,
        hubPhase: _status.hubPhase,
        hubPort: _status.hubPort,
        hubUrl: _status.hubUrl,
        hubError: _status.hubError,
        hubWarning: _status.hubWarning,
        hubLogs: [..._status.hubLogs, line],
      ),
    );
  }

  @override
  Future<RuntimeStatus> getStatus() async => _status;

  @override
  Future<List<String>> getLogs() async => const [];

  @override
  Future<PhoneStorageStatus> storageStatus() async => const PhoneStorageStatus();

  @override
  Future<void> setAuthConfig({
    required String mode,
    required String apiKey,
    required String baseUrl,
  }) async {}

  @override
  Future<void> setExecutionPolicy({
    required String agentMode,
    required String toolPermission,
    required String artifactReviewPolicy,
    required bool allowNonWorkspaceAccess,
    required String queuedMessages,
    String activeMainAgent = '',
  }) async {}

  @override
  Future<PhoneStorageStatus> setPhoneStorage(bool enabled) async =>
      const PhoneStorageStatus();

  @override
  Future<void> setRuntimeMode(String mode) async {}

  @override
  Future<void> setPreferProot(bool enabled) async {}

  @override
  Future<Map<String, Object?>> scanEmptyConversations({
    List<String> excludeIds = const [],
    List<String> knownNonEmptyIds = const [],
  }) async => const {'emptyIds': <String>[]};

  @override
  Future<void> startHub({int port = 4400, String? workingDir}) async {
    startHubCalls++;
    _generation++;
    final gen = _generation;
    void finishStart() {
      if (_events.isClosed) return;
      if (nextHubError != null) {
        _emitStatus(
          RuntimeStatus(
            phase: _status.phase,
            nativeInstalled: _status.nativeInstalled,
            installedVersion: _status.installedVersion,
            hubPhase: HubPhase.error,
            hubError: nextHubError,
          ),
        );
        return;
      }
      _emitStatus(
        RuntimeStatus(
          phase: _status.phase,
          nativeInstalled: _status.nativeInstalled,
          installedVersion: _status.installedVersion,
          hubPhase: HubPhase.running,
          hubPort: nextPort,
          hubUrl: 'http://localhost:$nextPort/',
          hubLogs: [
            '[system] [hub] launching (appine, port=$nextPort)',
            '[hub-stdout] Serving embedded Web UI on http://localhost:$nextPort/#t=[REDACTED_TOKEN]',
          ],
        ),
      );
    }

    if (asyncRebuildMode) {
      _emitStatus(
        RuntimeStatus(
          phase: _status.phase,
          nativeInstalled: _status.nativeInstalled,
          installedVersion: _status.installedVersion,
          hubPhase: HubPhase.starting,
          hubLogs: ['[system] [hub] launching gen=$gen'],
        ),
      );
      unawaited(Future<void>.delayed(const Duration(milliseconds: 15), finishStart));
      return;
    }
    finishStart();
  }

  @override
  Future<void> stopHub() async {
    stopHubCalls++;
    void finishStop() {
      if (_events.isClosed) return;
      _emitStatus(
        RuntimeStatus(
          phase: _status.phase,
          nativeInstalled: _status.nativeInstalled,
          installedVersion: _status.installedVersion,
          hubPhase: HubPhase.stopped,
          hubLogs: _status.hubLogs,
        ),
      );
    }

    if (asyncRebuildMode) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 15), finishStop));
      return;
    }
    finishStop();
  }

  @override
  Future<String?> mintHubUrl({
    String? route,
    String? hostTheme,
    String? workspaceUri,
  }) async {
    mintCalls++;
    if (_status.hubPhase != HubPhase.running || _status.hubPort == null) {
      return null;
    }
    String? tok;
    if (singleUsePerGeneration) {
      final initialAlreadySpent = omitTokenUntilRestart && _generation == 0;
      if (!initialAlreadySpent && _lastConsumedGeneration != _generation) {
        _lastConsumedGeneration = _generation;
        tok = 'boot-gen-$_generation';
      }
    } else {
      tok = (omitTokenUntilRestart && startHubCalls == 0)
          ? null
          : 'minted-tok-$mintCalls';
    }
    if (asyncRebuildMode) {
      emitHubLog(
        tok != null
            ? '[system] [hub] issuing initial stdout #t bootstrap token'
            : '[system] [hub] opening without fresh #t token (no fresh daemon discovery file)',
      );
    }
    return buildHubTargetUrl(
      port: _status.hubPort!,
      route: route,
      hostTheme: hostTheme,
      workspaceUri: workspaceUri,
      bootstrapToken: tok,
    );
  }

  void _emitStatus(RuntimeStatus next) {
    _status = next;
    _events.add(RuntimeStatusEvent(next));
  }

  @override
  Stream<RuntimeEvent> events() => _events.stream;

  void dispose() {
    unawaited(_events.close());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const phoneEventsChannel = MethodChannel('agy/phone/events');
  const phoneMethodChannel = MethodChannel('agy/phone');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(phoneEventsChannel, (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(phoneMethodChannel, (_) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(phoneEventsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(phoneMethodChannel, null);
  });

  group('Local agy --hub pure helpers & SSH command builders', () {
    test('extractLocalHubUrl, normalizeHubUrlToLocalhost, and buildHubTargetUrl enforce localhost', () {
      final raw = '\x1B[32mANTIGRAVITY_OPEN_URL: http://127.0.0.1:4400/#t=boot123.\x1B[0m';
      final extracted = extractLocalHubUrl(raw);
      expect(extracted, 'http://127.0.0.1:4400/#t=boot123');
      expect(extractHubBootstrapToken(extracted!), 'boot123');
      expect(
        normalizeHubUrlToLocalhost(extracted),
        'http://localhost:4400/#t=boot123',
      );
      expect(
        normalizeHubUrlToLocalhost(extracted, overridePort: 51234),
        'http://localhost:51234/#t=boot123',
      );

      final built = buildHubTargetUrl(
        port: 4400,
        route: '/c/conv-9',
        hostTheme: 'dark',
        workspaceUri: 'file:///root/workspace',
        bootstrapToken: 'fresh-tok',
      );
      expect(
        built,
        'http://localhost:4400/c/conv-9?hostTheme=dark&workspaceUri=file%3A%2F%2F%2Froot%2Fworkspace#t=fresh-tok',
      );
    });

    test('isLoopbackNavigationUri keeps localhost in WebView and sends OAuth domains to Custom Tabs', () {
      expect(isLoopbackNavigationUri(Uri.parse('http://localhost:4400/')), isTrue);
      expect(isLoopbackNavigationUri(Uri.parse('http://127.0.0.1:51234/c/1')), isTrue);
      expect(isLoopbackNavigationUri(Uri.parse('about:blank')), isTrue);
      expect(
        isLoopbackNavigationUri(Uri.parse('https://accounts.google.com/o/oauth2/v2/auth')),
        isFalse,
      );
      expect(
        isLoopbackNavigationUri(Uri.parse('https://github.com/login/oauth/authorize')),
        isFalse,
      );
    });

    test('redactHubSecrets strips #t=, csrfToken, and bootstrapToken cleanly', () {
      const sample =
          'http://localhost:4400/#t=secret123 {"csrfToken":"abc","bootstrapToken":"xyz"}';
      final redacted = redactHubSecrets(sample);
      expect(redacted, isNot(contains('secret123')));
      expect(redacted, isNot(contains('"abc"')));
      expect(redacted, isNot(contains('"xyz"')));
      expect(redacted, contains('#t=[REDACTED_TOKEN]'));
    });

    test('stripHubBootstrapFragment removes consumed #t= without dropping query params', () {
      expect(
        stripHubBootstrapFragment('http://localhost:4400/?hostTheme=light#t=used-once'),
        'http://localhost:4400/?hostTheme=light',
      );
      expect(
        stripHubBootstrapFragment('http://localhost:4400/c/1?hostTheme=dark#foo=1&t=used-once&bar=2'),
        'http://localhost:4400/c/1?hostTheme=dark#foo=1&bar=2',
      );
      expect(
        stripHubBootstrapFragment('http://localhost:4400/?hostTheme=light'),
        'http://localhost:4400/?hostTheme=light',
      );
    });

    test('SSH Hub command builders use official --hub/--hub-port flags without --app_data_dir override', () {
      final startCmd = SshAcpConnection.buildRemoteHubStartCommand(
        'agy',
        preferredPort: 4400,
        workingDir: '/home/dev/proj',
      );
      expect(startCmd, contains('--hub --hub-port'));
      expect(startCmd, contains('NO_BROWSER=1'));
      expect(startCmd, contains("--add-dir '/home/dev/proj'"));
      expect(startCmd, isNot(contains('--app_data_dir')));
      expect(startCmd, contains('/auth/mint'));

      final mintCmd = SshAcpConnection.buildRemoteHubMintCommand(4400);
      expect(mintCmd, contains('http://127.0.0.1:4400/auth/mint'));

      final stopCmd = SshAcpConnection.buildRemoteHubStopCommand('agy');
      expect(stopCmd, contains('.agy-go-hub.pid'));

      expect(
        extractRemoteHubPort('AGY_GO_HUB_STARTED port=4405 pid=912\n'),
        4405,
      );
      expect(
        extractMintedHubToken('AGY_GO_HUB_MINT_TOKEN=tok-998\n'),
        'tok-998',
      );
    });

    test('RuntimeStatus.fromMap parses hubPhase, hubPort, hubUrl, hubLogs', () {
      final status = RuntimeStatus.fromMap({
        'phase': 'running',
        'nativeInstalled': true,
        'hubPhase': 'running',
        'hubPort': 4400,
        'hubUrl': 'http://localhost:4400/#t=tok',
        'hubLogs': ['[hub] ready'],
      });
      expect(status.hubPhase, HubPhase.running);
      expect(status.isHubRunning, isTrue);
      expect(status.hubPort, 4400);
      expect(status.hubUrl, 'http://localhost:4400/#t=tok');
      expect(status.hubLogs, ['[hub] ready']);
    });
  });

  group('HubController & HubWebViewPage UI', () {
    test('HubController starts local Hub, mints fresh localhost URL, and stops cleanly', () async {
      final fake = _FakeHubRuntimeChannel();
      addTearDown(fake.dispose);

      final container = ProviderContainer(
        overrides: [runtimeChannelProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      container.read(localRuntimeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final res = await container.read(hubProvider.notifier).ensureStarted();
      expect(res.ok, isTrue);
      expect(res.port, 4400);
      expect(fake.startHubCalls, 1);

      final fresh = await container
          .read(hubProvider.notifier)
          .resolveOpenUrl(route: 'c/conv-1', hostTheme: 'dark');
      expect(fresh, 'http://localhost:4400/c/conv-1?hostTheme=dark#t=minted-tok-1');

      await container.read(hubProvider.notifier).stop();
      expect(fake.stopHubCalls, 1);
      expect(container.read(hubProvider).phase, HubPhase.stopped);
    });

    testWidgets('HubWebViewPage delegates external OAuth to Custom Tabs and Stop Hub reclaims process', (tester) async {
      final fake = _FakeHubRuntimeChannel(
        initial: const RuntimeStatus(
          phase: RuntimePhase.running,
          nativeInstalled: true,
          installedVersion: '1.6.0',
          hubPhase: HubPhase.running,
          hubPort: 4400,
          hubUrl: 'http://localhost:4400/#t=boot',
        ),
      );
      addTearDown(fake.dispose);

      final launched = <(Uri, bool)>[];
      late ValueChanged<String> triggerExternal;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            webUrlLauncherProvider.overrideWithValue((uri, {external = false}) async {
              launched.add((uri, external));
              return true;
            }),
            hubWebViewBodyBuilderProvider.overrideWithValue(
              (
                context, {
                required currentUrl,
                required onExternalNavigation,
                required onProgress,
                required onError,
              }) {
                triggerExternal = onExternalNavigation;
                return Center(child: Text('WEBVIEW:$currentUrl'));
              },
            ),
          ],
          child: MaterialApp(
            theme: buildLightTheme(),
            home: const HubWebViewPage(
              initialUrl: 'http://127.0.0.1:4400/#t=boot',
              title: '官方本地网页版',
              bannerHint: '测试提示横幅',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Normalized to localhost in WebView.
      expect(find.text('WEBVIEW:http://localhost:4400/#t=boot'), findsOneWidget);
      expect(find.text('本机 · localhost:4400'), findsOneWidget);
      expect(find.text('测试提示横幅'), findsOneWidget);

      // External OAuth navigation opens in Chrome Custom Tabs (external == false).
      triggerExternal('https://accounts.google.com/o/oauth2/v2/auth');
      await tester.pumpAndSettle();
      expect(launched.length, 1);
      expect(launched.single.$1.host, 'accounts.google.com');
      expect(launched.single.$2, isFalse);

      // Tapping browser fallback mints a fresh #t= token and launches Custom Tabs.
      await tester.tap(find.byKey(const ValueKey('hub-webview-browser-btn')));
      await tester.pumpAndSettle();
      expect(launched.length, 2);
      expect(launched.last.$1.host, 'localhost');
      expect(launched.last.$1.fragment, 't=minted-tok-1');
      expect(launched.last.$2, isFalse);

      // Tapping Stop Hub stops local process immediately.
      await tester.tap(find.byKey(const ValueKey('hub-webview-stop-btn')));
      await tester.pumpAndSettle();
      expect(fake.stopHubCalls, 1);
    });

    testWidgets(
      'HubWebViewPage refresh remints token, diagnostics sheet shows redacted logs, and Chrome fallback restarts local Hub when token is absent',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            nativeInstalled: true,
            installedVersion: '1.6.1',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/',
            hubLogs: [
              '[hub] localhost:4400 reachable',
              '[hub-stdout] Serving http://localhost:4400/#t=super-secret-leak',
            ],
          ),
        )..omitTokenUntilRestart = true;
        addTearDown(fake.dispose);

        final launched = <(Uri, bool)>[];
        String? lastRenderedUrl;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              webUrlLauncherProvider.overrideWithValue((
                uri, {
                external = false,
              }) async {
                launched.add((uri, external));
                return true;
              }),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) {
                  lastRenderedUrl = currentUrl;
                  return Center(child: Text('WEBVIEW:$currentUrl'));
                },
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const HubWebViewPage(
                initialUrl: 'http://localhost:4400/#t=consumed-once',
                title: '官方本地网页版',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tapping Refresh attempts to remint and strips stale consumed #t= when unavailable.
        await tester.tap(find.byKey(const ValueKey('hub-webview-refresh-btn')));
        await tester.pumpAndSettle();
        expect(fake.mintCalls, 1);
        expect(lastRenderedUrl, 'http://localhost:4400/?hostTheme=light');

        // Tapping Diagnostics opens sheet showing redacted process logs.
        await tester.tap(find.byKey(const ValueKey('hub-webview-logs-btn')));
        await tester.pumpAndSettle();
        expect(find.text('网页版诊断日志'), findsOneWidget);
        expect(find.byKey(const ValueKey('hub-diagnostics-proc-box')), findsOneWidget);
        expect(find.textContaining('super-secret-leak'), findsNothing);
        expect(find.textContaining('[REDACTED_TOKEN]'), findsOneWidget);
        Navigator.of(tester.element(find.text('网页版诊断日志'))).pop();
        await tester.pumpAndSettle();

        // Tapping Chrome Custom Tabs when mint returned NO #t= token restarts local Hub
        // to obtain a brand-new #t= token and avoids Chrome white screen!
        await tester.tap(find.byKey(const ValueKey('hub-webview-browser-btn')));
        await tester.pumpAndSettle();
        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 1);
        expect(launched.length, 1);
        expect(launched.single.$1.host, 'localhost');
        expect(launched.single.$1.fragment, startsWith('t=minted-tok-'));
        expect(launched.single.$2, isFalse);
      },
    );

    testWidgets('RemoteControlSheet leads with local agy --hub and folds cross-device Cloud Remote Control by default', (tester) async {
      final fake = _FakeHubRuntimeChannel();
      addTearDown(fake.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [runtimeChannelProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: buildLightTheme(),
            home: const RemoteControlPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('hub-primary-btn')), findsOneWidget);
      expect(find.text('启动并进入本地官方网页版（应用内）'), findsOneWidget);
      // Cloud remote-control is folded by default when stopped.
      expect(find.byKey(const ValueKey('cloud-remote-control-toggle')), findsOneWidget);
      expect(find.byKey(const ValueKey('remote-control-primary-btn')), findsNothing);

      // Expanding reveals cross-device cloud tunnel controls.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('cloud-remote-control-toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('cloud-remote-control-toggle')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('remote-control-primary-btn')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('remote-control-primary-btn')), findsOneWidget);
    });

    testWidgets('SessionsDrawer jumps directly into HubWebViewPage when local Hub is running', (tester) async {
      final fake = _FakeHubRuntimeChannel(
        initial: const RuntimeStatus(
          phase: RuntimePhase.running,
          nativeInstalled: true,
          installedVersion: '1.6.0',
          hubPhase: HubPhase.running,
          hubPort: 4400,
          hubUrl: 'http://localhost:4400/#t=boot',
        ),
      );
      addTearDown(fake.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            hubWebViewBodyBuilderProvider.overrideWithValue(
              (
                context, {
                required currentUrl,
                required onExternalNavigation,
                required onProgress,
                required onError,
              }) => Center(child: Text('HUB_PAGE:$currentUrl')),
            ),
          ],
          child: MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 280,
                child: SessionsDrawer(
                  onClose: () {},
                  onOpen: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('drawer-web-mode-btn')));
      await tester.pumpAndSettle();

      expect(find.byType(HubWebViewPage), findsOneWidget);
      expect(
        find.textContaining('HUB_PAGE:http://localhost:4400/'),
        findsOneWidget,
      );
    });

    testWidgets(
      'HubWebViewPage Chrome launch survives async Riverpod hubProvider rebuilds (hubLogs + stopped->starting->running)',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            nativeInstalled: true,
            installedVersion: '1.6.1',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/',
            hubLogs: [
              '[system] [hub] issuing initial stdout #t bootstrap token (mint: no fresh daemon discovery file)',
            ],
          ),
        )
          ..omitTokenUntilRestart = true
          ..asyncRebuildMode = true
          ..singleUsePerGeneration = true;
        addTearDown(fake.dispose);

        final launched = <(Uri, bool)>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              webUrlLauncherProvider.overrideWithValue((
                uri, {
                external = false,
              }) async {
                launched.add((uri, external));
                return true;
              }),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) => Center(child: Text('WEBVIEW:$currentUrl')),
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const HubWebViewPage(
                initialUrl: 'http://localhost:4400/',
                title: '官方本地网页版',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Force hubProvider to rebuild & dispose its initial Notifier instance
        // BEFORE tapping Chrome (exactly what happens when agy --hub emits logs).
        fake.emitHubLog('[hub-stdout] late log triggering hubProvider rebuild');
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('hub-webview-browser-btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 1);
        expect(launched.length, 1);
        expect(launched.single.$1.host, 'localhost');
        expect(launched.single.$1.fragment, 't=boot-gen-1');
        expect(launched.single.$2, isFalse);

        // Diagnostics records both the restart trigger and the Chrome launch with hasToken=true.
        await tester.tap(find.byKey(const ValueKey('hub-webview-logs-btn')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('restarting local Hub'),
          findsOneWidget,
        );
        expect(
          find.textContaining('hasToken=true, restarted=true'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'RemoteControlPage Chrome Custom Tabs row restarts local Hub when single-use #t= token was already consumed',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            nativeInstalled: true,
            installedVersion: '1.6.1',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/',
          ),
        )
          ..omitTokenUntilRestart = true
          ..asyncRebuildMode = true
          ..singleUsePerGeneration = true;
        addTearDown(fake.dispose);

        final launched = <(Uri, bool)>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              webUrlLauncherProvider.overrideWithValue((
                uri, {
                external = false,
              }) async {
                launched.add((uri, external));
                return true;
              }),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const RemoteControlPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('hub-open-browser-row')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 1);
        expect(launched.length, 1);
        expect(launched.single.$1.host, 'localhost');
        expect(launched.single.$1.fragment, 't=boot-gen-1');
        expect(launched.single.$2, isFalse);
      },
    );

    test(
      'HubController tracks local cookie consumer across rebuilds (WebView->WebView reuses cookie, Chrome<->WebView restarts cleanly)',
      () async {
        final fake = _FakeHubRuntimeChannel()
          ..asyncRebuildMode = true
          ..singleUsePerGeneration = true;
        addTearDown(fake.dispose);

        final container = ProviderContainer(
          overrides: [runtimeChannelProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        container.read(localRuntimeProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 1. First WebView launch starts Hub gen-1 and consumes its #t= token.
        final wv1 = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(wv1.ok, isTrue);
        expect(wv1.restarted, isFalse);
        expect(wv1.hasBootstrapToken, isTrue);
        expect(extractHubBootstrapToken(wv1.url!), 'boot-gen-1');
        expect(fake.startHubCalls, 1);
        expect(fake.stopHubCalls, 0);

        // 2. Second WebView launch on same Hub reuses WebView cookie without restarting!
        final wv2 = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(wv2.ok, isTrue);
        expect(wv2.restarted, isFalse);
        expect(wv2.hasBootstrapToken, isFalse);
        expect(fake.startHubCalls, 1);
        expect(fake.stopHubCalls, 0);

        // 3. Switching to Chrome restarts Hub -> gen-2 and hands Chrome a fresh #t= token!
        final chrome = await container
            .read(hubProvider.notifier)
            .resolveFreshBrowserUrl(hostTheme: 'light');
        expect(chrome.ok, isTrue);
        expect(chrome.restarted, isTrue);
        expect(chrome.hasBootstrapToken, isTrue);
        expect(extractHubBootstrapToken(chrome.url!), 'boot-gen-2');
        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 2);

        // 4. Returning to embedded WebView after Chrome restarted Hub automatically restarts
        //    local Hub -> gen-3 so WebView gets a valid CSRF cookie instead of white-screening!
        final wv3 = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(wv3.ok, isTrue);
        expect(wv3.restarted, isTrue);
        expect(wv3.hasBootstrapToken, isTrue);
        expect(extractHubBootstrapToken(wv3.url!), 'boot-gen-3');
        expect(fake.stopHubCalls, 2);
        expect(fake.startHubCalls, 3);

        // 5. Returning from WebView/Chrome must NOT spawn an extra CLI plugin process
        //    that would contend with live `agy acp` + `agy --hub` Appine instances.
        await container.read(hubProvider.notifier).syncAfterWebExit();
        expect(fake.runPluginCommandCalls, 0);
      },
    );

    testWidgets(
      'HubWebViewPage aborts Chrome launch cleanly if local Hub restart fails instead of opening a white screen',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            nativeInstalled: true,
            installedVersion: '1.6.1',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/',
          ),
        )
          ..omitTokenUntilRestart = true
          ..asyncRebuildMode = true
          ..singleUsePerGeneration = true
          ..nextHubError = 'restart failed: port busy';
        addTearDown(fake.dispose);

        final launched = <(Uri, bool)>[];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              webUrlLauncherProvider.overrideWithValue((
                uri, {
                external = false,
              }) async {
                launched.add((uri, external));
                return true;
              }),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) => Center(child: Text('WEBVIEW:$currentUrl')),
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const HubWebViewPage(
                initialUrl: 'http://localhost:4400/',
                title: '官方本地网页版',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('hub-webview-browser-btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pumpAndSettle();

        expect(launched, isEmpty);
        await tester.tap(find.byKey(const ValueKey('hub-webview-logs-btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Chrome launch aborted'), findsOneWidget);
      },
    );
  });

  group('Plugin official local Hub OAuth handoff', () {
    final gdriveEntry = kCuratedMarketplacePlugins.firstWhere(
      (e) => e.id == 'gdrive',
    );
    const gdriveLocal = AgyPluginItem(
      id: 'gdrive',
      name: 'Google Drive',
      description: 'Browse, search, and manage Google Drive files.',
      version: '1.0.0',
      dirPath: '/tmp/nonexistent-gdrive-plugin',
      manifestPath: '/tmp/nonexistent-gdrive-plugin/plugin.json',
      scope: 'global',
      enabled: true,
      skillCount: 1,
    );

    testWidgets(
      'PluginsPage opens official local Hub from header and preserves Appine runtime deps tile',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.6.0',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/#t=ready',
          ),
        );
        addTearDown(fake.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              agyConfigProvider.overrideWith(
                () => _StubAgyConfigController(
                  const AgyConfigState(plugins: [gdriveLocal]),
                ),
              ),
              pluginMarketplaceProvider.overrideWith(
                () => _StubPluginMarketplaceNotifier(
                  const PluginMarketplaceState(),
                ),
              ),
              pluginDetailAllowNetworkProvider.overrideWithValue(false),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) => Text('HUB_PAGE:$currentUrl'),
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const PluginsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Native Liquid Glass marketplace stays intact & header shortcut opens local Hub.
        expect(find.byKey(const ValueKey('plugins-open-hub-btn')), findsOneWidget);

        // Switching to "已安装" tab preserves the Appine runtime deps tile.
        await tester.tap(find.text('已安装 (1)'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('installed-plugins-runtime-deps-tile')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('plugins-open-hub-btn')));
        await tester.pumpAndSettle();

        expect(find.byType(HubWebViewPage), findsOneWidget);
        expect(find.textContaining('官方本地网页版 · 插件管理'), findsOneWidget);
      },
    );

    testWidgets(
      'PluginDetailPage and _PluginCredentialsSheet offer official local Hub OAuth handoff',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.6.0',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/#t=ready',
          ),
        );
        addTearDown(fake.dispose);

        Future<void> drainAsync() async {
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              agyConfigProvider.overrideWith(
                () => _StubAgyConfigController(
                  const AgyConfigState(plugins: [gdriveLocal]),
                ),
              ),
              pluginMarketplaceProvider.overrideWith(
                () => _StubPluginMarketplaceNotifier(
                  const PluginMarketplaceState(),
                ),
              ),
              runtimeToolchainProvider.overrideWith(
                () => _StubToolchainController(
                  const RuntimeToolchainStatus(
                    probed: true,
                    executionMode: 'appine',
                    available: {'curl', 'git', 'jq', 'python3', 'node'},
                  ),
                ),
              ),
              pluginDetailAllowNetworkProvider.overrideWithValue(false),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) => Text('HUB_PAGE:$currentUrl'),
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: PluginDetailPage(
                entry: gdriveEntry,
                initialLocalPlugin: gdriveLocal,
              ),
            ),
          ),
        );
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          if (find
              .byKey(const ValueKey('plugin-preflight-card-gdrive'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
        }
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byKey(const ValueKey('detail-hub-auth-gdrive')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('plugin-preflight-card-gdrive')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('plugin-preflight-hub-auth-gdrive')),
          findsOneWidget,
        );

        // Open native credentials sheet and verify official local Hub OAuth card is rendered.
        await tester.tap(find.byKey(const ValueKey('detail-oauth-gdrive')));
        await drainAsync();

        expect(
          find.byKey(const ValueKey('plugin-oauth-hub-gdrive')),
          findsOneWidget,
        );
        expect(find.text('通过官方本地网页版完成授权（推荐）'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('plugin-oauth-hub-gdrive')));
        await drainAsync();

        expect(find.byType(HubWebViewPage), findsOneWidget);
        expect(find.textContaining('官方插件授权 · Google Drive'), findsOneWidget);
      },
    );

    testWidgets(
      'Inline <plugin-card> offers official local Hub OAuth alongside native credential sheet',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.6.0',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/#t=ready',
          ),
        );
        addTearDown(fake.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              agyConfigProvider.overrideWith(
                () => _StubAgyConfigController(
                  const AgyConfigState(plugins: [gdriveLocal]),
                ),
              ),
              pluginMarketplaceProvider.overrideWith(
                () => _StubPluginMarketplaceNotifier(
                  const PluginMarketplaceState(),
                ),
              ),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) => Text('HUB_PAGE:$currentUrl'),
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: Scaffold(
                body: AssistantRichContent(
                  markdown:
                      '请先连接 Google Drive：\n\n<plugin-card catalog-id="gdrive"></plugin-card>',
                  style: const TextStyle(fontSize: 14),
                  onLinkTap: (_, _) {},
                  imageBuilder: (_, _, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('inline-plugin-card-auth-gdrive')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('inline-plugin-card-hub-auth-gdrive')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('inline-plugin-card-hub-auth-gdrive')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(HubWebViewPage), findsOneWidget);
        expect(find.textContaining('官方插件授权 · Google Drive'), findsOneWidget);
      },
    );

    testWidgets(
      'Non-OAuth / unrecognized installed plugins also expose official local Hub fallback in detail and credentials sheet',
      (tester) async {
        final flutterEntry = kCuratedMarketplacePlugins.firstWhere(
          (e) => e.id == 'flutter',
        );
        const flutterLocal = AgyPluginItem(
          id: 'flutter',
          name: 'Dart and Flutter',
          description: 'Official Dart and Flutter skills.',
          version: '1.0.0',
          dirPath: '/tmp/nonexistent-flutter-plugin',
          manifestPath: '/tmp/nonexistent-flutter-plugin/plugin.json',
          scope: 'global',
          enabled: true,
          skillCount: 1,
        );
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.6.0',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/#t=ready',
          ),
        );
        addTearDown(fake.dispose);

        Future<void> drainAsync() async {
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              agyConfigProvider.overrideWith(
                () => _StubAgyConfigController(
                  const AgyConfigState(plugins: [flutterLocal]),
                ),
              ),
              pluginMarketplaceProvider.overrideWith(
                () => _StubPluginMarketplaceNotifier(
                  const PluginMarketplaceState(),
                ),
              ),
              runtimeToolchainProvider.overrideWith(
                () => _StubToolchainController(
                  const RuntimeToolchainStatus(
                    probed: true,
                    executionMode: 'appine',
                    available: {'curl', 'git', 'jq', 'python3', 'node'},
                  ),
                ),
              ),
              pluginDetailAllowNetworkProvider.overrideWithValue(false),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) => Text('HUB_PAGE:$currentUrl'),
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: PluginDetailPage(
                entry: flutterEntry,
                initialLocalPlugin: flutterLocal,
              ),
            ),
          ),
        );
        await drainAsync();

        expect(
          find.byKey(const ValueKey('detail-hub-auth-flutter')),
          findsOneWidget,
        );
        expect(find.text('在官方本地网页版配置'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('detail-cred-flutter')));
        await drainAsync();

        final fallbackBtn = find.byKey(
          const ValueKey('plugin-cred-hub-fallback-flutter'),
        );
        expect(fallbackBtn, findsOneWidget);
        await tester.ensureVisible(fallbackBtn);
        await tester.pumpAndSettle();
        await tester.tap(fallbackBtn);
        await drainAsync();

        expect(find.byType(HubWebViewPage), findsOneWidget);
        expect(find.textContaining('官方插件授权 ·'), findsOneWidget);
      },
    );

    test(
      'HubController stop awaits HubPhase.stopped so immediate reopen launches fresh Hub with new #t= token',
      () async {
        final fake = _FakeHubRuntimeChannel()
          ..asyncRebuildMode = true
          ..singleUsePerGeneration = true;
        addTearDown(fake.dispose);

        final container = ProviderContainer(
          overrides: [runtimeChannelProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        container.read(localRuntimeProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 1st open: launches gen=1 and consumes boot-gen-1.
        final first = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(route: 'c/conv-1', hostTheme: 'light');
        expect(first.ok, isTrue);
        expect(first.url, contains('#t=boot-gen-1'));
        expect(fake.startHubCalls, 1);

        // Stop (asynchronous 15ms teardown) + IMMEDIATE reopen without sleeping!
        final stopFuture = container.read(hubProvider.notifier).stop();
        final reopenFuture = container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(route: 'c/conv-1', hostTheme: 'light');

        await stopFuture;
        final second = await reopenFuture;

        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 2);
        expect(second.ok, isTrue);
        expect(second.hasBootstrapToken, isTrue);
        expect(second.url, contains('#t=boot-gen-2'));
      },
    );

    testWidgets(
      'HubWebViewPage error overlay 刷新令牌重试 restarts local Hub to mint a fresh #t= token',
      (tester) async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            nativeInstalled: true,
            installedVersion: '1.6.4',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/',
          ),
        )
          ..omitTokenUntilRestart = true
          ..singleUsePerGeneration = true;
        addTearDown(fake.dispose);

        late ValueChanged<String?> triggerError;
        String? lastUrl;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              runtimeChannelProvider.overrideWithValue(fake),
              hubWebViewBodyBuilderProvider.overrideWithValue(
                (
                  context, {
                  required currentUrl,
                  required onExternalNavigation,
                  required onProgress,
                  required onError,
                }) {
                  lastUrl = currentUrl;
                  triggerError = onError;
                  return Center(child: Text('WEBVIEW:$currentUrl'));
                },
              ),
            ],
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const HubWebViewPage(
                initialUrl: 'http://localhost:4400/',
                title: '官方本地网页版',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Simulate mainframe connection failure -> error overlay appears with Retry & Restart.
        triggerError('net::ERR_CONNECTION_REFUSED');
        await tester.pumpAndSettle();
        expect(find.text('本地官方网页版加载异常'), findsOneWidget);
        expect(find.text('重启本地 Hub'), findsOneWidget);

        // Tapping `刷新令牌重试` triggers forceTokenRestart and obtains a fresh #t= token.
        await tester.tap(find.text('刷新令牌重试'));
        await tester.pumpAndSettle();

        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 1);
        expect(lastUrl, contains('#t=boot-gen-1'));
      },
    );

    test(
      'App -> Hub sync: native local conversation mutation restarts already-running local Hub once on reopen while clean reopens stay instant',
      () async {
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            nativeInstalled: true,
            installedVersion: '1.6.4',
            hubPhase: HubPhase.stopped,
          ),
        )..asyncRebuildMode = true;
        addTearDown(fake.dispose);

        final container = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfigController(const AgyConfigState()),
            ),
          ],
        );
        addTearDown(container.dispose);

        // 1. Initial open boots local Hub -> captures current conversation seq (0).
        final first = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(first.ok, isTrue);
        expect(first.restarted, isFalse);
        expect(fake.startHubCalls, 1);
        expect(fake.stopHubCalls, 0);

        // 2. Reopen without any native conversation mutation -> reuses running Hub instantly.
        final second = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(second.ok, isTrue);
        expect(second.restarted, isFalse);
        expect(fake.startHubCalls, 1);
        expect(fake.stopHubCalls, 0);

        // 3. Native client sends/completes a local prompt -> marks local Hub stale.
        container.read(hubProvider.notifier).markLocalNativeConversationMutated();

        // 4. Next WebView open automatically restarts local Hub to reload fresh native turns.
        final third = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(third.ok, isTrue);
        expect(third.restarted, isTrue);
        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 2);

        // 5. Reopening again with no further native mutation does NOT restart again.
        final fourth = await container
            .read(hubProvider.notifier)
            .resolveFreshWebViewUrl(hostTheme: 'light');
        expect(fourth.ok, isTrue);
        expect(fourth.restarted, isFalse);
        expect(fake.stopHubCalls, 1);
        expect(fake.startHubCalls, 2);

        // 6. Another native mutation also forces Chrome Custom Tabs entry to restart stale Hub.
        container.read(localNativeConversationSeqProvider.notifier).bump();
        final fifth = await container
            .read(hubProvider.notifier)
            .resolveFreshBrowserUrl(hostTheme: 'light');
        expect(fifth.ok, isTrue);
        expect(fifth.restarted, isTrue);
        expect(fake.stopHubCalls, 2);
        expect(fake.startHubCalls, 3);
      },
    );

    test(
      'Hub -> App sync: syncAfterWebExit restarts only agy acp when idle on local host, deduplicates concurrent calls, and skips when busy or stopped or SSH',
      () async {
        final gate = Completer<void>();
        final fake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.running,
            port: 39000,
            token: 'test-token',
            nativeInstalled: true,
            installedVersion: '1.6.4',
            hubPhase: HubPhase.running,
            hubPort: 4400,
            hubUrl: 'http://localhost:4400/',
          ),
        )..restartAcpGate = gate;
        addTearDown(fake.dispose);

        final container = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfigController(const AgyConfigState()),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Hydrate localRuntimeProvider so status.isRunning == true.
        container.read(localRuntimeProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Concurrent syncAfterWebExit() calls deduplicate into a single restartAcp()
        // and NEVER stop Hub or spawn an extra CLI plugin process.
        final f1 = container.read(hubProvider.notifier).syncAfterWebExit();
        final f2 = container.read(hubProvider.notifier).syncAfterWebExit();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(fake.restartAcpCalls, 1);
        expect(fake.stopHubCalls, 0);
        expect(fake.runPluginCommandCalls, 0);
        gate.complete();
        await Future.wait([f1, f2]);
        expect(fake.restartAcpCalls, 1);

        // Busy native chat turn must NEVER be interrupted by restartAcp().
        final busyContainer = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfigController(const AgyConfigState()),
            ),
            chatProvider.overrideWith(
              () => _StubChatController(const ChatState(isSending: true)),
            ),
          ],
        );
        addTearDown(busyContainer.dispose);
        busyContainer.read(localRuntimeProvider);
        busyContainer.read(chatProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        fake.restartAcpGate = null;
        await busyContainer.read(hubProvider.notifier).syncAfterWebExit();
        expect(fake.restartAcpCalls, 1);

        // Stopped local runtime must NOT call restartAcp().
        final stoppedFake = _FakeHubRuntimeChannel(
          initial: const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.6.4',
          ),
        );
        addTearDown(stoppedFake.dispose);
        final stoppedContainer = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(stoppedFake),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfigController(const AgyConfigState()),
            ),
          ],
        );
        addTearDown(stoppedContainer.dispose);
        stoppedContainer.read(localRuntimeProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await stoppedContainer.read(hubProvider.notifier).syncAfterWebExit();
        expect(stoppedFake.restartAcpCalls, 0);

        // SSH active host must NOT call local restartAcp().
        final sshContainer = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfigController(const AgyConfigState()),
            ),
            hostsProvider.overrideWith(
              () => _StubHostsController(
                const HostsState(
                  active: HostRef.ssh('srv-1'),
                ),
              ),
            ),
          ],
        );
        addTearDown(sshContainer.dispose);
        sshContainer.read(localRuntimeProvider);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await sshContainer.read(hubProvider.notifier).syncAfterWebExit();
        expect(fake.restartAcpCalls, 1);
      },
    );
  });
}

class _StubChatController extends ChatController {
  _StubChatController(this._initial);

  final ChatState _initial;

  @override
  ChatState build() => _initial;
}

class _StubHostsController extends HostsController {
  _StubHostsController(this._initial);

  final HostsState _initial;

  @override
  HostsState build() => _initial;
}

class _StubAgyConfigController extends AgyConfigController {
  _StubAgyConfigController(this._initial);

  final AgyConfigState _initial;

  @override
  AgyConfigState build() => _initial;

  @override
  Future<void> refresh() async {}
}

class _StubPluginMarketplaceNotifier extends PluginMarketplaceNotifier {
  _StubPluginMarketplaceNotifier(this._initial);

  final PluginMarketplaceState _initial;

  @override
  PluginMarketplaceState build() => _initial;

  @override
  Future<void> refreshInstalledFromCli() async {}
}

class _StubToolchainController extends RuntimeToolchainController {
  _StubToolchainController(this._initial);

  final RuntimeToolchainStatus _initial;

  @override
  RuntimeToolchainStatus build() => _initial;
}
