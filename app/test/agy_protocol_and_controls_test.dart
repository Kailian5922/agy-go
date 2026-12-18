import 'package:acp_client/acp_client.dart';
import 'package:agy_go/state/run_activity.dart';
import 'package:agy_go/state/session_controls.dart';
import 'package:agy_go/state/settings_state.dart';
import 'package:agy_go/state/turn_telemetry.dart';
import 'package:agy_go/ui/chat/chat_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Item 1: SessionConfigMemory LRU & ordered restore', () {
    test('enforces LRU eviction and round-trips JSON cleanly', () {
      final mem = SessionConfigMemory(maxEntries: 3);
      mem.remember('s1', modeId: 'plan', modelId: 'gemini-2.5-pro', nowMs: 1);
      mem.remember('s2', modelId: 'claude-sonnet', nowMs: 2);
      mem.remember('s3', thoughtLevel: 'high', nowMs: 3);

      // Touch s1 so s2 becomes the oldest.
      expect(mem.get('s1')?.modelId, 'gemini-2.5-pro');

      // Adding s4 evicts s2.
      mem.remember('s4', modeId: 'auto', nowMs: 4);
      expect(mem.length, 3);
      expect(mem.get('s2'), isNull);
      expect(mem.get('s1')?.modeId, 'plan');
      expect(mem.get('s3')?.thoughtLevel, 'high');
      expect(mem.get('s4')?.modeId, 'auto');

      // JSON round-trip restores all records.
      final jsonStr = mem.serialize();
      final restored = SessionConfigMemory(maxEntries: 3);
      restored.restoreFromJson(jsonStr);
      expect(restored.length, 3);
      expect(restored.get('s1')?.modelId, 'gemini-2.5-pro');
      expect(restored.get('s3')?.thoughtLevel, 'high');
      expect(restored.get('s4')?.modeId, 'auto');
    });

    test('planOrderedRestore emits strictly mode -> model -> thoughtLevel', () {
      const modes = AcpSessionModeState(
        currentModeId: 'standard',
        availableModes: [
          AcpSessionMode(id: 'standard', name: 'Standard'),
          AcpSessionMode(id: 'plan', name: 'Plan'),
        ],
      );
      const configs = [
        AcpConfigOption(
          id: 'model',
          name: 'Model',
          type: 'select',
          category: 'model',
          currentValue: 'gemini-flash',
          options: [
            AcpConfigOptionValue(value: 'gemini-flash', name: 'Flash'),
            AcpConfigOptionValue(value: 'gemini-pro', name: 'Pro'),
          ],
        ),
        AcpConfigOption(
          id: 'thought_level',
          name: 'Thought Level',
          type: 'select',
          category: 'thought_level',
          currentValue: 'medium',
          options: [
            AcpConfigOptionValue(value: 'low', name: 'Low'),
            AcpConfigOptionValue(value: 'medium', name: 'Medium'),
            AcpConfigOptionValue(value: 'high', name: 'High'),
          ],
        ),
      ];

      final steps = SessionConfigMemory.planOrderedRestore(
        saved: const SessionConfigRecord(
          modeId: 'plan',
          modelId: 'gemini-pro',
          thoughtLevel: 'high',
        ),
        modes: modes,
        configOptions: configs,
      );

      expect(steps.map((s) => s.kind).toList(), [
        SessionRestoreKind.mode,
        SessionRestoreKind.model,
        SessionRestoreKind.thoughtLevel,
      ]);
      expect(steps[0].value, 'plan');
      expect(steps[1].value, 'gemini-pro');
      expect(steps[2].value, 'high');
    });

    test('planOrderedRestore skips unsupported or already-active values', () {
      const modes = AcpSessionModeState(
        currentModeId: 'plan',
        availableModes: [AcpSessionMode(id: 'plan', name: 'Plan')],
      );
      const configs = [
        AcpConfigOption(
          id: 'model',
          name: 'Model',
          type: 'select',
          category: 'model',
          currentValue: 'gemini-pro',
          options: [AcpConfigOptionValue(value: 'gemini-pro', name: 'Pro')],
        ),
      ];

      final steps = SessionConfigMemory.planOrderedRestore(
        saved: const SessionConfigRecord(
          modeId: 'plan',
          modelId: 'removed-model',
          thoughtLevel: 'ultra',
        ),
        modes: modes,
        configOptions: configs,
      );
      expect(steps, isEmpty);
    });
  });

  group('Item 2: Sticky model on partial ConfigOptionUpdate', () {
    test('preserves previous model option when incoming update omits it', () {
      const modelOpt = AcpConfigOption(
        id: 'model',
        name: 'Model',
        type: 'select',
        category: 'model',
        currentValue: 'gemini-pro',
        options: [AcpConfigOptionValue(value: 'gemini-pro', name: 'Pro')],
      );
      const thoughtLow = AcpConfigOption(
        id: 'thought_level',
        name: 'Thought',
        type: 'select',
        category: 'thought_level',
        currentValue: 'low',
        options: [
          AcpConfigOptionValue(value: 'low', name: 'Low'),
          AcpConfigOptionValue(value: 'high', name: 'High'),
        ],
      );
      const thoughtHigh = AcpConfigOption(
        id: 'thought_level',
        name: 'Thought',
        type: 'select',
        category: 'thought_level',
        currentValue: 'high',
        options: [
          AcpConfigOptionValue(value: 'low', name: 'Low'),
          AcpConfigOptionValue(value: 'high', name: 'High'),
        ],
      );

      final merged = mergeStickyConfigOptions(
        const [modelOpt, thoughtLow],
        const [thoughtHigh],
      );
      expect(merged.length, 2);
      expect(merged.first.isModelOption, isTrue);
      expect(merged.first.currentValue, 'gemini-pro');
      expect(merged.last.currentValue, 'high');

      // Also verify ChatTranscript.applyUpdate preserves sticky model.
      const transcript = ChatTranscript(configOptions: [modelOpt, thoughtLow]);
      final updated = transcript.applyUpdate(
        const ConfigOptionUpdate([thoughtHigh]),
      );
      expect(updated.configOptions.any((o) => o.isModelOption), isTrue);
      expect(
        updated.configOptions.firstWhere((o) => o.isThoughtLevelOption).currentValue,
        'high',
      );
    });
  });

  group('Item 3: 3-state ChatControlsSnapshot projection', () {
    test('asleep saved session never borrows global defaults', () {
      final snap = resolveChatControlsSnapshot(
        sessionId: 'saved-123',
        draftSessionId: null,
        isLoadingSession: true,
        modes: null,
        configOptions: const [],
        sessionAgentMode: null,
        defaultAgentMode: AgyAgentMode.auto,
        preferredModelId: 'global-default-model',
        preferredThoughtLevel: 'high',
        savedSessionConfig: const SessionConfigRecord(modeId: 'plan'),
      );

      expect(snap.stage, ChatControlsStage.asleep);
      expect(snap.pendingModeId, 'plan');
      expect(snap.effectiveModelId, isNull);
      expect(snap.effectiveThoughtLevel, isNull);
    });

    test('fresh new chat uses learned catalog and global defaults', () {
      const learnedCatalog = [
        AcpConfigOption(
          id: 'model',
          name: 'Model',
          type: 'select',
          category: 'model',
          currentValue: 'gemini-pro',
        ),
      ];
      final snap = resolveChatControlsSnapshot(
        sessionId: null,
        draftSessionId: null,
        isLoadingSession: false,
        modes: null,
        configOptions: learnedCatalog,
        sessionAgentMode: null,
        defaultAgentMode: AgyAgentMode.acceptEdits,
        preferredModelId: 'gemini-pro',
        preferredThoughtLevel: 'medium',
      );

      expect(snap.stage, ChatControlsStage.fresh);
      expect(snap.learned, isTrue);
      expect(snap.effectiveModeId, 'acceptEdits');
      expect(snap.effectiveModelId, 'gemini-pro');
      expect(snap.effectiveThoughtLevel, 'medium');
    });
  });

  group('Item 4: settledTools anti-resurrection', () {
    test('late pending/in_progress patch never reopens a completed tool', () {
      const doneTool = AcpToolCall(
        toolCallId: 'tc_1',
        title: 'flutter test',
        kind: AcpToolKind.execute,
        status: AcpToolStatus.completed,
      );

      final patched = doneTool.mergePatch(const {
        'status': 'in_progress',
        'rawOutput': 'All tests passed!',
      });
      expect(patched.status, AcpToolStatus.completed);
      expect(patched.rawOutput, 'All tests passed!');

      final merged = doneTool.mergeWith(
        const AcpToolCall(
          toolCallId: 'tc_1',
          title: 'flutter test',
          kind: AcpToolKind.execute,
          status: AcpToolStatus.pending,
        ),
      );
      expect(merged.status, AcpToolStatus.completed);
    });

    test('failed tool stays failed even if late frame says running', () {
      const failedTool = AcpToolCall(
        toolCallId: 'tc_2',
        title: 'npm run build',
        kind: AcpToolKind.execute,
        status: AcpToolStatus.failed,
      );

      final patched = failedTool.mergePatch(const {'status': 'running'});
      expect(patched.status, AcpToolStatus.failed);
    });
  });

  group('Item 5: Bypass safety boundary & stderr secret redaction', () {
    test('interactive question and plan-exit tools are never auto-approvable', () {
      expect(
        isAutoApprovableToolCall(
          const AcpToolCall(
            toolCallId: 'q1',
            title: 'Ask user',
            name: 'AskUserQuestion',
            kind: AcpToolKind.other,
          ),
        ),
        isFalse,
      );
      expect(
        isAutoApprovableToolCall(
          const AcpToolCall(
            toolCallId: 'p1',
            title: 'Exit plan mode',
            name: 'ExitPlanMode',
            kind: AcpToolKind.other,
          ),
        ),
        isFalse,
      );
      expect(
        isAutoApprovableToolCall(
          const AcpToolCall(
            toolCallId: 'm1',
            title: 'Switch mode',
            kind: AcpToolKind.switchMode,
          ),
        ),
        isFalse,
      );
      expect(
        isAutoApprovableToolCall(
          const AcpToolCall(
            toolCallId: 'r1',
            title: 'Read lib/main.dart',
            name: 'view_file',
            kind: AcpToolKind.read,
          ),
        ),
        isTrue,
      );
    });

    test('redactSensitiveStderrLine scrubs explicit API keys and tokens', () {
      const fakeKey = 'MY_CUSTOM_GEMINI_SECRET_987654321';
      final cleaned = redactSensitiveStderrLine(
        'auth failed with GEMINI_API_KEY=$fakeKey and AIzaSyDummyKeyValue123456789012345',
        extraSecrets: const [fakeKey],
      );
      expect(cleaned, isNot(contains(fakeKey)));
      expect(cleaned, isNot(contains('AIzaSyDummyKeyValue')));
      expect(cleaned, contains('[REDACTED'));
    });
  });

  group('Item 6: ThinkingTicker text sanitization', () {
    test('strips bold markers, collapses blank lines, and caps tail length', () {
      final raw = '**Step 1**\n\n\n\n**Step 2**\n${'x' * 2500}';
      final cleaned = sanitizeThinkingTickerText(raw, maxChars: 100);
      expect(cleaned.length, lessThanOrEqualTo(100));
      expect(cleaned, isNot(contains('**')));
      expect(cleaned, isNot(contains('\n\n\n')));
    });
  });

  group('Item 7: Post-tool gap contextual hints', () {
    test('derives contextual hints for test pass/fail, git commit, and edits', () {
      expect(
        derivePostToolGapHint(
          const AcpToolCall(
            toolCallId: 't1',
            title: 'Running flutter test',
            kind: AcpToolKind.execute,
            status: AcpToolStatus.completed,
            rawInput: {'command': 'flutter test'},
          ),
        ),
        '测试已跑完，整理结果',
      );
      expect(
        derivePostToolGapHint(
          const AcpToolCall(
            toolCallId: 't2',
            title: 'Running pytest',
            kind: AcpToolKind.execute,
            status: AcpToolStatus.failed,
            rawInput: {'command': 'pytest -q'},
          ),
        ),
        '测试失败，正在排查',
      );
      expect(
        derivePostToolGapHint(
          const AcpToolCall(
            toolCallId: 't3',
            title: 'git commit -m "feat"',
            kind: AcpToolKind.execute,
            status: AcpToolStatus.completed,
          ),
        ),
        '已提交更改，继续处理',
      );
      expect(
        derivePostToolGapHint(
          const AcpToolCall(
            toolCallId: 't4',
            title: 'Edit main.dart',
            kind: AcpToolKind.edit,
            status: AcpToolStatus.completed,
          ),
        ),
        '文件改动完成，整理下一步',
      );
    });

    test('resolveRunActivity surfaces post-tool gap hint while waiting', () {
      final t0 = DateTime(2026, 12, 17, 22, 0, 0);
      final assistant = AssistantTranscriptItem(
        id: 'a_gap',
        timestamp: t0,
        toolCalls: const [
          AcpToolCall(
            toolCallId: 't_done',
            title: 'flutter test',
            kind: AcpToolKind.execute,
            status: AcpToolStatus.completed,
          ),
        ],
        isStreaming: true,
      );

      final activity = resolveRunActivity(
        isBusy: true,
        isStopping: false,
        pendingPermissions: const [],
        phoneApprovals: const [],
        startedAt: t0,
        livePhase: TurnLivePhase.waiting,
        liveStatusLabel: null,
        activeRetry: null,
        sessionCwd: '/workspace',
        plan: const [],
        lastItem: assistant,
      );

      expect(activity, isNotNull);
      expect(activity!.kind, RunActivityKind.waiting);
      expect(activity.detail, '测试已跑完，整理结果');
      expect(activity.pillText, contains('测试已跑完'));
    });
  });
}
