import 'dart:async';

import 'package:acp_client/acp_client.dart';
import 'package:agy_go/runtime/runtime_channel.dart';
import 'package:agy_go/runtime/runtime_models.dart';
import 'package:agy_go/state/agy_config_state.dart';
import 'package:agy_go/state/chat_state.dart';
import 'package:agy_go/state/connection_state.dart';
import 'package:agy_go/state/runtime_state.dart';
import 'package:agy_go/state/settings_state.dart';
import 'package:agy_go/ui/chat/model_sheet.dart';
import 'package:agy_go/ui/features/agy_customizations_pages.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAgentRuntimeChannel extends RuntimeChannel {
  _FakeAgentRuntimeChannel({
    RuntimePhase initialPhase = RuntimePhase.running,
  }) : _status = RuntimeStatus(
         phase: initialPhase,
         nativeInstalled: true,
         installedVersion: '1.6.0',
         port: initialPhase == RuntimePhase.running ? 43123 : null,
         token: initialPhase == RuntimePhase.running ? 'tok-1' : null,
       );

  final _events = StreamController<RuntimeEvent>.broadcast();
  RuntimeStatus _status;
  final List<String> recordedAgents = [];
  int stopCalls = 0;
  int startCalls = 0;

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
  }) async {
    recordedAgents.add(activeMainAgent);
    _status = RuntimeStatus(
      phase: _status.phase,
      nativeInstalled: _status.nativeInstalled,
      installedVersion: _status.installedVersion,
      port: _status.port,
      token: _status.token,
      activeMainAgent: activeMainAgent,
    );
  }

  @override
  Future<PhoneStorageStatus> setPhoneStorage(bool enabled) async =>
      const PhoneStorageStatus();

  @override
  Future<void> setRuntimeMode(String mode) async {}

  @override
  Future<void> setPreferProot(bool enabled) async {}

  @override
  Future<void> stop() async {
    stopCalls++;
    _status = RuntimeStatus(
      phase: RuntimePhase.installed,
      nativeInstalled: true,
      installedVersion: '1.6.0',
      activeMainAgent: _status.activeMainAgent,
    );
    _events.add(RuntimeStatusEvent(_status));
  }

  @override
  Future<void> start({
    bool? phoneStorage,
    List<String>? extraBinds,
    String? workingDir,
  }) async {
    startCalls++;
    _status = RuntimeStatus(
      phase: RuntimePhase.running,
      nativeInstalled: true,
      installedVersion: '1.6.0',
      port: 43123 + startCalls,
      token: 'tok-${startCalls + 1}',
      activeMainAgent: _status.activeMainAgent,
    );
    _events.add(RuntimeStatusEvent(_status));
  }

  @override
  Stream<RuntimeEvent> events() => _events.stream;

  void dispose() {
    unawaited(_events.close());
  }
}

class _StubAgyConfig extends AgyConfigController {
  _StubAgyConfig(this._initial);

  final AgyConfigState _initial;

  @override
  AgyConfigState build() => _initial;

  @override
  Future<void> refresh() async {}
}

class _StubConnection extends ActiveConnectionController {
  _StubConnection(this._conn);

  final HostConnection? _conn;

  @override
  Future<HostConnection?> build() async => _conn;
}

class _StubChat extends ChatController {
  _StubChat(this._initial);

  final ChatState _initial;

  @override
  ChatState build() => _initial;

  @override
  Future<String?> prepareDraftSession({bool forceRefresh = false}) async =>
      null;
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

  group('Main Agent selection & sanitization (Issue #13)', () {
    test('normalizeMainAgentName strips default/unsafe strings and keeps valid agent IDs', () {
      expect(normalizeMainAgentName(null), '');
      expect(normalizeMainAgentName(''), '');
      expect(normalizeMainAgentName('default'), '');
      expect(normalizeMainAgentName('DEFAULT'), '');
      expect(normalizeMainAgentName('--flag'), '');
      expect(normalizeMainAgentName('bad; rm -rf /'), '');
      expect(normalizeMainAgentName('  architect  '), 'architect');
      expect(normalizeMainAgentName('my-plugin:helper_1'), 'my-plugin:helper_1');
    });

    test('AgyConfigState.mainAgents filters mainAgent:true and prefers workspace > global > plugin', () {
      const state = AgyConfigState(
        customAgents: [
          AgyCustomAgentItem(
            name: 'architect',
            description: 'plugin version',
            body: '',
            filePath: '/p/agents/architect.md',
            scope: 'plugin',
            pluginId: 'demo-plugin',
            mainAgent: true,
          ),
          AgyCustomAgentItem(
            name: 'architect',
            description: 'workspace override',
            body: '',
            filePath: '/ws/.agents/agents/architect.md',
            scope: 'workspace',
            mainAgent: true,
          ),
          AgyCustomAgentItem(
            name: 'sub-only',
            description: 'background only',
            body: '',
            filePath: '/home/.gemini/config/agents/sub-only.md',
            scope: 'global',
            mainAgent: false,
            subagent: true,
          ),
          AgyCustomAgentItem(
            name: 'plugin-auditor',
            description: 'from plugin',
            body: '',
            filePath: '/p/agents/plugin-auditor.md',
            scope: 'plugin',
            pluginId: 'security-kit',
            mainAgent: true,
          ),
        ],
      );

      final mains = state.mainAgents;
      expect(mains.map((a) => a.name).toList(), ['architect', 'plugin-auditor']);
      expect(mains.first.scope, 'workspace');
      expect(mains.last.scopeLabel, '插件 · security-kit');
    });

    testWidgets(
      'CustomAgentsPage lets user pick a mainAgent, restarts running local ACP with --agent, and resets to default',
      (tester) async {
        final fake = _FakeAgentRuntimeChannel();
        addTearDown(fake.dispose);

        const agents = [
          AgyCustomAgentItem(
            name: 'architect',
            description: 'Architecture planner',
            body: '# Architect',
            filePath: '/tmp/architect.md',
            scope: 'global',
            mainAgent: true,
          ),
          AgyCustomAgentItem(
            name: 'sub-only',
            description: 'Subagent only',
            body: '# Sub',
            filePath: '/tmp/sub.md',
            scope: 'global',
            mainAgent: false,
            subagent: true,
          ),
          AgyCustomAgentItem(
            name: 'plugin-helper',
            description: 'Plugin main agent',
            body: '# Helper',
            filePath: '/tmp/plugin/agents/plugin-helper.md',
            scope: 'plugin',
            pluginId: 'devkit',
            mainAgent: true,
          ),
        ];

        final container = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfig(const AgyConfigState(customAgents: agents)),
            ),
            activeConnectionProvider.overrideWith(() => _StubConnection(null)),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildLightTheme(),
              home: const CustomAgentsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('agents-active-main-card')), findsOneWidget);
        expect(find.text('默认主 Agent（官方）'), findsOneWidget);
        expect(find.byKey(const ValueKey('agent-set-main-architect')), findsOneWidget);
        expect(find.byKey(const ValueKey('agent-set-main-plugin-helper')), findsOneWidget);
        expect(find.byKey(const ValueKey('agent-set-main-sub-only')), findsNothing);
        expect(find.text('仅子智能体'), findsOneWidget);

        // Select `architect` as Main Agent -> persists, passes activeMainAgent, and hot-restarts local ACP.
        await tester.tap(find.byKey(const ValueKey('agent-set-main-architect')));
        await tester.pumpAndSettle();

        expect(container.read(settingsProvider).activeMainAgent, 'architect');
        expect(fake.recordedAgents, contains('architect'));
        expect(fake.stopCalls, 1);
        expect(fake.startCalls, 1);
        expect(find.byKey(const ValueKey('agent-reset-default-btn')), findsOneWidget);
        expect(find.text('当前主用'), findsOneWidget);

        // Reset back to official default.
        await tester.tap(find.byKey(const ValueKey('agent-reset-default-btn')));
        await tester.pumpAndSettle();

        expect(container.read(settingsProvider).activeMainAgent, '');
        expect(fake.recordedAgents.last, '');
        expect(fake.stopCalls, 2);
        expect(fake.startCalls, 2);
      },
    );

    testWidgets(
      'Chat ModelModeSheet exposes Main Agent chips and switches cleanly',
      (tester) async {
        final fake = _FakeAgentRuntimeChannel(initialPhase: RuntimePhase.installed);
        final (clientTransport, agentTransport) = MemoryAcpTransport.pair();
        final client = AcpClient(clientTransport);
        addTearDown(() async {
          fake.dispose();
          await client.close();
          await agentTransport.close();
        });

        final conn = HostConnection(
          host: const HostRef.local(),
          label: '本机引擎',
          client: client,
          initResult: const AcpInitializeResult(
            protocolVersion: 1,
            capabilities: AcpAgentCapabilities(),
          ),
          defaultCwd: '/tmp',
        );

        final chatState = ChatState(
          transcript: const ChatTranscript(
            configOptions: [
              AcpConfigOption(
                id: 'model',
                name: 'Model',
                type: 'select',
                category: 'model',
                currentValue: 'gemini-3-pro',
                options: [
                  AcpConfigOptionValue(value: 'gemini-3-pro', name: 'Gemini 3 Pro'),
                ],
              ),
            ],
          ),
        );

        const agents = [
          AgyCustomAgentItem(
            name: 'code-reviewer',
            description: 'Strict code review',
            body: '# Reviewer',
            filePath: '/tmp/code-reviewer.md',
            scope: 'global',
            mainAgent: true,
          ),
        ];

        final container = ProviderContainer(
          overrides: [
            runtimeChannelProvider.overrideWithValue(fake),
            activeConnectionProvider.overrideWith(() => _StubConnection(conn)),
            chatProvider.overrideWith(() => _StubChat(chatState)),
            agyConfigProvider.overrideWith(
              () => _StubAgyConfig(const AgyConfigState(customAgents: agents)),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: buildLightTheme(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => FilledButton(
                    onPressed: () => unawaited(showModelModeSheet(ctx)),
                    child: const Text('OPEN_MODEL_SHEET'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OPEN_MODEL_SHEET'));
        await tester.pumpAndSettle();

        final chip = find.byKey(const ValueKey('model-sheet-agent-code-reviewer'));
        expect(find.byKey(const ValueKey('model-sheet-main-agent-section')), findsOneWidget);
        expect(find.byKey(const ValueKey('model-sheet-agent-default')), findsOneWidget);
        expect(chip, findsOneWidget);

        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();

        expect(container.read(settingsProvider).activeMainAgent, 'code-reviewer');
        expect(fake.recordedAgents, contains('code-reviewer'));
      },
    );
  });
}
