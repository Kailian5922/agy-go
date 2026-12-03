import 'package:acp_client/acp_client.dart';
import 'package:agy_go/app.dart';
import 'package:agy_go/state/chat_state.dart';
import 'package:agy_go/state/pet_state.dart';
import 'package:agy_go/state/phone_state.dart';
import 'package:agy_go/ui/pet/starling_pet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeededChatController extends ChatController {
  _SeededChatController(this._initial);
  final ChatState _initial;

  @override
  ChatState build() => _initial;

  void setStateForTest(ChatState next) => state = next;
}

class _SeededPetController extends PetController {
  _SeededPetController(this._initial);
  final PetSettingsState _initial;

  @override
  PetSettingsState build() => _initial;

  @override
  Future<void> setEnablePrismMode(bool enabled) async {
    state = state.copyWith(enablePrismMode: enabled);
  }

  @override
  Future<void> setPetSizeDp(int sizeDp) async {
    state = state.copyWith(petSizeDp: sizeDp.clamp(48, 112));
  }
}

ChatState _chatWithEffort(String effort) => ChatState(
  transcript: ChatTranscript(
    configOptions: [
      AcpConfigOption(
        id: 'thought_level',
        name: 'Thinking Effort',
        type: 'select',
        category: 'thought_level',
        currentValue: effort,
        options: const [
          AcpConfigOptionValue(value: 'low', name: 'Low'),
          AcpConfigOptionValue(value: 'medium', name: 'Medium'),
          AcpConfigOptionValue(value: 'high', name: 'High'),
          AcpConfigOptionValue(value: 'xhigh', name: 'Extra High'),
          AcpConfigOptionValue(value: 'max', name: 'Max'),
        ],
      ),
    ],
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Prism mode default OFF & thinking effort gating', () {
    test('enablePrismMode defaults to false even under high/max thinking', () {
      final container = ProviderContainer(
        overrides: [
          chatProvider.overrideWith(
            () => _SeededChatController(_chatWithEffort('max')),
          ),
          petSettingsProvider.overrideWith(
            () => _SeededPetController(const PetSettingsState()),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(petSettingsProvider).enablePrismMode, isFalse);
      expect(container.read(petPrismModeProvider), isFalse);
    });

    test('enabling enablePrismMode toggles Prism only for high/xhigh/max efforts', () async {
      final chatCtrl = _SeededChatController(_chatWithEffort('medium'));
      final petCtrl = _SeededPetController(const PetSettingsState());
      final container = ProviderContainer(
        overrides: [
          chatProvider.overrideWith(() => chatCtrl),
          petSettingsProvider.overrideWith(() => petCtrl),
        ],
      );
      addTearDown(container.dispose);

      // Initialize providers before mutating seeded notifier state.
      expect(container.read(petPrismModeProvider), isFalse);
      container.read(chatProvider);

      // Still OFF by default even when switching effort to high.
      chatCtrl.setStateForTest(_chatWithEffort('high'));
      expect(container.read(petPrismModeProvider), isFalse);

      // Explicitly turn Prism toggle ON -> high/xhigh/max activate Prism, medium/low stay Normal.
      await container.read(petSettingsProvider.notifier).setEnablePrismMode(true);
      expect(container.read(petPrismModeProvider), isTrue);

      chatCtrl.setStateForTest(_chatWithEffort('xhigh'));
      expect(container.read(petPrismModeProvider), isTrue);

      chatCtrl.setStateForTest(_chatWithEffort('max'));
      expect(container.read(petPrismModeProvider), isTrue);

      chatCtrl.setStateForTest(_chatWithEffort('medium'));
      expect(container.read(petPrismModeProvider), isFalse);

      chatCtrl.setStateForTest(_chatWithEffort('low'));
      expect(container.read(petPrismModeProvider), isFalse);
    });

    test('isHighThinkingEffort recognizes all high/max ACP variants', () {
      for (final high in ['high', 'HIGH', 'xhigh', 'extra_high', 'extra-high', 'extra', 'max', 'maximum']) {
        expect(isHighThinkingEffort(high), isTrue, reason: 'Expected $high -> true');
      }
      for (final normal in [null, '', 'off', 'none', 'minimal', 'low', 'medium', 'balanced']) {
        expect(isHighThinkingEffort(normal), isFalse, reason: 'Expected $normal -> false');
      }
    });
  });

  group('resolveBasePetMood priority hierarchy', () {
    const emptyPhone = PhoneControlState();

    test('waitingApproval overrides busy/compacting/conducting/error', () {
      const phoneWithApproval = PhoneControlState(
        pendingApprovals: [
          PhoneApprovalPrompt(
            id: 'p1',
            tool: 'phone_tap',
            summary: '点击支付按钮',
            riskLevel: 'high',
            reason: '高风险支付操作需要人工确认',
          ),
        ],
      );
      const busyChat = ChatState(
        isSending: true,
        livePhase: TurnLivePhase.working,
        liveStatusLabel: '压缩上下文中…',
      );
      expect(
        resolveBasePetMood(
          chat: busyChat,
          phone: phoneWithApproval,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.waitingApproval,
      );
    });

    test('compacting > conducting > retrying error > working > thinking', () {
      // Compacting via liveStatusLabel
      expect(
        resolveBasePetMood(
          chat: const ChatState(
            isSending: true,
            livePhase: TurnLivePhase.working,
            liveStatusLabel: '正在压缩上下文…',
          ),
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.compacting,
      );

      // Conducting via invoke_subagent active tool
      final conductingChat = ChatState(
        isSending: true,
        livePhase: TurnLivePhase.working,
        transcript: ChatTranscript(
          items: [
            AssistantTranscriptItem(
              id: 'a1',
              timestamp: DateTime(2026, 12, 3, 10, 0, 0),
              isStreaming: true,
              toolCalls: const [
                AcpToolCall(
                  toolCallId: 'tc1',
                  title: 'invoke_subagent',
                  name: 'invoke_subagent',
                  status: AcpToolStatus.inProgress,
                ),
              ],
            ),
          ],
        ),
      );
      expect(
        resolveBasePetMood(
          chat: conductingChat,
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.conducting,
      );

      // Retrying error during busy turn
      expect(
        resolveBasePetMood(
          chat: const ChatState(
            isSending: true,
            livePhase: TurnLivePhase.retrying,
          ),
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.error,
      );

      // Active coding / responding -> working
      expect(
        resolveBasePetMood(
          chat: const ChatState(
            isSending: true,
            livePhase: TurnLivePhase.responding,
          ),
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.working,
      );

      // Busy waiting / thinking -> thinking
      expect(
        resolveBasePetMood(
          chat: const ChatState(
            isSending: true,
            livePhase: TurnLivePhase.thinking,
          ),
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.thinking,
      );
    });

    test('settled error -> error, disconnected empty -> sleeping, settled ready -> idle', () {
      expect(
        resolveBasePetMood(
          chat: const ChatState(error: 'Connection refused'),
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.error,
      );
      expect(
        resolveBasePetMood(
          chat: const ChatState(),
          phone: emptyPhone,
          runtimeRunning: false,
          connected: false,
        ),
        PetMood.sleeping,
      );
      expect(
        resolveBasePetMood(
          chat: const ChatState(),
          phone: emptyPhone,
          runtimeRunning: true,
          connected: true,
        ),
        PetMood.idle,
      );
    });
  });

  group('PetActionMachine interruption & recovery guarantees', () {
    test('dragging during working resumes working after slow landing', () {
      var now = DateTime(2026, 12, 3, 10, 0, 0);
      final machine = PetActionMachine(
        clock: () => now,
        initialBaseMood: PetMood.working,
      );

      expect(machine.state.effectiveMood, PetMood.working);

      expect(machine.beginDrag().effectiveMood, PetMood.drag);
      expect(machine.endDrag(startSlowFall: true).effectiveMood, PetMood.drag);
      expect(machine.state.isFalling, isTrue);

      now = now.add(const Duration(seconds: 1));
      final landed = machine.finishLanding();
      expect(landed.isDragging, isFalse);
      expect(landed.isFalling, isFalse);
      expect(landed.effectiveMood, PetMood.working);
    });

    test('mid-drag agent mood change is NEVER overwritten by stale pre-drag mood on landing', () {
      var now = DateTime(2026, 12, 3, 10, 0, 0);
      final machine = PetActionMachine(
        clock: () => now,
        initialBaseMood: PetMood.working,
      );

      // User grabs pet while working.
      expect(machine.beginDrag().effectiveMood, PetMood.drag);

      // While dragged, agent hits permission prompt -> waitingApproval!
      now = now.add(const Duration(milliseconds: 400));
      final midDrag = machine.syncBaseMood(PetMood.waitingApproval);
      // Physical drag still holds visual drag, while overlayBaseMood stays live!
      expect(midDrag.effectiveMood, PetMood.drag);
      expect(midDrag.overlayBaseMood, PetMood.waitingApproval);

      // User releases into slow fall, then lands -> MUST show waitingApproval!
      machine.endDrag(startSlowFall: true);
      now = now.add(const Duration(milliseconds: 900));
      final landed = machine.finishLanding();
      expect(landed.effectiveMood, PetMood.waitingApproval);
    });

    test('mid-drag clean turn completion celebrates happy on landing, then settles to idle', () {
      var now = DateTime(2026, 12, 3, 10, 0, 0);
      final machine = PetActionMachine(
        clock: () => now,
        initialBaseMood: PetMood.working,
      );

      machine.beginDrag();
      now = now.add(const Duration(milliseconds: 500));
      machine.syncBaseMood(PetMood.idle, turnCompletedCleanly: true);
      machine.endDrag(startSlowFall: true);

      // Land 1s later -> still inside 4.2s celebration window -> happy!
      now = now.add(const Duration(seconds: 1));
      expect(machine.finishLanding().effectiveMood, PetMood.happy);

      // After celebration window expires -> settles cleanly to idle!
      now = now.add(const Duration(seconds: 4));
      expect(machine.tick().effectiveMood, PetMood.idle);
    });

    test('cancelled turn does NOT celebrate happy and settles straight to idle', () {
      var now = DateTime(2026, 12, 3, 10, 0, 0);
      final machine = PetActionMachine(
        clock: () => now,
        initialBaseMood: PetMood.working,
      );

      final stopped = machine.syncBaseMood(
        PetMood.idle,
        turnCompletedCleanly: false,
        wasCancelled: true,
      );
      expect(stopped.effectiveMood, PetMood.idle);
      expect(stopped.isCelebrating, isFalse);
    });

    test('5 rapid taps trigger pout, expires cleanly to idle, and yields immediately to urgent agent mood', () {
      var now = DateTime(2026, 12, 3, 10, 0, 0);
      final machine = PetActionMachine(
        clock: () => now,
        initialBaseMood: PetMood.idle,
      );

      for (var i = 0; i < 4; i++) {
        now = now.add(const Duration(milliseconds: 200));
        expect(machine.recordTap().effectiveMood, PetMood.idle);
      }
      now = now.add(const Duration(milliseconds: 200));
      expect(machine.recordTap().effectiveMood, PetMood.pout);

      // Urgent agent mood immediately preempts pout!
      now = now.add(const Duration(milliseconds: 500));
      expect(machine.syncBaseMood(PetMood.compacting).effectiveMood, PetMood.compacting);
      expect(machine.state.isPouting, isFalse);

      // Return to idle, re-trigger pout, let it expire naturally.
      machine.syncBaseMood(PetMood.idle);
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(milliseconds: 150));
        machine.recordTap();
      }
      expect(machine.state.effectiveMood, PetMood.pout);
      now = now.add(const Duration(seconds: 4));
      expect(machine.tick().effectiveMood, PetMood.idle);
    });

    test('autonomous idle walk alternates with rest, naps at 90s, and wakes immediately on tap or agent work', () {
      var now = DateTime(2026, 12, 3, 10, 0, 0);
      final machine = PetActionMachine(
        clock: () => now,
        initialBaseMood: PetMood.idle,
      );

      // 12s -> starts walking
      now = now.add(const Duration(seconds: 12));
      expect(machine.tick().effectiveMood, PetMood.walk);

      // +6s (18s total) -> finishes stroll and rests in idle (does NOT immediately re-walk!)
      now = now.add(const Duration(seconds: 6));
      expect(machine.tick().effectiveMood, PetMood.idle);

      // +14s cooldown (32s total) -> strolls again
      now = now.add(const Duration(seconds: 14));
      expect(machine.tick().effectiveMood, PetMood.walk);

      // 90s total inactivity -> curls up on pillow to sleep
      now = DateTime(2026, 12, 3, 10, 1, 30);
      expect(machine.tick().effectiveMood, PetMood.sleeping);

      // User tap wakes her cleanly to idle!
      now = now.add(const Duration(seconds: 1));
      expect(machine.recordTap().effectiveMood, PetMood.idle);
    });
  });

  group('Gemini-chan Pixel Sprite & UI widgets', () {
    testWidgets('StarlingAvatar renders all 12 moods in both Normal and Prism forms', (tester) async {
      for (final isPrism in [false, true]) {
        for (final mood in PetMood.values) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: StarlingAvatar(
                    mood: mood,
                    size: 68,
                    isPrism: isPrism,
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 40));
          expect(find.byType(StarlingAvatar), findsOneWidget);
        }
      }
    });

    testWidgets('PetSettingsPage renders Prism switch defaulting OFF and size presets', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            petSettingsProvider.overrideWith(
              () => _SeededPetController(const PetSettingsState()),
            ),
          ],
          child: const AgyGoApp(home: PetSettingsPage()),
        ),
      );
      await tester.pump();

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('高思考自动切换炫彩形态'),
        200,
        scrollable: scrollable,
      );
      expect(find.text('高思考自动切换炫彩形态'), findsOneWidget);
      expect(find.text('桌宠显示大小'), findsOneWidget);

      // Tap Prism switch -> turns ON cleanly.
      await tester.tap(find.text('高思考自动切换炫彩形态'));
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(PetSettingsPage)),
      );
      expect(container.read(petSettingsProvider).enablePrismMode, isTrue);
    });

    testWidgets('StarlingPetOverlay drag-lift, mid-drag mood change, and slow-fall landing resume live state cleanly', (tester) async {
      final chatCtrl = _SeededChatController(
        const ChatState(isSending: true, livePhase: TurnLivePhase.working),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatProvider.overrideWith(() => chatCtrl),
            petSettingsProvider.overrideWith(
              () => _SeededPetController(const PetSettingsState(showInApp: true)),
            ),
          ],
          child: const AgyGoApp(
            home: Scaffold(
              body: Stack(
                children: [
                  SizedBox.expand(),
                  StarlingPetOverlay(),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(StarlingPetOverlay)),
      );
      expect(container.read(petActionProvider).effectiveMood, PetMood.working);

      // Start dragging the pet upward (>28dp lift triggers slow fall on release).
      final petCenter = tester.getCenter(find.byType(StarlingAvatar));
      final gesture = await tester.startGesture(petCenter);
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await gesture.moveBy(const Offset(-20, -110));
      await tester.pump();
      expect(container.read(petActionProvider).effectiveMood, PetMood.drag);

      // While user holds the pet mid-air, agent switches to compacting!
      chatCtrl.setStateForTest(
        const ChatState(
          isSending: true,
          livePhase: TurnLivePhase.working,
          liveStatusLabel: '压缩上下文中…',
        ),
      );
      await tester.pump();
      // Still visually dangling while held, while overlayBaseMood already reflects compacting!
      expect(container.read(petActionProvider).effectiveMood, PetMood.drag);
      expect(container.read(petActionProvider).overlayBaseMood, PetMood.compacting);

      // Release -> enters slow fall (still drag), then lands cleanly into compacting!
      await gesture.up();
      await tester.pump();
      expect(container.read(petActionProvider).isFalling, isTrue);
      expect(container.read(petActionProvider).effectiveMood, PetMood.drag);

      // Pump physics frames (~1.8s total) until soft bounce & landing finish.
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(container.read(petActionProvider).isFalling, isFalse);
      expect(container.read(petActionProvider).effectiveMood, PetMood.compacting);
    });
  });
}
