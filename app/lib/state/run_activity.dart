// Pure-function live activity projection for ActivityStrip and status surfaces.
//
// Inspired by DSH Go's RunActivity architecture: derives "what the model is
// doing right now" via strict precedence and value equality (`operator ==`),
// excluding volatile per-second clocks and per-chunk char/speed counters so
// steady streaming never triggers redundant UI rebuilds.

import 'package:acp_client/acp_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_strings.dart';
import '../ui/chat/tool_format.dart';
import 'chat_state.dart';
import 'phone_state.dart';

/// Semantic stage displayed in the live activity capsule.
enum RunActivityKind {
  stopping,
  approval,
  retrying,
  tool,
  status,
  thinking,
  responding,
  waiting,
  planDone,
  planProgress,
}

/// Value-comparable snapshot of what the foreground turn is doing right now.
///
/// Intentionally omits per-second elapsed time and per-chunk token counts so
/// Riverpod's equality check short-circuits rebuilds while the semantic phase
/// and headline stay unchanged.
@immutable
class RunActivity {
  const RunActivity({
    required this.kind,
    required this.verb,
    this.detail = '',
    this.detailIsCode = false,
    required this.pillText,
    required this.tone,
    required this.isBusy,
    required this.hasPendingApproval,
    this.startedAt,
    this.planDone = 0,
    this.planTotal = 0,
    this.concurrentToolCount = 0,
  });

  final RunActivityKind kind;

  /// Primary action label rendered in bold (e.g. `跑`, `读`, `思考`, `等你确认`).
  final String verb;

  /// Secondary target/headline (command, file path, thought heading, or plan).
  final String detail;

  /// Whether [detail] should render in monospace (commands & file paths).
  final bool detailIsCode;

  /// Full single-string fallback text preserving AGY Go's native status copy.
  final String pillText;

  final TurnHealthTone tone;
  final bool isBusy;
  final bool hasPendingApproval;
  final DateTime? startedAt;
  final int planDone;
  final int planTotal;
  final int concurrentToolCount;

  bool get isWarnTone =>
      tone == TurnHealthTone.waitingApproval ||
      tone == TurnHealthTone.retrying ||
      tone == TurnHealthTone.suspectedStall;

  bool get isWaitingOnUser =>
      kind == RunActivityKind.approval || kind == RunActivityKind.stopping;

  bool get allPlanDone => planTotal > 0 && planDone >= planTotal;

  double get planProgress =>
      planTotal > 0 ? (planDone / planTotal).clamp(0.0, 1.0) : 0.0;

  @override
  bool operator ==(Object other) =>
      other is RunActivity &&
      other.kind == kind &&
      other.verb == verb &&
      other.detail == detail &&
      other.detailIsCode == detailIsCode &&
      other.pillText == pillText &&
      other.tone == tone &&
      other.isBusy == isBusy &&
      other.hasPendingApproval == hasPendingApproval &&
      other.startedAt == startedAt &&
      other.planDone == planDone &&
      other.planTotal == planTotal &&
      other.concurrentToolCount == concurrentToolCount;

  @override
  int get hashCode => Object.hash(
    kind,
    verb,
    detail,
    detailIsCode,
    pillText,
    tone,
    isBusy,
    hasPendingApproval,
    startedAt,
    planDone,
    planTotal,
    concurrentToolCount,
  );
}

/// Splits an [AcpToolCall] into a short Chinese action verb plus a concise
/// target detail suitable for 3-tier visual hierarchy (`verb` + `detail` + clock).
({String verb, String detail, bool detailIsCode}) splitToolVerbAndDetail(
  AcpToolCall tc, {
  String? workspaceCwd,
  int activeToolCount = 0,
}) {
  final fullLabel = formatNativeToolLiveStatus(tc, workspaceCwd: workspaceCwd);
  final suffix = activeToolCount > 1 ? ' (+${activeToolCount - 1})' : '';
  final kind = tc.kind;

  String verb;
  var detailIsCode = false;
  switch (kind) {
    case AcpToolKind.execute:
      verb = tr('跑', 'Run');
      detailIsCode = true;
    case AcpToolKind.read:
      verb = tr('读', 'Read');
      detailIsCode = true;
    case AcpToolKind.edit:
      verb = tr('改', 'Edit');
      detailIsCode = true;
    case AcpToolKind.delete:
      verb = tr('删', 'Del');
      detailIsCode = true;
    case AcpToolKind.move:
      verb = tr('移', 'Move');
      detailIsCode = true;
    case AcpToolKind.search:
      verb = tr('搜', 'Search');
    case AcpToolKind.fetch:
      verb = tr('查', 'Fetch');
    case AcpToolKind.think:
      verb = tr('想', 'Think');
    case AcpToolKind.switchMode:
      verb = tr('切换', 'Switch');
    case AcpToolKind.other:
      verb = '';
  }

  // Strip redundant English/Chinese verb prefixes when we already show a short
  // Chinese verb badge so the capsule maximizes visible path/command space.
  var detail = fullLabel.trim();
  if (verb.isNotEmpty) {
    detail = detail.replaceFirst(
      RegExp(
        r'^(?:Running|Run|Executing|Execute|Reading|Read|Viewing|View|Editing|Edit|Writing|Write|Searching|Search|Fetching|Fetch|Deleting|Delete|Moving|Move|运行|执行|读取|查看|编辑|修改|写入|搜索|查询|删除|移动)\s*[:：]?\s*',
        caseSensitive: false,
      ),
      '',
    );
  }
  if (detail.isEmpty) {
    return (
      verb: fullLabel.isNotEmpty
          ? '$fullLabel$suffix'
          : '${tr('执行工具', 'Running tool')}$suffix',
      detail: '',
      detailIsCode: false,
    );
  }
  if (verb.isEmpty) {
    return (verb: '$detail$suffix', detail: '', detailIsCode: false);
  }
  return (
    verb: verb,
    detail: '$detail$suffix',
    detailIsCode: detailIsCode,
  );
}

/// Pure deterministic resolver mapping foreground [ChatState] +
/// [PhoneControlState] into a value-comparable [RunActivity].
///
/// Priority order:
/// 1. Stopping (`正在停止…`)
/// 2. Pending approval (`等你确认`)
/// 3. Active retry (`限流重试` / `网络重试`)
/// 4. Active tool call (unless model already moved on to streaming thoughts/text)
/// 5. Explicit native status label from `AgentStatusUpdate`
/// 6. Live thinking (with native thought heading)
/// 7. Live responding (`回复中`)
/// 8. Background active tool / active plan step / factual waiting (`等待响应`)
/// 9. Settled plan progress (`计划完成` / `计划进度`)
RunActivity? resolveRunActivity({
  required bool isBusy,
  required bool isStopping,
  required List<PendingPermission> pendingPermissions,
  required List<PhoneApprovalPrompt> phoneApprovals,
  required DateTime? startedAt,
  required TurnLivePhase livePhase,
  required String? liveStatusLabel,
  required TurnRetryInfo? activeRetry,
  required String? sessionCwd,
  required List<AcpPlanEntry> plan,
  required TranscriptItem? lastItem,
  bool inline = false,
}) {
  final hasPendingApproval =
      pendingPermissions.isNotEmpty || phoneApprovals.isNotEmpty;
  final totalPlan = plan.length;
  final donePlan = plan.where((p) => p.isCompleted).length;

  if (!isBusy && !hasPendingApproval) {
    if (totalPlan == 0) return null;
    final allDone = donePlan >= totalPlan;
    final label = allDone
        ? tr('计划完成', 'Plan done')
        : tr('计划进度', 'Plan progress');
    return RunActivity(
      kind: allDone ? RunActivityKind.planDone : RunActivityKind.planProgress,
      verb: label,
      pillText: label,
      tone: TurnHealthTone.active,
      isBusy: false,
      hasPendingApproval: false,
      planDone: donePlan,
      planTotal: totalPlan,
    );
  }

  final lastAssistant = lastItem is AssistantTranscriptItem ? lastItem : null;
  final activeTools = lastAssistant != null
      ? lastAssistant.toolCalls.where((t) => t.isRunning).toList()
      : const <AcpToolCall>[];
  final currentPlan = plan.where((p) => p.isInProgress).firstOrNull;

  RunActivity build({
    required RunActivityKind kind,
    required String verb,
    String detail = '',
    bool detailIsCode = false,
    String? pillText,
    required TurnHealthTone tone,
  }) => RunActivity(
    kind: kind,
    verb: verb,
    detail: detail,
    detailIsCode: detailIsCode,
    pillText: pillText ?? (detail.isEmpty ? verb : '$verb · $detail'),
    tone: tone,
    isBusy: isBusy,
    hasPendingApproval: hasPendingApproval,
    startedAt: startedAt,
    planDone: donePlan,
    planTotal: totalPlan,
    concurrentToolCount: activeTools.length,
  );

  // 1. Stopping
  if (isStopping) {
    return build(
      kind: RunActivityKind.stopping,
      verb: tr('正在停止…', 'Stopping…'),
      tone: TurnHealthTone.active,
    );
  }

  // 2. Waiting on user approval
  if (hasPendingApproval) {
    final pendingLabel = pendingPermissions.isNotEmpty
        ? formatNativeToolLiveStatus(
            pendingPermissions.first.request.toolCall,
            workspaceCwd: sessionCwd,
          )
        : phoneApprovals.first.summary;
    final clean = pendingLabel.trim();
    return build(
      kind: RunActivityKind.approval,
      verb: tr('等你确认', 'Needs approval'),
      detail: clean,
      pillText: clean.isNotEmpty
          ? tr('等你确认 · $clean', 'Needs approval · $clean')
          : tr('等你确认', 'Needs approval'),
      tone: TurnHealthTone.waitingApproval,
    );
  }

  // 3. Transient network / 429 retry
  if (activeRetry != null || livePhase == TurnLivePhase.retrying) {
    final label = activeRetry?.compactPillLabel() ?? tr('重试中…', 'Retrying…');
    return build(
      kind: RunActivityKind.retrying,
      verb: label,
      tone: TurnHealthTone.retrying,
    );
  }

  // 4. Active tool call (unless model already moved on to thinking/responding)
  if (activeTools.isNotEmpty &&
      livePhase != TurnLivePhase.thinking &&
      livePhase != TurnLivePhase.responding) {
    final latest = activeTools.last;
    final split = splitToolVerbAndDetail(
      latest,
      workspaceCwd: sessionCwd,
      activeToolCount: activeTools.length,
    );
    final rawLabel = formatNativeToolLiveStatus(
      latest,
      workspaceCwd: sessionCwd,
    );
    final suffix = activeTools.length > 1 ? ' (+${activeTools.length - 1})' : '';
    return build(
      kind: RunActivityKind.tool,
      verb: split.verb,
      detail: split.detail,
      detailIsCode: split.detailIsCode,
      pillText: '$rawLabel$suffix',
      tone: TurnHealthTone.active,
    );
  }

  // 5. Explicit native status update
  final native = liveStatusLabel?.trim();
  if (native != null && native.isNotEmpty) {
    return build(
      kind: RunActivityKind.status,
      verb: native,
      tone: TurnHealthTone.active,
    );
  }

  // 6. Live thinking
  if (livePhase == TurnLivePhase.thinking) {
    final heading = (latestAssistantThoughtHeadline(lastAssistant) ?? '').trim();
    return build(
      kind: RunActivityKind.thinking,
      verb: heading.isNotEmpty
          ? tr('思考', 'Thinking')
          : tr('思考中', 'Thinking'),
      detail: heading,
      pillText: heading.isNotEmpty
          ? tr('思考 · $heading', 'Thinking · $heading')
          : tr('思考中', 'Thinking'),
      tone: TurnHealthTone.active,
    );
  }

  // 7. Live responding
  if (livePhase == TurnLivePhase.responding) {
    return build(
      kind: RunActivityKind.responding,
      verb: tr('回复中', 'Responding'),
      tone: TurnHealthTone.active,
    );
  }

  // 8. Background tool still active while model is quiet
  if (activeTools.isNotEmpty) {
    final latest = activeTools.last;
    final split = splitToolVerbAndDetail(
      latest,
      workspaceCwd: sessionCwd,
      activeToolCount: activeTools.length,
    );
    final rawLabel = formatNativeToolLiveStatus(
      latest,
      workspaceCwd: sessionCwd,
    );
    final suffix = activeTools.length > 1 ? ' (+${activeTools.length - 1})' : '';
    return build(
      kind: RunActivityKind.tool,
      verb: split.verb,
      detail: split.detail,
      detailIsCode: split.detailIsCode,
      pillText: '$rawLabel$suffix',
      tone: TurnHealthTone.active,
    );
  }

  // 9. Active plan step
  final planLabel = currentPlan?.content.trim();
  if (planLabel != null && planLabel.isNotEmpty) {
    return build(
      kind: RunActivityKind.status,
      verb: planLabel,
      tone: TurnHealthTone.active,
    );
  }

  // 10. Post-tool gap contextual hint or factual waiting for next engine event
  final lastSettledTool =
      lastAssistant != null && lastAssistant.toolCalls.isNotEmpty
      ? lastAssistant.toolCalls.last
      : null;
  final gapHint = lastSettledTool != null
      ? derivePostToolGapHint(lastSettledTool, workspaceCwd: sessionCwd)
      : '';
  if (gapHint.isNotEmpty) {
    return build(
      kind: RunActivityKind.waiting,
      verb: inline
          ? tr('等待响应', 'Waiting')
          : tr('等待引擎响应', 'Waiting for engine'),
      detail: gapHint,
      pillText: inline ? gapHint : tr('等待响应 · $gapHint', 'Waiting · $gapHint'),
      tone: TurnHealthTone.active,
    );
  }
  return build(
    kind: RunActivityKind.waiting,
    verb: inline
        ? tr('等待响应…', 'Waiting…')
        : tr('等待引擎响应…', 'Waiting for engine…'),
    tone: TurnHealthTone.active,
  );
}

/// Derives a concise contextual hint for the quiet gap immediately after a
/// tool finishes and before the next thought/text/tool event arrives.
///
/// Returns an empty string if [lastTool] is still active or has no recognizable
/// post-tool context.
String derivePostToolGapHint(AcpToolCall lastTool, {String? workspaceCwd}) {
  final effectiveStatus = lastTool.deferredTerminalStatus ?? lastTool.status;
  if (!effectiveStatus.isTerminal) return '';

  final rawCmd = _extractCommandHint(lastTool).toLowerCase();
  final isTestCmd = RegExp(
    r'\b(?:flutter\s+test|dart\s+test|pytest|jest|vitest|npm\s+test|pnpm\s+test|yarn\s+test|cargo\s+test|go\s+test|unittest|ctest|mvn\s+test|gradle\s+test)\b',
  ).hasMatch(rawCmd);

  if (effectiveStatus == AcpToolStatus.failed) {
    if (isTestCmd) return tr('测试失败，正在排查', 'Tests failed, investigating');
    return tr('上一步工具失败，正在分析原因', 'Previous tool failed, analyzing');
  }

  if (lastTool.status == AcpToolStatus.cancelled) {
    return tr('工具已取消，等待下一步', 'Tool cancelled, awaiting next step');
  }

  if (lastTool.kind == AcpToolKind.execute) {
    if (isTestCmd) return tr('测试已跑完，整理结果', 'Tests finished, summarizing');
    if (rawCmd.contains('git commit')) return tr('已提交更改，继续处理', 'Changes committed, continuing');
    if (rawCmd.contains('git push')) return tr('已推送远端，继续处理', 'Pushed to remote, continuing');
    if (RegExp(
      r'\b(?:npm\s+(?:i|install)|pnpm\s+(?:i|install|add)|yarn\s+(?:install|add)|pip\s+install|flutter\s+pub\s+get|dart\s+pub\s+get|cargo\s+(?:build|add)|apt(?:-get)?\s+install)\b',
    ).hasMatch(rawCmd)) {
      return tr('依赖处理完成，继续中', 'Dependencies ready, continuing');
    }
    return tr('命令已返回，分析输出中', 'Command finished, analyzing output');
  }

  switch (lastTool.kind) {
    case AcpToolKind.edit:
    case AcpToolKind.delete:
    case AcpToolKind.move:
      return tr('文件改动完成，整理下一步', 'Files updated, planning next step');
    case AcpToolKind.read:
    case AcpToolKind.search:
    case AcpToolKind.fetch:
      return tr('已读取上下文，组织思路', 'Context read, organizing thoughts');
    default:
      return '';
  }
}

String _extractCommandHint(AcpToolCall tc) {
  final buf = StringBuffer(tc.title);
  final raw = tc.rawInput;
  if (raw is Map) {
    for (final key in const ['command', 'cmd', 'CommandLine', 'script']) {
      final v = raw[key];
      if (v is String && v.trim().isNotEmpty) {
        buf.write(' ');
        buf.write(v);
      }
    }
  } else if (raw is String && raw.trim().isNotEmpty) {
    buf.write(' ');
    buf.write(raw);
  }
  return buf.toString();
}



/// Value-deduplicated foreground activity provider.
///
/// Watches only semantic fields (excluding `turnChars`, `thoughtChars`,
/// `answerChars`, and `liveTokensPerSecond`) so streaming chunks that do not
/// change the active phase or headline do not rebuild [ActivityStrip].
final runActivityProvider = Provider.autoDispose.family<RunActivity?, bool>((
  ref,
  inline,
) {
  final chat = ref.watch(
    chatProvider.select(
      (c) => (
        isBusy: c.isBusy,
        isStopping: c.isStopping,
        pendingPermissions: c.pendingPermissions,
        startedAt: c.turnStartedAt,
        livePhase: c.livePhase,
        liveStatusLabel: c.liveStatusLabel,
        activeRetry: c.activeRetry,
        sessionCwd: c.sessionCwd,
        plan: c.transcript.plan,
        lastItem: c.transcript.items.isNotEmpty ? c.transcript.items.last : null,
      ),
    ),
  );
  final phoneApprovals = ref.watch(
    phoneControlProvider.select((p) => p.pendingApprovals),
  );
  return resolveRunActivity(
    isBusy: chat.isBusy,
    isStopping: chat.isStopping,
    pendingPermissions: chat.pendingPermissions,
    phoneApprovals: phoneApprovals,
    startedAt: chat.startedAt,
    livePhase: chat.livePhase,
    liveStatusLabel: chat.liveStatusLabel,
    activeRetry: chat.activeRetry,
    sessionCwd: chat.sessionCwd,
    plan: chat.plan,
    lastItem: chat.lastItem,
    inline: inline,
  );
});
