import 'package:acp_client/acp_client.dart';
import 'package:agy_go/state/phone_state.dart';
import 'package:agy_go/state/run_activity.dart';
import 'package:agy_go/state/run_pulse.dart';
import 'package:agy_go/state/turn_telemetry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SpeedGauge & RunPulse', () {
    test('SpeedGauge applies hysteresis and minDwell to prevent flicker', () {
      final gauge = SpeedGauge(minDwell: const Duration(milliseconds: 900));
      final t0 = DateTime(2026, 12, 17, 22, 0, 0);

      expect(gauge.level, 1);

      // Slow stream enters level 2.
      expect(gauge.update(12.0, t0), 2);

      // Before minDwell elapses, even fast burst stays at level 2.
      expect(gauge.update(85.0, t0.add(const Duration(milliseconds: 500))), 2);

      // After minDwell, jumps to level 4.
      final t1 = t0.add(const Duration(seconds: 1));
      expect(gauge.update(85.0, t1), 4);

      // Inside hysteresis band (60..75), stays at level 4.
      final t2 = t1.add(const Duration(seconds: 1));
      expect(gauge.update(65.0, t2), 4);

      // Dropping below exit threshold (60) steps down to level 3.
      final t3 = t2.add(const Duration(seconds: 1));
      expect(gauge.update(55.0, t3), 3);

      // Stopping drops to level 1 after minDwell.
      final t4 = t3.add(const Duration(seconds: 1));
      expect(gauge.update(0.0, t4), 1);
    });

    test('RunPulse notifies listeners only on gear change and calibrates usage', () {
      var now = DateTime(2026, 12, 17, 22, 0, 0);
      final pulse = RunPulse(
        clock: () => now,
        gauge: SpeedGauge(minDwell: const Duration(milliseconds: 500)),
      );
      addTearDown(pulse.dispose);

      var notifications = 0;
      pulse.addListener(() => notifications++);

      // First chunk moves 1 -> 2 (1 notification).
      pulse.recordChunk('hello world ', now);
      expect(pulse.level, 2);
      expect(notifications, 1);

      // Subsequent small chunks at same gear do NOT spam notifications.
      now = now.add(const Duration(milliseconds: 100));
      pulse.recordChunk('more text ', now);
      now = now.add(const Duration(milliseconds: 100));
      pulse.recordChunk('steady stream ', now);
      expect(notifications, 1);

      // Usage calibration updates scale once >= 40 estimated tokens arrived.
      pulse.recordChunk('这是一段用于测试校准系数的中文长文本内容' * 10, now);
      pulse.calibrateWithUsage(200);
      expect(pulse.calibrationScale, isNot(1.0));

      // Reset returns to level 1 and preserves learned calibration scale.
      final learnedScale = pulse.calibrationScale;
      pulse.reset();
      expect(pulse.level, 1);
      expect(pulse.calibrationScale, learnedScale);
    });
  });

  group('resolveRunActivity', () {
    test('value equality deduplicates steady streaming chunks in same phase', () {
      final t0 = DateTime(2026, 12, 17, 22, 0, 0);
      final item1 = AssistantTranscriptItem(
        id: 'a1',
        timestamp: t0,
        thought: '**Analyzing architecture**\nChecking files...',
        isStreaming: true,
      );
      final item2 = AssistantTranscriptItem(
        id: 'a1',
        timestamp: t0,
        thought: '**Analyzing architecture**\nChecking files and more details...',
        isStreaming: true,
      );

      final a1 = resolveRunActivity(
        isBusy: true,
        isStopping: false,
        pendingPermissions: const [],
        phoneApprovals: const [],
        startedAt: t0,
        livePhase: TurnLivePhase.thinking,
        liveStatusLabel: null,
        activeRetry: null,
        sessionCwd: '/workspace',
        plan: const [],
        lastItem: item1,
      );
      final a2 = resolveRunActivity(
        isBusy: true,
        isStopping: false,
        pendingPermissions: const [],
        phoneApprovals: const [],
        startedAt: t0,
        livePhase: TurnLivePhase.thinking,
        liveStatusLabel: null,
        activeRetry: null,
        sessionCwd: '/workspace',
        plan: const [],
        lastItem: item2,
      );

      expect(a1, isNotNull);
      expect(a1, equals(a2));
      expect(a1!.verb, '思考');
      expect(a1.detail, 'Analyzing architecture');
    });

    test('splits active execute tool into short verb + monospace detail', () {
      final t0 = DateTime(2026, 12, 17, 22, 0, 0);
      final tool = AcpToolCall(
        toolCallId: 't1',
        title: 'Run flutter test',
        kind: AcpToolKind.execute,
        status: AcpToolStatus.inProgress,
        rawInput: const {'command': 'flutter test'},
      );
      final item = AssistantTranscriptItem(
        id: 'a1',
        timestamp: t0,
        toolCalls: [tool],
        isStreaming: true,
      );

      final activity = resolveRunActivity(
        isBusy: true,
        isStopping: false,
        pendingPermissions: const [],
        phoneApprovals: const [],
        startedAt: t0,
        livePhase: TurnLivePhase.working,
        liveStatusLabel: null,
        activeRetry: null,
        sessionCwd: '/workspace',
        plan: const [],
        lastItem: item,
      );

      expect(activity, isNotNull);
      expect(activity!.kind, RunActivityKind.tool);
      expect(activity.verb, '跑');
      expect(activity.detail, contains('flutter test'));
      expect(activity.detailIsCode, isTrue);
    });

    test('honors strict precedence: stopping > approval > retrying', () {
      final t0 = DateTime(2026, 12, 17, 22, 0, 0);
      const phoneApproval = PhoneApprovalPrompt(
        id: 'p1',
        tool: 'tap',
        summary: '点击发送按钮',
        riskLevel: 'normal',
        reason: 'test approval',
      );
      final retry = TurnRetryInfo(
        summary: '429',
        rawMessage: '429',
        timestamp: t0,
        rateLimited: true,
        attempt: 1,
        maxAttempts: 3,
      );

      final stopping = resolveRunActivity(
        isBusy: true,
        isStopping: true,
        pendingPermissions: const [],
        phoneApprovals: [phoneApproval],
        startedAt: t0,
        livePhase: TurnLivePhase.retrying,
        liveStatusLabel: null,
        activeRetry: retry,
        sessionCwd: null,
        plan: const [],
        lastItem: null,
      );
      expect(stopping!.kind, RunActivityKind.stopping);
      expect(stopping.verb, '正在停止…');

      final approval = resolveRunActivity(
        isBusy: true,
        isStopping: false,
        pendingPermissions: const [],
        phoneApprovals: [phoneApproval],
        startedAt: t0,
        livePhase: TurnLivePhase.retrying,
        liveStatusLabel: null,
        activeRetry: retry,
        sessionCwd: null,
        plan: const [],
        lastItem: null,
      );
      expect(approval!.kind, RunActivityKind.approval);
      expect(approval.verb, '等你确认');
      expect(approval.detail, '点击发送按钮');
      expect(approval.tone, TurnHealthTone.waitingApproval);
    });
  });
}
