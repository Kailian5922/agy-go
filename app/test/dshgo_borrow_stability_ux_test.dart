import 'dart:async';

import 'package:acp_client/acp_client.dart';
import 'package:agy_go/runtime/runtime_channel.dart';
import 'package:agy_go/runtime/runtime_models.dart';
import 'package:agy_go/state/acp_diagnostics.dart';
import 'package:agy_go/state/chat_state.dart';
import 'package:agy_go/state/connection_state.dart';
import 'package:agy_go/state/hosts_state.dart';
import 'package:agy_go/state/runtime_state.dart';
import 'package:agy_go/state/settings_state.dart';
import 'package:agy_go/state/system_state.dart';
import 'package:agy_go/ui/common/app_haptics.dart';
import 'package:agy_go/ui/remote/ssh_hosts_screen.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecureStorage extends FlutterSecureStorage {
  _InMemorySecureStorage() : super();

  final Map<String, String> store = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => store[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      store.remove(key);
    } else {
      store[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    store.remove(key);
  }
}

class _FakeMaintenanceRuntimeChannel extends RuntimeChannel {
  final _events = StreamController<RuntimeEvent>.broadcast();
  RuntimeStatus status = const RuntimeStatus(
    phase: RuntimePhase.running,
    appineInstalled: true,
    installedVersion: '1.6.1',
    port: 18765,
  );
  bool? lastMaintenanceToggle;
  Map<String, Object?>? lastRepairArgs;

  @override
  Future<RuntimeStatus> getStatus() async => status;

  @override
  Future<List<String>> getLogs() async => const [];

  @override
  Future<PhoneStorageStatus> storageStatus() async => const PhoneStorageStatus();

  @override
  Future<List<SafMountInfo>> listSafMounts() async => const [];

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
  Future<RuntimeStatus> setMaintenanceMode(bool enabled) async {
    lastMaintenanceToggle = enabled;
    status = RuntimeStatus(
      phase: enabled ? RuntimePhase.installed : status.phase,
      appineInstalled: status.appineInstalled,
      installedVersion: status.installedVersion,
      maintenanceModeEnabled: enabled,
    );
    return status;
  }

  @override
  Future<Map<String, Object?>> repairExtensionsConfig({
    bool clearPlugins = true,
    bool clearMcp = true,
  }) async {
    lastRepairArgs = {'clearPlugins': clearPlugins, 'clearMcp': clearMcp};
    return const {
      'backupDir': '/root/backups/extensions-20261220',
      'clearedItems': ['plugins', 'mcp.json'],
      'restarted': true,
    };
  }

  @override
  Stream<RuntimeEvent> events() => _events.stream;

  void dispose() {
    unawaited(_events.close());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppHaptics.configure(
      detectedTier: HapticMotorTier.linear,
      preference: HapticPreference.auto,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('Motor-tier adaptive haptics', () {
    test('rotor tier skips micro ticks while keeping deliberate tap and confirm', () async {
      final calls = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              calls.add(call.arguments);
            }
            return null;
          });

      AppHaptics.configure(
        detectedTier: HapticMotorTier.rotor,
        preference: HapticPreference.auto,
      );
      expect(AppHaptics.effectiveTier, HapticMotorTier.rotor);

      AppHaptics.tick();
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);

      AppHaptics.tap();
      AppHaptics.confirm();
      await Future<void>.delayed(Duration.zero);
      expect(calls, [
        'HapticFeedbackType.selectionClick',
        'HapticFeedbackType.mediumImpact',
      ]);

      // Off preference suppresses all haptics regardless of hardware tier.
      calls.clear();
      AppHaptics.configure(
        detectedTier: HapticMotorTier.linear,
        preference: HapticPreference.off,
      );
      expect(AppHaptics.effectiveTier, HapticMotorTier.none);
      AppHaptics.tick();
      AppHaptics.tap();
      AppHaptics.confirm();
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);

      // Linear tier fires micro ticks cleanly.
      AppHaptics.configure(
        detectedTier: HapticMotorTier.linear,
        preference: HapticPreference.linear,
      );
      AppHaptics.tick();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['HapticFeedbackType.selectionClick']);
    });

    test('SettingsController persists hapticPreference and DeviceSystemInfo parses tier', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _InMemorySecureStorage();
      final container = ProviderContainer(
        overrides: [secureStorageProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      expect(
        DeviceSystemInfo.fromMap({'hapticMotorTier': 'rotor'}).hapticMotorTier,
        HapticMotorTier.rotor,
      );
      expect(
        DeviceSystemInfo.fromMap({'hapticMotorTier': 'none'}).hapticMotorTier,
        HapticMotorTier.none,
      );

      final notifier = container.read(settingsProvider.notifier);
      await notifier.setHapticPreference(HapticPreference.rotor);
      expect(container.read(settingsProvider).hapticPreference, HapticPreference.rotor);
      expect(AppHaptics.preference, HapticPreference.rotor);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('agy.hapticPreference'), 'rotor');
    });
  });

  group('SSH secret redaction and explicit clear controls', () {
    test('HostsController inspects presence without leaking values and supports explicit clear', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _InMemorySecureStorage();
      final container = ProviderContainer(
        overrides: [secureStorageProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(hostsProvider.notifier);
      const host = SshHostConfig(
        id: 'ssh-1',
        name: 'Mac Mini',
        host: '192.168.1.8',
        username: 'dev',
        authMethod: SshAuthMethod.password,
      );

      await ctrl.saveSshHost(
        host,
        secrets: const SshHostSecrets(password: 'super-secret-pw'),
      );

      final presence = await ctrl.inspectSecretPresence('ssh-1');
      expect(presence.hasPassword, isTrue);
      expect(presence.hasPrivateKey, isFalse);

      // Saving metadata with no new secret and clearPassword=false preserves saved password.
      await ctrl.saveSshHost(host.copyWith(name: 'Mac Mini Studio'));
      expect((await ctrl.loadSecrets('ssh-1')).password, 'super-secret-pw');

      // Explicit clearPassword=true removes the secret from secure storage.
      await ctrl.saveSshHost(host, clearPassword: true);
      expect((await ctrl.loadSecrets('ssh-1')).password, isNull);
      expect((await ctrl.inspectSecretPresence('ssh-1')).hasPassword, isFalse);
    });

    testWidgets('SshHostsScreen editor never pre-fills plaintext password and shows clear toggle', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final storage = _InMemorySecureStorage();
      const secretPw = 'DO_NOT_ECHO_PLAINTEXT_999';
      const host = SshHostConfig(
        id: 'ssh-redacted',
        name: 'Home Box',
        host: '10.0.0.5',
        username: 'alice',
        authMethod: SshAuthMethod.password,
      );

      final container = ProviderContainer(
        overrides: [secureStorageProvider.overrideWithValue(storage)],
      );
      addTearDown(container.dispose);

      await container
          .read(hostsProvider.notifier)
          .saveSshHost(host, secrets: const SshHostSecrets(password: secretPw));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildLightTheme(),
            home: const SshHostsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap edit icon on the saved host card.
      final editBtn = find.byTooltip('编辑');
      expect(editBtn, findsOneWidget);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      // Plaintext secret must NEVER appear anywhere in the widget tree.
      expect(find.textContaining(secretPw), findsNothing);
      // Saved presence badge and explicit clear toggle must be visible.
      expect(find.textContaining('不回显明文'), findsOneWidget);
      expect(find.text('清除'), findsOneWidget);

      // Tapping '清除' marks credential for deletion and toggles label to '撤销清除'.
      await tester.tap(find.text('清除'));
      await tester.pumpAndSettle();
      expect(find.text('撤销清除'), findsOneWidget);
      expect(find.textContaining('保存后将清除已存凭据'), findsOneWidget);
    });
  });

  group('Maintenance mode & safe extensions repair', () {
    test('RuntimeStatus parses maintenanceModeEnabled and LocalRuntimeController forwards RPCs', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _InMemorySecureStorage();
      final fakeChannel = _FakeMaintenanceRuntimeChannel();
      addTearDown(fakeChannel.dispose);

      expect(
        RuntimeStatus.fromMap({'phase': 'installed', 'maintenanceModeEnabled': true})
            .maintenanceModeEnabled,
        isTrue,
      );

      final container = ProviderContainer(
        overrides: [
          secureStorageProvider.overrideWithValue(storage),
          runtimeChannelProvider.overrideWithValue(fakeChannel),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(localRuntimeProvider.notifier);
      await ctrl.setMaintenanceMode(true);
      expect(fakeChannel.lastMaintenanceToggle, isTrue);
      expect(container.read(localRuntimeProvider).status.maintenanceModeEnabled, isTrue);

      final repair = await ctrl.repairExtensionsConfig(
        clearPlugins: true,
        clearMcp: true,
      );
      expect(fakeChannel.lastRepairArgs, {'clearPlugins': true, 'clearMcp': true});
      expect(repair['backupDir'], '/root/backups/extensions-20261220');
      expect(repair['restarted'], isTrue);
    });
  });

  group('Antigravity (agy) ACP integration hardening', () {
    test('selectApiKeyAuthMethodId prefers gemini-api-key and ignores OAuth-only methods', () {
      expect(
        selectApiKeyAuthMethodId(const [
          AcpAuthMethod(id: 'google-oauth', name: 'Google'),
          AcpAuthMethod(id: 'gemini-api-key', name: 'Gemini API Key'),
        ]),
        'gemini-api-key',
      );
      expect(
        selectApiKeyAuthMethodId(const [
          AcpAuthMethod(id: 'custom_api_key', name: 'API Key'),
        ]),
        'custom_api_key',
      );
      expect(
        selectApiKeyAuthMethodId(const [
          AcpAuthMethod(id: 'google-oauth', name: 'Google'),
        ]),
        isNull,
      );
    });

    test('detectAcpDiagnostic classifies plugin/MCP timeout, OAuth expiry, and redacted crashes scoped to latest launch', () {
      // Old launch had an MCP timeout, latest launch is clean -> must NOT trigger stale banner.
      final cleanAfterRestart = detectAcpDiagnostic(
        const [
          '[system] [runtime] launching (appine, cwd=/root/workspace)',
          '[acp] W1219 11:36:19 session_handlers.go:116] Listing the MCP servers of config files and plugins: context deadline exceeded; not reserving their names',
          '[system] [runtime] launching (appine, cwd=/root/workspace)',
          '[system] [bridge] Flutter client attached on 127.0.0.1:40469',
        ],
        isRunning: true,
      );
      expect(cleanAfterRestart, isNull);

      // Active launch with plugin/MCP preload timeout -> pluginOrMcpTimeout.
      final mcpHint = detectAcpDiagnostic(
        const [
          '[system] [runtime] launching (appine, cwd=/root/workspace)',
          '[acp] W1219 11:58:17 session_handlers.go:689] Failed to preload the session\'s MCP servers: context deadline exceeded',
        ],
        isRunning: true,
      );
      expect(mcpHint?.kind, AcpDiagnosticKind.pluginOrMcpTimeout);

      // Benign startup noise emitted on every `agy acp` boot (even when logged in and
      // replying at 400+ tok/s) must NEVER trigger a false-positive login banner.
      const benignStartupLogs = [
        '[system] [runtime] launching (appine, cwd=/root/workspace)',
        '[acp] W1220 05:02:33 cache.go:303] Cache(userInfo): Singleflight refresh failed: error getting token source: You are not logged into Antigravity.',
        '[acp] W1220 05:02:34 cache.go:303] Cache(peopleInfo): Singleflight refresh failed: error getting token source: You are not logged into Antigravity.',
        '[acp] E1220 05:02:34 errorreport.go:271] error getting token source: You are not logged into Antigravity.',
        '[acp] W1220 05:02:34 rpcs_plugin_auth.go:133] Not reloading plugin MCP servers: cannot get the signed-in user: error getting token source: You are not logged into Antigravity.',
      ];
      expect(
        detectAcpDiagnostic(benignStartupLogs, isRunning: true, isApiKeyMode: false),
        isNull,
      );

      // Crash with secret literal in stderr -> processCrash with GEMINI_API_KEY redacted.
      const secretKey = 'AIzaSyTestSecretKey9876543210abcdef';
      final crashHint = detectAcpDiagnostic(
        const [
          '[system] [runtime] launching (appine, cwd=/root/workspace)',
          '[error] fatal handshake failed with key AIzaSyTestSecretKey9876543210abcdef',
        ],
        isRunning: false,
        runtimeError: 'agy exited unexpectedly with code 1',
        apiKey: secretKey,
      );
      expect(crashHint?.kind, AcpDiagnosticKind.processCrash);
      expect(crashHint?.detail, isNot(contains(secretKey)));
    });

    test('ChatController.cancel() force-settles wedged session/prompt after cancelForceSettleDuration', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _InMemorySecureStorage();
      final fakeChannel = _FakeMaintenanceRuntimeChannel();
      addTearDown(fakeChannel.dispose);

      final transport = _HangingPromptAcpTransport();
      final client = AcpClient(transport);
      addTearDown(() async {
        await client.close();
        await transport.close();
      });
      final init = await client.initialize();
      final conn = HostConnection(
        host: const HostRef.local(),
        label: '本机引擎',
        client: client,
        initResult: init,
        defaultCwd: '/tmp',
      );

      final container = ProviderContainer(
        overrides: [
          secureStorageProvider.overrideWithValue(storage),
          runtimeChannelProvider.overrideWithValue(fakeChannel),
          activeConnectionProvider.overrideWith(() => _StubConnController(conn)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(activeConnectionProvider.future);
      final chatCtrl = container.read(chatProvider.notifier);
      chatCtrl.cancelForceSettleDuration = const Duration(milliseconds: 60);

      // Start a prompt whose RPC response is deliberately dropped by the server.
      unawaited(chatCtrl.send('hello hanging turn'));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(container.read(chatProvider).isSending, isTrue);

      // Cancel unlocks UI immediately and arms the force-settle timer.
      await chatCtrl.cancel();
      expect(container.read(chatProvider).isSending, isFalse);

      // Wait past the 60ms force-settle window and verify the lock was force-released.
      await Future<void>.delayed(const Duration(milliseconds: 110));
      final events = container.read(chatProvider).turnEvents;
      expect(
        events.any((e) => e.label.contains('强制释放会话锁')),
        isTrue,
      );
    });
  });
}

class _StubConnController extends ActiveConnectionController {
  _StubConnController(this._conn);

  final HostConnection _conn;

  @override
  Future<HostConnection?> build() async => _conn;
}

class _HangingPromptAcpTransport extends AcpTransport {
  final _incoming = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get incoming => _incoming.stream;

  @override
  String get kind => 'hanging_test';

  @override
  Future<void> send(Map<String, Object?> message) async {
    final method = message['method'];
    final id = message['id'];
    if (method == 'initialize' && id != null) {
      _incoming.add({
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          'protocolVersion': 1,
          'agentCapabilities': {'loadSession': true},
        },
      });
    } else if (method == 'session/new' && id != null) {
      _incoming.add({
        'jsonrpc': '2.0',
        'id': id,
        'result': {'sessionId': 'sess-hang-1'},
      });
    } else if (method == 'session/cancel' && id != null) {
      _incoming.add({'jsonrpc': '2.0', 'id': id, 'result': <String, Object?>{}});
    }
    // Intentionally never reply to `session/prompt` to simulate a dropped cancel reply.
  }

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }
}
