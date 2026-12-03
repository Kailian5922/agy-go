import 'package:acp_client/acp_client.dart';
import 'package:agy_go/app.dart';
import 'package:agy_go/state/chat_state.dart';
import 'package:agy_go/state/pet_state.dart';
import 'package:agy_go/state/phone_state.dart';
import 'package:agy_go/ui/pet/pet_perch.dart';
import 'package:agy_go/ui/pet/pet_stage.dart';
import 'package:agy_go/ui/pet/starling_pet.dart';
import 'package:agy_go/ui/shell/home_shell.dart';
import 'package:agy_go/ui/shell/quick_panel.dart';
import 'package:agy_go/ui/shell/sessions_drawer.dart';
import 'package:agy_go/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeededPetActionController extends PetActionController {
  _SeededPetActionController(this._initial);
  final PetActionState _initial;

  @override
  PetActionState build() => _initial;
}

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

  @override
  Future<void> setPerchPosition(double fraction) async {
    state = state.copyWith(perchPosition: fraction.clamp(0.05, 0.95));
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

  group('极其喵 Pixel Sprite & UI widgets', () {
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

  group('Perch snapping (PetStage / PetPerch / PetAvoid / PetCover)', () {
    test('resolvePerchFootX defaults to 25% left-quarter, clamps to capsule ends, and steps out of PetAvoid', () {
      expect(PetSettingsState.defaultPerchPosition, 0.25);

      // Left-quarter on a 360dp composer capsule -> 90dp (inside [lo, hi]).
      final quarterX = resolvePerchFootX(
        desiredX: 360.0 * PetSettingsState.defaultPerchPosition,
        perchWidth: 360.0,
        perchLeftInStage: 12.0,
        perchTopInStage: 500.0,
        petSize: 68.0,
      );
      expect(quarterX, closeTo(90.0, 0.01));

      // Clamps cleanly inside rounded ends (endInset 14 + halfBody 23.12 = 37.12).
      final clampedLeft = resolvePerchFootX(
        desiredX: 0.0,
        perchWidth: 360.0,
        perchLeftInStage: 12.0,
        perchTopInStage: 500.0,
        petSize: 68.0,
      );
      expect(clampedLeft, greaterThan(35.0));

      // Steps aside when a jump-to-bottom pill overlaps desired X on the right.
      final avoided = resolvePerchFootX(
        desiredX: 300.0,
        perchWidth: 360.0,
        perchLeftInStage: 12.0,
        perchTopInStage: 500.0,
        petSize: 68.0,
        avoidRectsInStage: const [Rect.fromLTWH(290.0, 452.0, 44.0, 44.0)],
      );
      expect(avoided, lessThan(260.0));
    });

    testWidgets('PetStage snaps to topmost perch (composer -> strip -> composer), fades on PetCover, and snaps back on drag release', (tester) async {
      final showStrip = ValueNotifier<bool>(false);
      final showCover = ValueNotifier<bool>(false);
      final chatCtrl = _SeededChatController(
        const ChatState(isSending: true, livePhase: TurnLivePhase.working),
      );
      addTearDown(showStrip.dispose);
      addTearDown(showCover.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            chatProvider.overrideWith(() => chatCtrl),
            petSettingsProvider.overrideWith(
              () => _SeededPetController(const PetSettingsState(showInApp: true)),
            ),
          ],
          child: AgyGoApp(
            home: Scaffold(
              body: PetStage(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ValueListenableBuilder<bool>(
                          valueListenable: showCover,
                          builder: (_, covered, _) => covered
                              ? const PetCover(
                                  child: SizedBox(height: 80),
                                )
                              : const SizedBox.shrink(),
                        ),
                        ValueListenableBuilder<bool>(
                          valueListenable: showStrip,
                          builder: (_, stripOn, _) => stripOn
                              ? const Padding(
                                  padding: EdgeInsets.only(bottom: 6),
                                  child: PetPerch(
                                    kind: PerchKind.strip,
                                    child: SizedBox(height: 36),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        const PetPerch(
                          kind: PerchKind.composer,
                          child: SizedBox(height: 56),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final layerState = tester.state<PetPerchLayerState>(
        find.byType(PetPerchLayer),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PetPerchLayer)),
      );

      // Starts perched on the main composer capsule at left-quarter (~25%) & reserves headroom.
      expect(layerState.activePerchKind, PerchKind.composer);
      expect(container.read(petHeadroomProvider), greaterThan(40.0));

      // Activity strip appears above composer -> hops smoothly to PerchKind.strip!
      showStrip.value = true;
      await tester.pump();
      await tester.pump();
      expect(layerState.activePerchKind, PerchKind.strip);

      // Opening `/` or `@` popover (PetCover) hides pet & zeroes headroom.
      showCover.value = true;
      await tester.pump();
      await tester.pump();
      expect(layerState.isCovered, isTrue);
      expect(container.read(petHeadroomProvider), 0.0);

      // Closing popover & collapsing strip hops back cleanly to PerchKind.composer!
      showCover.value = false;
      showStrip.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(layerState.isCovered, isFalse);
      expect(layerState.activePerchKind, PerchKind.composer);

      // Drag right + lift above perch, switch agent mood mid-drag -> lands on perch with updated position & live mood!
      final petCenter = tester.getCenter(find.byType(StarlingAvatar));
      final gesture = await tester.startGesture(petCenter);
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await gesture.moveBy(const Offset(180, -80));
      await tester.pump();
      expect(container.read(petActionProvider).effectiveMood, PetMood.drag);

      chatCtrl.setStateForTest(
        const ChatState(
          isSending: true,
          livePhase: TurnLivePhase.retrying,
        ),
      );
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(container.read(petActionProvider).isFalling, isTrue);

      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(container.read(petActionProvider).isFalling, isFalse);
      expect(container.read(petActionProvider).effectiveMood, PetMood.error);
      expect(container.read(petSettingsProvider).perchPosition, greaterThan(0.35));
    });

    test('perchHorizontalRange and resolveMaxLiftAbovePerch clamp strictly inside stage bounds', () {
      // Zero-inset perch with large 84dp pet on 390dp stage keeps full sprite inside [4, 386].
      final (lo, hi) = perchHorizontalRange(
        perchWidth: 390.0,
        petSize: 84.0,
        perchLeftInStage: 0.0,
        stageWidth: 390.0,
      );
      expect(lo - 42.0, greaterThanOrEqualTo(4.0));
      expect(hi + 42.0, lessThanOrEqualTo(386.0));

      // Stale wide landscape perch (776dp) on a narrow 360dp stage stays inside 360dp!
      final (narrowLo, narrowHi) = perchHorizontalRange(
        perchWidth: 776.0,
        petSize: 68.0,
        perchLeftInStage: 12.0,
        stageWidth: 360.0,
      );
      expect(12.0 + narrowLo - 34.0, greaterThanOrEqualTo(4.0));
      expect(12.0 + narrowHi + 34.0, lessThanOrEqualTo(356.0));

      // Perch high on screen (e.g. keyboard open) caps upward lift so head stays below top safe inset.
      final cappedLift = resolveMaxLiftAbovePerch(
        perchTopInStage: 160.0,
        petSize: 68.0,
        topSafeInset: 44.0,
      );
      // spriteTop = 160 + 68*0.075 - cappedLift - 68 >= 48
      expect(160.0 + 68.0 * PetPerchMetrics.baselineOffsetFraction - cappedLift - 68.0, closeTo(48.0, 0.01));
      expect(cappedLift, lessThan(PetPerchMetrics.maxLift));

      // Extreme cramped perch returns 0 lift (never negative).
      expect(
        resolveMaxLiftAbovePerch(
          perchTopInStage: 80.0,
          petSize: 68.0,
          topSafeInset: 44.0,
        ),
        0.0,
      );
    });

    testWidgets(
      'Dragging pet horizontally right/left inside HomeShell (with Android 8dp touchSlop) wins over SessionsDrawer and QuickPanel while swiping elsewhere still opens them',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final chatCtrl = _SeededChatController(const ChatState());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatProvider.overrideWith(() => chatCtrl),
              petSettingsProvider.overrideWith(
                () => _SeededPetController(
                  const PetSettingsState(
                    showInApp: true,
                    perchPosition: 0.50,
                  ),
                ),
              ),
            ],
            child: AgyGoApp(
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(390, 844),
                  gestureSettings: DeviceGestureSettings(touchSlop: 8.0),
                ),
                child: HomeShell(
                  chatBuilder: (_) => const PetStage(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: PetPerch(
                          kind: PerchKind.composer,
                          child: SizedBox(width: double.infinity, height: 56),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(PetPerchLayer)),
        );

        bool isDrawerVisible() =>
            find.byType(SessionsDrawer).evaluate().isNotEmpty;

        bool isQuickPanelVisible() =>
            find.byType(QuickPanel).evaluate().isNotEmpty;

        expect(isDrawerVisible(), isFalse);
        expect(isQuickPanelVisible(), isFalse);

        // 1. Drag pet RIGHT in realistic small 2dp steps -> pet drags, left SessionsDrawer stays closed!
        final startRight = tester.getCenter(find.byType(StarlingAvatar));
        final rightDrag = await tester.startGesture(startRight);
        for (var i = 0; i < 40; i++) {
          await rightDrag.moveBy(const Offset(2, 0));
          await tester.pump();
        }
        expect(container.read(petActionProvider).effectiveMood, PetMood.drag);
        expect(isDrawerVisible(), isFalse);
        expect(isQuickPanelVisible(), isFalse);
        final rectAfterRight = tester.getRect(find.byType(StarlingAvatar));
        expect(rectAfterRight.center.dx, greaterThan(startRight.dx + 40));
        expect(rectAfterRight.right, lessThanOrEqualTo(390.0));
        await rightDrag.up();
        await tester.pump();
        expect(isDrawerVisible(), isFalse);

        // 2. Drag pet LEFT in realistic small 2dp steps -> pet drags, right QuickPanel stays closed!
        final startLeft = tester.getCenter(find.byType(StarlingAvatar));
        final leftDrag = await tester.startGesture(startLeft);
        for (var i = 0; i < 60; i++) {
          await leftDrag.moveBy(const Offset(-2, 0));
          await tester.pump();
        }
        expect(container.read(petActionProvider).effectiveMood, PetMood.drag);
        expect(isDrawerVisible(), isFalse);
        expect(isQuickPanelVisible(), isFalse);
        final rectAfterLeft = tester.getRect(find.byType(StarlingAvatar));
        expect(rectAfterLeft.center.dx, lessThan(startLeft.dx - 60));
        expect(rectAfterLeft.left, greaterThanOrEqualTo(0.0));
        await leftDrag.up();
        await tester.pump();
        expect(isQuickPanelVisible(), isFalse);

        // 3. Touching slightly outside the sprite edge (within the 10dp hit halo) still drags the pet!
        final avatarRect = tester.getRect(find.byType(StarlingAvatar));
        final haloDrag = await tester.startGesture(
          Offset(avatarRect.right + 7.0, avatarRect.center.dy),
        );
        for (var i = 0; i < 20; i++) {
          await haloDrag.moveBy(const Offset(2, 0));
          await tester.pump();
        }
        expect(container.read(petActionProvider).effectiveMood, PetMood.drag);
        expect(isDrawerVisible(), isFalse);
        await haloDrag.up();
        await tester.pump();

        // 4. Tapping the pet inside HomeShell does NOT show redundant PetStatusPill and does not move StarlingAvatar.
        final rectBeforeTap = tester.getRect(find.byType(StarlingAvatar));
        await tester.tap(find.byType(StarlingAvatar));
        await tester.pump();
        expect(find.byType(PetStatusPill), findsNothing);
        final rectAfterTap = tester.getRect(find.byType(StarlingAvatar));
        expect(rectAfterTap.left, closeTo(rectBeforeTap.left, 0.01));
        expect(rectAfterTap.right, closeTo(rectBeforeTap.right, 0.01));
        expect(isDrawerVisible(), isFalse);
        expect(isQuickPanelVisible(), isFalse);

        // 5. Swiping RIGHT away from the pet still opens the left SessionsDrawer!
        final openDrawer = await tester.startGesture(const Offset(180, 300));
        for (var i = 0; i < 30; i++) {
          await openDrawer.moveBy(const Offset(4, 0));
          await tester.pump();
        }
        expect(isDrawerVisible(), isTrue);
        await openDrawer.up();
        await tester.pump(const Duration(milliseconds: 500));

        // Close drawer by tapping scrim on the far right, then verify swiping LEFT away from pet still opens QuickPanel.
        await tester.tapAt(const Offset(370, 300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(isDrawerVisible(), isFalse);

        final openQuick = await tester.startGesture(const Offset(240, 300));
        for (var i = 0; i < 30; i++) {
          await openQuick.moveBy(const Offset(-4, 0));
          await tester.pump();
        }
        expect(isQuickPanelVisible(), isTrue);
        await openQuick.up();
        await tester.pump(const Duration(milliseconds: 500));
      },
    );

    testWidgets(
      'Pet sprite and bubbles never jump or clip off-screen at left/right/top edges across sizes',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        expect(const PetSettingsState().petSizeDp, 54);

        for (final sizeDp in [54, 68, 84]) {
          for (final pos in [0.05, 0.25, 0.50, 0.95]) {
            await tester.pumpWidget(
              ProviderScope(
                key: ValueKey('pet-bounds-$sizeDp-$pos'),
                overrides: [
                  chatProvider.overrideWith(() => _SeededChatController(const ChatState())),
                  petSettingsProvider.overrideWith(
                    () => _SeededPetController(
                      PetSettingsState(
                        showInApp: true,
                        petSizeDp: sizeDp,
                        perchPosition: pos,
                      ),
                    ),
                  ),
                ],
                child: const AgyGoApp(
                  home: Scaffold(
                    body: PetStage(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: PetPerch(
                            kind: PerchKind.composer,
                            child: SizedBox(width: double.infinity, height: 56),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump();

            final before = tester.getRect(find.byType(StarlingAvatar));
            expect(before.left, greaterThanOrEqualTo(0.0), reason: 'size=$sizeDp pos=$pos');
            expect(before.right, lessThanOrEqualTo(390.0), reason: 'size=$sizeDp pos=$pos');

            // 3 rapid taps emit a PetMicroBubble (and never PetStatusPill) -> sprite MUST NOT shift and bubble stays on-screen with non-blurred GlassTier.pill!
            for (var t = 0; t < 3; t++) {
              await tester.tap(find.byType(StarlingAvatar));
              await tester.pump(const Duration(milliseconds: 40));
            }

            expect(find.byType(PetStatusPill), findsNothing);
            expect(find.byType(PetMicroBubble), findsOneWidget);

            final bubbleGlass = tester.widget<GlassSurface>(
              find.descendant(
                of: find.byType(PetMicroBubble),
                matching: find.byType(GlassSurface),
              ),
            );
            expect(bubbleGlass.tier, GlassTier.pill);
            expect(bubbleGlass.blur, isFalse);

            final after = tester.getRect(find.byType(StarlingAvatar));
            expect(after.left, closeTo(before.left, 0.01), reason: 'size=$sizeDp pos=$pos');
            expect(after.right, closeTo(before.right, 0.01), reason: 'size=$sizeDp pos=$pos');
            expect(after.left, greaterThanOrEqualTo(0.0));
            expect(after.right, lessThanOrEqualTo(390.0));

            final bubbleRect = tester.getRect(find.byType(PetMicroBubble));
            expect(bubbleRect.left, greaterThanOrEqualTo(0.0), reason: 'bubble left size=$sizeDp pos=$pos');
            expect(bubbleRect.right, lessThanOrEqualTo(390.0), reason: 'bubble right size=$sizeDp pos=$pos');
          }
        }

        // Drag aggressively past left, right, and top edges while PetMicroBubble is showing -> always stays on screen!
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              chatProvider.overrideWith(() => _SeededChatController(const ChatState())),
              petSettingsProvider.overrideWith(
                () => _SeededPetController(
                  const PetSettingsState(showInApp: true, petSizeDp: 68, perchPosition: 0.50),
                ),
              ),
            ],
            child: const AgyGoApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(390, 844),
                  padding: EdgeInsets.only(top: 44),
                ),
                child: Scaffold(
                  body: PetStage(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(12, 140, 12, 0),
                        child: PetPerch(
                          kind: PerchKind.composer,
                          child: SizedBox(width: double.infinity, height: 56),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        final drag = await tester.startGesture(tester.getCenter(find.byType(StarlingAvatar)));
        for (final delta in const [
          Offset(-300, 0),
          Offset(600, 0),
          Offset(-150, -300),
          Offset(-300, -150),
        ]) {
          await drag.moveBy(delta);
          await tester.pump();
          final rect = tester.getRect(find.byType(StarlingAvatar));
          expect(rect.left, greaterThanOrEqualTo(0.0));
          expect(rect.right, lessThanOrEqualTo(390.0));
          expect(rect.top, greaterThanOrEqualTo(44.0));
          expect(rect.bottom, lessThanOrEqualTo(844.0));
          if (find.byType(PetMicroBubble).evaluate().isNotEmpty) {
            final bubble = tester.getRect(find.byType(PetMicroBubble));
            expect(bubble.left, greaterThanOrEqualTo(0.0));
            expect(bubble.right, lessThanOrEqualTo(390.0));
            expect(bubble.top, greaterThanOrEqualTo(0.0));
          }
        }
        await drag.up();
        await tester.pump();
      },
    );

    test('stepPerchWalk bounces cleanly off right/left edges and PetAvoid at 120fps without walking in place', () {
      final (lo, hi) = perchHorizontalRange(
        perchWidth: 366.0,
        petSize: 54.0,
        perchLeftInStage: 12.0,
        stageWidth: 390.0,
      );

      // 1. Starting already flush at right edge facing right immediately turns left and moves left!
      final atRight = stepPerchWalk(
        curX: hi,
        facingRight: true,
        dt: 1 / 120,
        perchWidth: 366.0,
        perchLeftInStage: 12.0,
        perchTopInStage: 700.0,
        petSize: 54.0,
        stageWidth: 390.0,
      );
      expect(atRight.moved, isTrue);
      expect(atRight.facingRight, isFalse);
      expect(atRight.x, lessThan(hi));

      // 2. Walking right across 120fps steps hits right edge, reverses to left, and moves back left!
      var x = hi - 5.0;
      var facingRight = true;
      for (var i = 0; i < 60; i++) {
        final s = stepPerchWalk(
          curX: x,
          facingRight: facingRight,
          dt: 1 / 120,
          perchWidth: 366.0,
          perchLeftInStage: 12.0,
          perchTopInStage: 700.0,
          petSize: 54.0,
          stageWidth: 390.0,
        );
        expect(s.moved, isTrue);
        x = s.x;
        facingRight = s.facingRight;
        expect(x, inInclusiveRange(lo, hi));
      }
      expect(facingRight, isFalse);
      expect(x, lessThan(hi - 5.0));

      // 3. Walking right into a PetAvoid obstacle at 120fps (0.25dp/frame) bounces left immediately!
      const avoid = Rect.fromLTWH(175.0, 652.0, 40.0, 40.0);
      var ax = 120.0;
      var aRight = true;
      var bounced = false;
      for (var i = 0; i < 120; i++) {
        final s = stepPerchWalk(
          curX: ax,
          facingRight: aRight,
          dt: 1 / 120,
          perchWidth: 366.0,
          perchLeftInStage: 12.0,
          perchTopInStage: 700.0,
          petSize: 54.0,
          stageWidth: 390.0,
          avoidRectsInStage: const [avoid],
        );
        expect(s.moved, isTrue);
        if (!s.facingRight) bounced = true;
        ax = s.x;
        aRight = s.facingRight;
      }
      expect(bounced, isTrue);
      expect(aRight, isFalse);
      expect(ax, lessThan(135.0));
    });

    testWidgets('Reduced motion drag release settles immediately without freezing mid-air', (tester) async {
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
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(390, 844),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: PetStage(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: PetPerch(
                        kind: PerchKind.composer,
                        child: SizedBox(width: double.infinity, height: 56),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(PetPerchLayer)),
      );
      final drag = await tester.startGesture(tester.getCenter(find.byType(StarlingAvatar)));
      await drag.moveBy(const Offset(0, -100));
      await tester.pump();
      expect(container.read(petActionProvider).effectiveMood, PetMood.drag);

      await drag.up();
      await tester.pump();
      expect(container.read(petActionProvider).isFalling, isFalse);
      expect(container.read(petActionProvider).effectiveMood, PetMood.working);
    });

    testWidgets(
      'PetStage live walk bounces back from right edge and never animates walk in place while keyboard is open',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final keyboardInset = ValueNotifier<double>(0.0);
        final focusNode = FocusNode();
        addTearDown(keyboardInset.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              petSettingsProvider.overrideWith(
                () => _SeededPetController(
                  const PetSettingsState(
                    showInApp: true,
                    petSizeDp: 54,
                    perchPosition: 0.90,
                  ),
                ),
              ),
              petActionProvider.overrideWith(
                () => _SeededPetActionController(
                  const PetActionState(
                    baseMood: PetMood.idle,
                    effectiveMood: PetMood.walk,
                    overlayBaseMood: PetMood.idle,
                    idleAutoMood: PetMood.walk,
                  ),
                ),
              ),
            ],
            child: ValueListenableBuilder<double>(
              valueListenable: keyboardInset,
              builder: (_, kb, _) => AgyGoApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(390, 844),
                    viewInsets: EdgeInsets.only(bottom: kb),
                  ),
                  child: Scaffold(
                    resizeToAvoidBottomInset: false,
                    body: PetStage(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: PetPerch(
                            kind: PerchKind.composer,
                            child: SizedBox(
                              width: double.infinity,
                              height: 56,
                              child: TextField(focusNode: focusNode),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Give TextField focus while keyboard is closed -> must still walk and turn around at right edge!
        focusNode.requestFocus();
        await tester.pump();

        final layerState = tester.state<PetPerchLayerState>(
          find.byType(PetPerchLayer),
        );
        final initialX = tester.getCenter(find.byType(StarlingAvatar)).dx;

        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 30));
        }

        // Bounced off right edge -> now facing left and actually moved left!
        expect(layerState.isFacingRight, isFalse);
        expect(
          tester.getCenter(find.byType(StarlingAvatar)).dx,
          lessThan(initialX - 10.0),
        );
        expect(
          tester.widget<StarlingAvatar>(find.byType(StarlingAvatar)).mood,
          PetMood.walk,
        );

        // Open soft keyboard while TextField is focused -> switches visual mood to idle instead of walking in place!
        keyboardInset.value = 300.0;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<StarlingAvatar>(find.byType(StarlingAvatar)).mood,
          PetMood.idle,
        );
      },
    );
  });
}
