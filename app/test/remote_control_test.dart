import 'dart:async';

import 'package:agy_go/runtime/runtime_channel.dart';
import 'package:agy_go/runtime/runtime_models.dart';
import 'package:agy_go/state/commands_state.dart';
import 'package:agy_go/state/remote_control_state.dart';
import 'package:agy_go/state/runtime_state.dart';
import 'package:agy_go/state/settings_state.dart';
import 'package:agy_go/ui/features/all_features_page.dart';
import 'package:agy_go/ui/shell/sessions_drawer.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRuntimeChannel extends RuntimeChannel {
  _FakeRuntimeChannel({RuntimeStatus? initial})
    : _status =
          initial ??
          const RuntimeStatus(
            phase: RuntimePhase.installed,
            nativeInstalled: true,
            installedVersion: '1.5.20',
          );

  final _events = StreamController<RuntimeEvent>.broadcast();
  RuntimeStatus _status;
  int startRemoteControlCalls = 0;
  int stopRemoteControlCalls = 0;
  String? nextReadyUrl;
  String? nextError;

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
  }) async {}

  @override
  Future<PhoneStorageStatus> setPhoneStorage(bool enabled) async =>
      const PhoneStorageStatus();

  @override
  Future<void> setPreferProot(bool enabled) async {}

  @override
  Future<void> startRemoteControl() async {
    startRemoteControlCalls++;
    if (nextError != null) {
      _emitStatus(
        RuntimeStatus(
          phase: _status.phase,
          nativeInstalled: _status.nativeInstalled,
          installedVersion: _status.installedVersion,
          remoteControlPhase: RemoteControlPhase.error,
          remoteControlError: nextError,
        ),
      );
      return;
    }
    _emitStatus(
      RuntimeStatus(
        phase: _status.phase,
        nativeInstalled: _status.nativeInstalled,
        installedVersion: _status.installedVersion,
        remoteControlPhase: RemoteControlPhase.running,
        remoteControlUrl: nextReadyUrl ?? kAntigravityWebUrl,
      ),
    );
  }

  @override
  Future<void> stopRemoteControl() async {
    stopRemoteControlCalls++;
    _emitStatus(
      RuntimeStatus(
        phase: _status.phase,
        nativeInstalled: _status.nativeInstalled,
        installedVersion: _status.installedVersion,
        remoteControlPhase: RemoteControlPhase.stopped,
      ),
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
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Remote Control pure helpers & models', () {
    test('extractAntigravityWebUrl prefers /r/<instance-id> handoff links', () {
      expect(
        extractAntigravityWebUrl(
          '\x1B[36mOpen https://antigravity.google.com/r/phone-7?p=c%2Fabc.\x1B[0m',
        ),
        'https://antigravity.google.com/r/phone-7?p=c%2Fabc',
      );
      expect(
        extractAntigravityWebUrl('Ready at https://antigravity.google.com).'),
        'https://antigravity.google.com',
      );
      expect(extractAntigravityWebUrl('https://google.com'), isNull);
    });

    test('detectRemoteControlCliError maps auth/policy/api-key failures', () {
      expect(
        detectRemoteControlCliError('not signed in: run `agy`'),
        contains('Google 账号'),
      );
      expect(
        detectRemoteControlCliError(
          '[RemoteControl] Staying disconnected: remote-control-setting-enabled Mendel flag is off',
        ),
        contains('Remote Control'),
      );
      expect(
        detectRemoteControlCliError('GEMINI_API_KEY is not supported'),
        contains('API Key'),
      );
      expect(detectRemoteControlCliError('Service started'), isNull);
    });

    test('parseSshRemoteControlRunning handles systemd & fallback daemon markers', () {
      expect(
        parseSshRemoteControlRunning(
          const SshCommandOutput(
            stdout: 'AGY_GO_RC_FALLBACK_RUNNING pid=4242\n',
            stderr: '',
            exitCode: 0,
          ),
        ),
        isTrue,
      );
      expect(
        parseSshRemoteControlRunning(
          const SshCommandOutput(
            stdout: 'Remote Control daemon is running\n',
            stderr: '',
            exitCode: 0,
          ),
        ),
        isTrue,
      );
      expect(
        parseSshRemoteControlRunning(
          const SshCommandOutput(
            stdout: 'Remote Control daemon is not running\n',
            stderr: '',
            exitCode: 0,
          ),
        ),
        isFalse,
      );
    });

    test('RuntimeStatus.fromMap parses remoteControl fields', () {
      final st = RuntimeStatus.fromMap({
        'phase': 'running',
        'nativeInstalled': true,
        'remoteControlPhase': 'running',
        'remoteControlUrl': 'https://antigravity.google.com/r/inst-1',
      });
      expect(st.remoteControlPhase, RemoteControlPhase.running);
      expect(st.isRemoteControlRunning, isTrue);
      expect(st.remoteControlUrl, 'https://antigravity.google.com/r/inst-1');
    });

    test('/remote-control and /web resolve in built-in slash command catalog', () {
      final byName = resolveSlashCommand(
        builtInAgySlashCommands,
        'remote-control',
      );
      final byAlias = resolveSlashCommand(builtInAgySlashCommands, 'web');
      expect(byName?.name, 'remote-control');
      expect(byAlias?.name, 'remote-control');
    });
  });

  group('RemoteControlController state machine', () {
    test('blocks local start in Gemini API Key mode with needsEngineSetup', () async {
      SharedPreferences.setMockInitialValues({'agy.authMode': 'gemini_api_key'});
      final fake = _FakeRuntimeChannel();
      addTearDown(fake.dispose);

      final container = ProviderContainer(
        overrides: [runtimeChannelProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      // Wait for settings hydration.
      container.read(settingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.read(localRuntimeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final res = await container
          .read(remoteControlProvider.notifier)
          .ensureStarted();
      expect(res.ok, isFalse);
      expect(res.needsEngineSetup, isTrue);
      expect(fake.startRemoteControlCalls, 0);
    });

    test('starts local daemon, returns captured URL, opens Custom Tabs, and stops cleanly', () async {
      final fake = _FakeRuntimeChannel()
        ..nextReadyUrl = 'https://antigravity.google.com/r/my-phone';
      addTearDown(fake.dispose);

      final launched = <(Uri, bool)>[];
      final container = ProviderContainer(
        overrides: [
          runtimeChannelProvider.overrideWithValue(fake),
          webUrlLauncherProvider.overrideWithValue((uri, {external = false}) async {
            launched.add((uri, external));
            return true;
          }),
        ],
      );
      addTearDown(container.dispose);

      container.read(settingsProvider);
      container.read(localRuntimeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final res = await container
          .read(remoteControlProvider.notifier)
          .ensureStarted();
      expect(res.ok, isTrue);
      expect(res.url, 'https://antigravity.google.com/r/my-phone');
      expect(fake.startRemoteControlCalls, 1);
      expect(container.read(remoteControlProvider).isRunning, isTrue);

      final opened = await container
          .read(remoteControlProvider.notifier)
          .openWebUi();
      expect(opened, isTrue);
      expect(launched.single.$1.toString(), 'https://antigravity.google.com/r/my-phone');
      expect(launched.single.$2, isFalse);

      await container.read(remoteControlProvider.notifier).stop();
      expect(fake.stopRemoteControlCalls, 1);
      expect(container.read(remoteControlProvider).phase, RemoteControlPhase.stopped);
    });
  });

  group('Remote Control UI widgets', () {
    testWidgets('SessionsDrawer renders WebModeButton without overflow on narrow width and taps straight into Custom Tabs when running', (tester) async {
      final fake = _FakeRuntimeChannel(
        initial: const RuntimeStatus(
          phase: RuntimePhase.running,
          nativeInstalled: true,
          installedVersion: '1.5.20',
          remoteControlPhase: RemoteControlPhase.running,
          remoteControlUrl: 'https://antigravity.google.com/r/live-phone',
        ),
      );
      addTearDown(fake.dispose);

      final launched = <(Uri, bool)>[];
      var drawerClosed = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            webUrlLauncherProvider.overrideWithValue((uri, {external = false}) async {
              launched.add((uri, external));
              return true;
            }),
          ],
          child: MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 264,
                child: SessionsDrawer(
                  onClose: () => drawerClosed = true,
                  onOpen: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const ValueKey('drawer-web-mode-btn'));
      expect(btn, findsOneWidget);

      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(drawerClosed, isTrue);
      expect(launched.length, 1);
      expect(launched.single.$1.toString(), 'https://antigravity.google.com/r/live-phone');
      expect(launched.single.$2, isFalse);

      // Long press opens the Remote Control management sheet.
      await tester.longPress(btn);
      await tester.pumpAndSettle();
      expect(find.text('官方网页版'), findsOneWidget);
      expect(find.text('停止 Remote Control 隧道'), findsOneWidget);
    });

    testWidgets('AllFeaturesPage displays 官方网页版 card', (tester) async {
      final fake = _FakeRuntimeChannel();
      addTearDown(fake.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [runtimeChannelProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: buildLightTheme(),
            home: const AllFeaturesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('官方网页版'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('官方网页版'), findsOneWidget);
    });
  });
}
