// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import '../../l10n/app_strings.dart';
import 'dart:async';

import 'package:acp_client/acp_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/chat_state.dart';
import '../../state/hosts_state.dart';
import '../../state/phone_state.dart';
import '../../state/runtime_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../state/workspaces_state.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/settings_widgets.dart';
import '../share/share_screen.dart';
import '../shell/page_frame.dart';
import '../terminal/terminal_screen.dart';
import '../theme/theme.dart';
import '../workspace/workspace_screen.dart';
import 'activity_strip.dart';
import 'diff_and_output_page.dart';
import 'permission_controls.dart';
import 'subagent_panel.dart';
import 'tool_format.dart';

/// Conversation details, live plan checklist, tool trajectory & diffs page.
class SessionDetailPage extends ConsumerStatefulWidget {
  const SessionDetailPage({super.key});

  @override
  ConsumerState<SessionDetailPage> createState() => _SessionDetailPageState();
}

class _SessionDetailPageState extends ConsumerState<SessionDetailPage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatProvider);
    final phoneApprovals = ref.watch(
      phoneControlProvider.select((p) => p.pendingApprovals),
    );
    final sessions = ref.watch(sessionsProvider);
    final hosts = ref.watch(hostsProvider);
    final settings = ref.watch(settingsProvider);
    final runtime = ref.watch(localRuntimeProvider).status;
    final current = sessions.currentSession;
    final title = current != null
        ? sessions.displayTitle(current)
        : context.tr('对话详情', 'Chat Details');
    final toolCalls = <AcpToolCall>[
      for (final item in chat.transcript.items)
        if (item is AssistantTranscriptItem) ...item.toolCalls,
    ];
    final plan = chat.transcript.plan;
    final diffs = collectTranscriptDiffs(
      chat.transcript,
      workspaceCwd: chat.sessionCwd,
    );
    final usage = chat.transcript.usage;
    final activeMode = chat.sessionAgentMode ?? settings.agentMode;
    final activePerm = chat.sessionToolPermission ?? settings.toolPermission;
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final hasPendingApproval =
        chat.pendingPermissions.isNotEmpty || phoneApprovals.isNotEmpty;
    final activeTools = toolCalls.where((t) => t.status.isActive).toList();
    String? liveStatusText;
    if (chat.isBusy || hasPendingApproval) {
      final lastItem = chat.transcript.items.isNotEmpty
          ? chat.transcript.items.last
          : null;
      final lastAssistant =
          lastItem is AssistantTranscriptItem ? lastItem : null;
      final pendingApprovalLabel = chat.pendingPermissions.isNotEmpty
          ? formatNativeToolLiveStatus(
              chat.pendingPermissions.first.request.toolCall,
              workspaceCwd: chat.sessionCwd,
            )
          : (phoneApprovals.isNotEmpty ? phoneApprovals.first.summary : null);
      liveStatusText = resolveNativeHeaderStatus(
        phase: chat.livePhase,
        activeToolStatus: activeTools.isNotEmpty
            ? formatNativeToolLiveStatus(
                activeTools.last,
                workspaceCwd: chat.sessionCwd,
              )
            : null,
        nativeStatusLabel: chat.liveStatusLabel,
        activePlanLabel: plan.where((p) => p.isInProgress).firstOrNull?.content,
        liveThoughtHeadline: chat.livePhase == TurnLivePhase.thinking
            ? latestAssistantThoughtHeadline(lastAssistant)
            : null,
        activeRetry: chat.activeRetry,
        isStopping: chat.isStopping,
        hasPendingApproval: hasPendingApproval,
        pendingApprovalLabel: pendingApprovalLabel,
        activeToolCount: activeTools.length,
      );
    }

    return AppPage.list(
      title: tr('对话详情', 'Chat details'),
      subtitle: Text(title),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: SegmentedPill<int>(
            selected: _tab,
            onChanged: (v) => setState(() => _tab = v),
            segments: [
              PillSegment(0, tr('概览', 'Overview')),
              PillSegment(1, plan.isEmpty ? tr('计划', 'Plan') : tr('计划(${plan.length})', 'Plan(${plan.length})')),
              PillSegment(2, tr('轨迹(${toolCalls.length})', 'Trace(${toolCalls.length})')),
              PillSegment(3, 'Diff(${diffs.length})'),
            ],
          ),
        ),
        if (_tab == 0) ...[
          SettingsSection(
            title: tr('基本信息', 'Basics'),
            children: [
              InfoRow(label: tr('标题', 'Title'), value: title),
              InfoRow(label: tr('当前状态', 'Current status'), value: liveStatusText ?? tr('空闲', 'Idle')),
              InfoRow(
                label: tr('会话 ID', 'Session ID'),
                value: chat.sessionId ?? tr('未创建', 'Not created'),
                mono: true,
              ),
              InfoRow(label: tr('主机', 'Host'), value: hosts.activeLabel()),
              InfoRow(
                label: tr('工作区目录', 'Workspace folders'),
                value: displayWorkspacePath(
                  chat.sessionCwd ?? ref.read(effectiveWorkingDirProvider),
                  local: hosts.active.isLocal,
                  homePath: runtime.homePath,
                  storageRoot: runtime.phoneStoragePath,
                ),
                mono: true,
              ),
              if (chat.additionalDirectories.isNotEmpty)
                InfoRow(
                  label: tr('额外挂载目录', 'Extra mounted folders'),
                  value: chat.additionalDirectories.join(', '),
                  mono: true,
                ),
              InfoRow(
                label: tr('执行 / 审批模式', 'Execution / approval mode'),
                value: '${activeMode.label} · ${activePerm.label}',
              ),
              InfoRow(
                label: tr('消息 / 工具数', 'Messages / tools'),
                value:
                    tr('${chat.transcript.items.length} 条（含 ${toolCalls.length} 次工具调用）', '${chat.transcript.items.length} items (including ${toolCalls.length} tool calls)'),
              ),
            ],
          ),
          if (usage != null)
            SettingsSection(
              title: tr('上下文与用量', 'Context & usage'),
              children: [
                if (usage.effectiveUsedTokens != null)
                  InfoRow(
                    label: tr('已用上下文', 'Context used'),
                    value: usage.sizeTokens != null && usage.sizeTokens! > 0
                        ? '${formatContextTokens(usage.effectiveUsedTokens!)} / ${formatContextTokens(usage.sizeTokens!)} (${formatContextPercent((usage.effectiveUsedTokens! / usage.sizeTokens!).clamp(0.0, 1.0))})'
                        : formatContextTokens(usage.effectiveUsedTokens!),
                    mono: true,
                  ),
                if (usage.inputTokens != null)
                  InfoRow(
                    label: tr('本轮输入', 'Input this turn'),
                    value: formatContextTokens(usage.inputTokens!),
                    mono: true,
                  ),
                if (usage.outputTokens != null)
                  InfoRow(
                    label: tr('本轮输出', 'Output this turn'),
                    value: formatContextTokens(usage.outputTokens!),
                    mono: true,
                  ),
                if (usage.thoughtTokens != null && usage.thoughtTokens! > 0)
                  InfoRow(
                    label: tr('本轮思考', 'Thinking this turn'),
                    value: formatContextTokens(usage.thoughtTokens!),
                    mono: true,
                  ),
                if (usage.costAmount != null)
                  InfoRow(
                    label: tr('估算费用', 'Estimated cost'),
                    value:
                        '${usage.costAmount!.toStringAsFixed(4)} ${usage.costCurrency ?? ''}'
                            .trim(),
                    mono: true,
                  ),
              ],
            ),
          ListPageCard(
            title: tr('对当前对话操作', 'Actions on this chat'),
            children: [
              if (chat.isBusy || hasPendingApproval)
                ListPageRow(
                  icon: hasPendingApproval
                      ? AppIcons.approval
                      : AppIcons.running,
                  iconColor: hasPendingApproval ? dsh.warning : scheme.primary,
                  title: tr('实时运行状态与日志', 'Live run status & logs'),
                  subtitle: liveStatusText ?? tr('查看当前轮次进度、速度与引擎输出', 'View current turn progress, speed and engine output'),
                  onTap: () => unawaited(showPlanAndActivitySheet(context, ref)),
                ),
              ListPageRow(
                icon: AppIcons.permissions,
                title: tr('审批与执行模式', 'Approval & execution mode'),
                subtitle: '${activeMode.label} · ${activePerm.label}',
                onTap: () => unawaited(showApprovalModeSheet(context, ref)),
              ),
              ListPageRow(
                icon: AppIcons.diagnostics,
                title: tr('订阅额度与上下文用量', 'Subscription quota & context usage'),
                subtitle: tr('查看 5 小时 / 周额度、窗口占比并执行 /compact', 'View 5-hour / weekly quota, window share and run /compact'),
                onTap: () => unawaited(showContextUsageSheet(context, ref)),
              ),
              ListPageRow(
                icon: AppIcons.files,
                title: tr('打开工作区文件', 'Open workspace files'),
                subtitle: tr('查看或编辑工作区目录内容', 'View or edit workspace directory contents'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WorkspaceScreen(),
                  ),
                ),
              ),
              ListPageRow(
                icon: AppIcons.terminal,
                title: tr('打开终端', 'Open terminal'),
                subtitle: tr('本机 Shell 或 SSH PTY 交互终端', 'Local shell or SSH PTY terminal'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const TerminalScreen(),
                  ),
                ),
              ),
              ListPageRow(
                icon: AppIcons.share,
                title: tr('分享长图 / 导出 / 回放', 'Share image / export / replay'),
                subtitle: tr('自动脱敏密钥后生成图片或 Markdown', 'Auto-redact secrets, then generate an image or Markdown'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const ShareScreen()),
                ),
              ),
            ],
          ),
        ] else if (_tab == 1) ...[
          if (plan.isEmpty)
            EmptyView(
              icon: AppIcons.todo,
              title: tr('暂无任务计划清单', 'No task plan yet'),
              message: tr('开启 /plan 计划模式或触发复杂任务后，Antigravity 输出的实时步骤清单会显示在这里。', 'After you enable /plan mode or trigger a complex task, Antigravity\'s live step checklist shows up here.'),
            )
          else
            ListPageCard(
              title:
                  tr('已完成 ${plan.where((p) => p.isCompleted).length} / ${plan.length}', 'Completed ${plan.where((p) => p.isCompleted).length} / ${plan.length}'),
              children: [
                for (final entry in plan)
                  ListPageRow(
                    icon: entry.isCompleted
                        ? AppIcons.success
                        : entry.isInProgress
                        ? AppIcons.inProgress
                        : entry.isFailed
                        ? AppIcons.stepFailed
                        : entry.isSkipped
                        ? AppIcons.stepSkipped
                        : AppIcons.pending,
                    iconColor: entry.isCompleted
                        ? dsh.success
                        : entry.isInProgress
                        ? scheme.primary
                        : entry.isFailed
                        ? dsh.danger
                        : dsh.textTertiary,
                    title: entry.content,
                    titleMaxLines: 3,
                    meta: entry.priority,
                    chevron: false,
                  ),
              ],
            ),
        ] else if (_tab == 2) ...[
          if (extractSubagentNodes(toolCalls) case final subNodes
              when subNodes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: SubagentLineageCard(
                nodes: subNodes,
                initiallyExpanded: true,
              ),
            ),
          if (toolCalls.isEmpty)
            EmptyView(
              icon: AppIcons.terminal,
              title: tr('暂无工具调用', 'No tool calls yet'),
              message: tr('本对话中的命令执行、文件读写和 MCP 调用会按时间顺序记录在这里。', 'Command runs, file reads/writes and MCP calls in this chat are logged here in time order.'),
            )
          else
            Builder(
              builder: (context) {
                final records = <({
                  AcpToolCall call,
                  String turnItemId,
                  int turnNumber,
                  DateTime timestamp,
                })>[];
                var turnNo = 0;
                for (final item in chat.transcript.items) {
                  if (item is AssistantTranscriptItem) {
                    turnNo++;
                    for (final tc in item.toolCalls) {
                      records.add((
                        call: tc,
                        turnItemId: item.id,
                        turnNumber: turnNo,
                        timestamp: item.timestamp,
                      ));
                    }
                  }
                }
                String hhmm(DateTime ts) {
                  final l = ts.toLocal();
                  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
                }
                return ListPageCard(
                  title: tr('共 ${records.length} 次工具调用（点击跳转到对应对话）', '${records.length} tool calls in total (tap to jump to the chat)'),
                  children: [
                    for (final rec in records.reversed)
                      ListPageRow(
                        icon: _toolIcon(rec.call.kind),
                        iconColor: _toolStatusColor(rec.call.status, scheme, dsh),
                        title: formatNativeToolLiveStatus(
                          rec.call,
                          workspaceCwd: chat.sessionCwd,
                        ),
                        subtitle: context.tr(
                          '第 ${rec.turnNumber} 轮 · ${hhmm(rec.timestamp)} · ${rec.call.locations.isNotEmpty ? rec.call.locations.map((l) => displayToolPath(l.path, workspaceCwd: chat.sessionCwd)).join(', ') : formatToolSummary(rec.call, workspaceCwd: chat.sessionCwd)}',
                          'Turn ${rec.turnNumber} · ${hhmm(rec.timestamp)} · ${rec.call.locations.isNotEmpty ? rec.call.locations.map((l) => displayToolPath(l.path, workspaceCwd: chat.sessionCwd)).join(', ') : formatToolSummary(rec.call, workspaceCwd: chat.sessionCwd)}',
                        ),
                        meta: _toolStatusLabel(rec.call.status),
                        onTap: () {
                          ref
                              .read(chatScrollTargetProvider.notifier)
                              .jumpTo(rec.turnItemId);
                          Navigator.of(context).pop();
                        },
                      ),
                  ],
                );
              },
            ),
        ] else ...[
          if (diffs.isEmpty)
            EmptyView(
              icon: AppIcons.diff,
              title: tr('暂无文件变更 Diff', 'No file diffs yet'),
              message: tr('当 Antigravity 修改工作区文件后，变更汇总会显示在这里，并支持全屏审阅。', 'After Antigravity edits workspace files, the change summary appears here with full-screen review.'),
            )
          else
            ListPageCard(
              title: tr('共 ${diffs.length} 处文件变更', '${diffs.length} file changes in total'),
              children: [
                for (final d in diffs)
                  ListPageRow(
                    icon: AppIcons.diff,
                    title: d.path,
                    subtitle: '+${d.addedLines} / −${d.removedLines}',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            DiffViewerPage(entries: [d], title: d.path),
                      ),
                    ),
                  ),
                ListPageRow(
                  icon: AppIcons.openExternal,
                  title: tr('全屏查看全部变更 Diff', 'View all diffs full screen'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DiffViewerPage.fromTranscript(
                        chat.transcript,
                        workspaceCwd: chat.sessionCwd,
                      ),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }

  IconData _toolIcon(AcpToolKind kind) => switch (kind) {
    AcpToolKind.execute => AppIcons.terminal,
    AcpToolKind.read => AppIcons.document,
    AcpToolKind.edit => AppIcons.edit,
    AcpToolKind.search => AppIcons.search,
    AcpToolKind.fetch => AppIcons.web,
    _ => AppIcons.tool,
  };

  Color _toolStatusColor(
    AcpToolStatus status,
    ColorScheme scheme,
    DshColors dsh,
  ) => switch (status) {
    AcpToolStatus.inProgress => scheme.primary,
    AcpToolStatus.paused || AcpToolStatus.pending => dsh.warning,
    AcpToolStatus.failed => dsh.danger,
    AcpToolStatus.cancelled => dsh.textTertiary,
    AcpToolStatus.completed => dsh.success,
  };

  String _toolStatusLabel(AcpToolStatus status) => switch (status) {
    AcpToolStatus.inProgress => tr('运行中', 'Running'),
    AcpToolStatus.paused => tr('待确认', 'Pending'),
    AcpToolStatus.pending => tr('等待中', 'Waiting'),
    AcpToolStatus.failed => tr('失败', 'Failed'),
    AcpToolStatus.cancelled => tr('已取消', 'Cancelled'),
    AcpToolStatus.completed => tr('已完成', 'Done'),
  };
}
