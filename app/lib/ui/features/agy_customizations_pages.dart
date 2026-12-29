// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.
// Native Antigravity CLI (`agy`) customizations: Custom Agents, Lifecycle Hooks (`hooks.json`), and Plugins (`plugin.json` / `config.json`).

import '../../l10n/app_strings.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/agy_config_state.dart';
import '../../state/chat_state.dart';
import '../../state/hosts_state.dart';
import '../../state/plugin_detail_state.dart';
import '../../state/plugin_marketplace_state.dart';
import '../../state/plugin_preflight.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import '../web/remote_control_sheet.dart';
import 'plugin_brand_icon.dart';
import 'plugin_marketplace_view.dart';
import 'plugin_runtime_deps_sheet.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 1. Custom Agents Management Page (/agents)
// ─────────────────────────────────────────────────────────────────────────────

/// Switches the active Main Agent passed to `agy acp --agent <name>`, guarding
/// in-flight turns and smoothly restarting the local ACP process or triggering
/// SSH ACP reconnect so the selected agent takes effect immediately.
Future<bool> switchMainAgentFlow(
  BuildContext context,
  WidgetRef ref,
  String agentName,
) async {
  final target = normalizeMainAgentName(agentName);
  final current = ref.read(settingsProvider).activeMainAgent;
  if (target == current) return false;

  final isBusy = ref.read(chatProvider).isBusy;
  if (isBusy) {
    final targetLabel = target.isEmpty ? tr('默认主 Agent（官方）', 'Default Main Agent') : '"$target"';
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(context.tr('切换主 Agent 并重启引擎？', 'Switch Main Agent & Restart?')),
        content: Text(
          context.tr('当前对话正在生成回复。切换主 Agent 为 $targetLabel 需要重启 agy acp 会话引擎并中断本轮生成，是否继续？', 'A turn is running. Switching to $targetLabel restarts agy acp and interrupts it. Continue?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: Text(context.tr('确认切换', 'Switch')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
  }

  final isLocal = ref.read(hostsProvider).active.isLocal;
  if (isLocal) {
    final restarted = await ref
        .read(localRuntimeProvider.notifier)
        .switchMainAgent(target);
    if (!context.mounted) return true;
    showBriefNotice(
      context,
      target.isEmpty
          ? (restarted ? context.tr('已切回默认主 Agent，正在重启本机引擎生效', 'Reset to default agent — restarting engine') : context.tr('已切回默认主 Agent', 'Reset to default agent'))
          : (restarted
                ? context.tr('已切换主 Agent 为「$target」，正在重启本机引擎生效', 'Switched to "$target" — restarting engine')
                : context.tr('已设「$target」为主 Agent，启动引擎后生效', 'Set "$target" as main agent (active on start)')),
    );
    return true;
  }

  await ref.read(settingsProvider.notifier).setActiveMainAgent(target);
  if (!context.mounted) return true;
  showBriefNotice(
    context,
    target.isEmpty
        ? context.tr('已切回默认主 Agent，正在重连 SSH 会话生效', 'Reset to default agent — reconnecting SSH')
        : context.tr('已切换主 Agent 为「$target」，正在重连 SSH 会话生效', 'Switched to "$target" — reconnecting SSH'),
  );
  return true;
}

/// Prompts for an explicit Main Agent name (useful for SSH remote hosts or
/// agents declared outside local scan paths) and switches to it cleanly.
Future<bool> showCustomMainAgentInputDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final current = ref.read(settingsProvider).activeMainAgent;
  final ctrl = TextEditingController(text: current);
  final submitted = await showAppDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(context.tr('指定主 Agent 名称', 'Set Main Agent Name')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('输入 agy agents 中可见的 Agent 名称（留空则切回官方默认）。启动会话时将透传 --agent <name>。', 'Enter an agent name from agy agents (blank for default). Passed via --agent <name>.'),
            style: Theme.of(d).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('custom-main-agent-input'),
            controller: ctrl,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: context.tr('Agent 名称', 'Agent Name'),
              hintText: context.tr('例如 architect 或 plugin-agent', 'e.g. architect or plugin-agent'),
            ),
            onSubmitted: (v) => Navigator.of(d).pop(v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(d).pop(),
          child: Text(context.tr('取消', 'Cancel')),
        ),
        FilledButton(
          key: const ValueKey('custom-main-agent-confirm'),
          onPressed: () => Navigator.of(d).pop(ctrl.text),
          child: Text(context.tr('应用', 'Apply')),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (submitted == null || !context.mounted) return false;
  final trimmed = submitted.trim();
  if (trimmed.isNotEmpty && normalizeMainAgentName(trimmed).isEmpty) {
    showBriefNotice(context, context.tr('Agent 名称仅支持字母、数字及 . _ : @ / -，且不能以 - 开头', 'Invalid agent name (letters, numbers, . _ : @ / - only; cannot start with -)'));
    return false;
  }
  return switchMainAgentFlow(context, ref, trimmed);
}

class CustomAgentsPage extends ConsumerWidget {
  const CustomAgentsPage({super.key});

  static List<({
    String name,
    String label,
    String desc,
    String body,
  })> get _presets => [
    (
      name: 'code-reviewer',
      label: tr('代码审查', 'Code Review'),
      desc: tr('审查代码改动中的逻辑缺陷、并发安全与边界条件', 'Review diffs for logic bugs, concurrency issues & edge cases'),
      body: tr(
        '# Code Reviewer\n\n专注于严格审查变更：\n- 优先排查逻辑 bug、空指针、并发竞争与权限绕过；\n- 仅输出高置信度问题与具体修复建议，避免空泛点评。',
        '# Code Reviewer\n\nFocus on strict diff review:\n- Prioritize logic bugs, null safety, race conditions & auth bypasses;\n- Only report high-confidence issues with concrete fixes.',
      ),
    ),
    (
      name: 'architect',
      label: tr('架构设计', 'Architecture'),
      desc: tr('先调研代码库并给出清晰模块拆分、数据流与风险权衡方案', 'Analyze the codebase and propose clear module boundaries & tradeoffs'),
      body: tr(
        '# Architecture Advisor\n\n在动手写代码前：\n- 梳理现有模块边界与关键调用链；\n- 给出 1~2 套权衡清晰的落地设计，标注兼容性与回归风险。',
        '# Architecture Advisor\n\nBefore writing code:\n- Map existing module boundaries and key call chains;\n- Propose 1–2 concrete designs with tradeoffs and regression risks.',
      ),
    ),
    (
      name: 'doc-writer',
      label: tr('文档助手', 'Docs Writer'),
      desc: tr('整理 README、接口文档与变更说明，确保与真实代码一致', 'Maintain README, API docs & changelogs grounded in actual code'),
      body: tr(
        '# Documentation Specialist\n\n编写精炼、与源码一致的技术文档：\n- 所有文件路径、命令与配置字段均以实际代码为准；\n- 避免冗余套话，突出快速上手与常见问题。',
        '# Documentation Specialist\n\nWrite concise technical docs matching the real source:\n- Verify every path, command & config key against code;\n- Avoid fluff; highlight quickstart and common pitfalls.',
      ),
    ),
  ];

  Future<void> _showEditSheet(
    BuildContext context,
    WidgetRef ref, {
    AgyCustomAgentItem? initial,
  }) async {
    final saved = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      builder: (_) => _CustomAgentEditSheet(
        initial: initial,
        presets: _presets,
      ),
    );
    if (saved == true && context.mounted) {
      showBriefNotice(context, context.tr('已保存 Custom Agent，新会话自动生效', 'Saved Custom Agent (active in new chats)'));
    }
  }

  Future<void> _showPluginAgentPreview(
    BuildContext context,
    WidgetRef ref,
    AgyCustomAgentItem agent,
    bool isSelected,
  ) async {
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(agent.name),
              Text(
                '${agent.scopeLabel}${agent.mainAgent ? context.tr(' · 支持作为主 Agent', ' · Main Agent') : context.tr(' · 仅作子智能体', ' · Subagent only')}',
                style: Theme.of(sheetCtx).textTheme.labelMedium?.copyWith(
                  color: Theme.of(sheetCtx).colorScheme.primary,
                ),
              ),
              if (agent.description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  agent.description,
                  style: Theme.of(sheetCtx).textTheme.bodyMedium,
                ),
              ],
              const SizedBox(height: 14),
              if (agent.mainAgent)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(
                      switchMainAgentFlow(
                        context,
                        ref,
                        isSelected ? '' : agent.name,
                      ),
                    );
                  },
                  icon: Icon(
                    isSelected ? AppIcons.restart : AppIcons.selected,
                    size: 16,
                  ),
                  label: Text(isSelected ? context.tr('切回默认主 Agent', 'Reset to Default') : context.tr('设为当前主 Agent', 'Set as Main Agent')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    AgyCustomAgentItem item,
  ) async {
    if (item.isPlugin) {
      showBriefNotice(context, context.tr('该 Agent 来自已启用插件，请在插件管理页停用或卸载对应插件', 'This agent comes from a plugin — disable or uninstall it in Plugins'));
      return;
    }
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(context.tr('删除 Custom Agent「${item.name}」？', 'Delete agent "${item.name}"?')),
        content: Text(context.tr('将删除文件：\n${item.filePath}', 'Deletes:\n${item.filePath}')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: Text(context.tr('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (ok == true) {
      final wasActive =
          ref.read(settingsProvider).activeMainAgent.toLowerCase() ==
          item.name.toLowerCase();
      await ref.read(agyConfigProvider.notifier).deleteCustomAgent(item);
      if (wasActive && context.mounted) {
        await switchMainAgentFlow(context, ref, '');
      }
      if (context.mounted) showBriefNotice(context, context.tr('已删除 ${item.name}', 'Deleted ${item.name}'));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(agyConfigProvider);
    final activeMainAgent = ref.watch(
      settingsProvider.select((s) => s.activeMainAgent),
    );
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);

    return AppPage.list(
      title: tr('自定义 Agents', 'Custom Agents'),
      subtitle: Text(
        context.tr('管理全局、工作区与已启用插件中的智能体，并选择主会话 Agent（--agent）', 'Manage global, workspace & plugin agents, and pick the main --agent'),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('重新扫描', 'Rescan'),
          onPressed: () =>
              unawaited(ref.read(agyConfigProvider.notifier).refresh()),
        ),
        GlassIconButton(
          icon: AppIcons.add,
          tooltip: context.tr('新建 Agent', 'New Agent'),
          onPressed: () => unawaited(_showEditSheet(context, ref)),
        ),
      ],
      children: [
        ListPageCard(
          key: const ValueKey('agents-active-main-card'),
          title: context.tr('当前主会话 Agent', 'Active Main Agent'),
          children: [
            ListPageRow(
              icon: AppIcons.subagents,
              iconColor: activeMainAgent.isNotEmpty ? scheme.primary : null,
              title: activeMainAgent.isEmpty
                  ? context.tr('默认主 Agent（官方）', 'Default Main Agent')
                  : activeMainAgent,
              subtitle: activeMainAgent.isEmpty
                  ? context.tr('当前未指定自定义主 Agent；选中下方支持 Main 的智能体后，将自动通过 agy acp --agent <name> 启动。', 'Using default agent. Pick any Main-capable agent below to launch with --agent <name>.')
                  : context.tr('已启用 agy acp --agent $activeMainAgent（新会话生效，切换时自动重启引擎）', 'Using agy acp --agent $activeMainAgent (restarts engine on change)'),
              subtitleMaxLines: 3,
              chevron: false,
              trailing: Wrap(
                spacing: 6,
                children: [
                  if (activeMainAgent.isNotEmpty)
                    OutlinedButton(
                      key: const ValueKey('agent-reset-default-btn'),
                      onPressed: () =>
                          unawaited(switchMainAgentFlow(context, ref, '')),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: Text(context.tr('切回默认', 'Reset')),
                    ),
                  TextButton(
                    key: const ValueKey('agent-custom-name-btn'),
                    onPressed: () =>
                        unawaited(showCustomMainAgentInputDialog(context, ref)),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: Text(tr('指定名称', 'Named')),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (config.customAgents.isEmpty)
          EmptyView(
            icon: AppIcons.subagents,
            title: context.tr('还没有自定义 Agent', 'No Custom Agents Yet'),
            message:
                context.tr('Custom Agents 可将代码审查、架构规划或排障等角色拆分为独立 Markdown 配置（含 mainAgent / subagent 开关），启用 mainAgent 后即可设为主会话角色。', 'Split roles like code review, architecture, or debugging into Markdown configs. Enable mainAgent to use one as your main chat agent.'),
            actionLabel: context.tr('新建第一个 Agent', 'Create Agent'),
            onAction: () => unawaited(_showEditSheet(context, ref)),
          )
        else
          ListPageCard(
            title: context.tr('已发现的 Agents (${config.customAgents.length})', 'Agents (${config.customAgents.length})'),
            children: [
              for (final agent in config.customAgents)
                Builder(
                  builder: (context) {
                    final isSelected =
                        activeMainAgent.isNotEmpty &&
                        activeMainAgent.toLowerCase() ==
                            agent.name.toLowerCase();
                    return ListPageRow(
                      icon: AppIcons.subagents,
                      iconColor: isSelected ? scheme.primary : null,
                      title: agent.name,
                      titleNote: [
                        agent.scopeLabel,
                        if (agent.mainAgent) 'Main',
                        if (agent.subagent) 'Sub',
                      ].join(' · '),
                      subtitle: agent.description,
                      subtitleMaxLines: 2,
                      chevron: !agent.isPlugin,
                      trailing: agent.mainAgent
                          ? (isSelected
                                ? FilledButton.tonalIcon(
                                    key: ValueKey(
                                      'agent-set-main-${agent.name}',
                                    ),
                                    onPressed: () => unawaited(
                                      switchMainAgentFlow(context, ref, ''),
                                    ),
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                    icon: Icon(
                                      AppIcons.selected,
                                      size: 14,
                                      color: dsh.success,
                                    ),
                                    label: Text(context.tr('当前主用', 'Active')),
                                  )
                                : OutlinedButton(
                                    key: ValueKey(
                                      'agent-set-main-${agent.name}',
                                    ),
                                    onPressed: () => unawaited(
                                      switchMainAgentFlow(
                                        context,
                                        ref,
                                        agent.name,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                    child: Text(context.tr('设为主用', 'Use as Main')),
                                  ))
                          : Text(
                              context.tr('仅子智能体', 'Subagent only'),
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: dsh.textTertiary),
                            ),
                      onTap: () => agent.isPlugin
                          ? unawaited(
                              _showPluginAgentPreview(
                                context,
                                ref,
                                agent,
                                isSelected,
                              ),
                            )
                          : unawaited(
                              _showEditSheet(context, ref, initial: agent),
                            ),
                      onLongPress: agent.isPlugin
                          ? null
                          : () => unawaited(_confirmDelete(context, ref, agent)),
                    );
                  },
                ),
            ],
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. Lifecycle Hooks Management Page (/hooks)
// ─────────────────────────────────────────────────────────────────────────────

class HooksPage extends ConsumerStatefulWidget {
  const HooksPage({super.key});

  @override
  ConsumerState<HooksPage> createState() => _HooksPageState();
}

class _HooksPageState extends ConsumerState<HooksPage> {
  int _tab = 0; // 0 = list, 1 = raw hooks.json
  bool _rawGlobal = true;
  final _rawCtrl = TextEditingController();
  bool _rawSynced = false;

  static List<({
    String name,
    String label,
    String event,
    String matcher,
    String command,
  })> get _templates => [
    (
      name: 'command-audit',
      label: tr('命令审计 (PreToolUse)', 'Command Audit (PreToolUse)'),
      event: 'PreToolUse',
      matcher: 'run_command',
      command: 'echo \'{"decision":"allow"}\'',
    ),
    (
      name: 'post-run-check',
      label: tr('后置检查 (PostToolUse)', 'Post Check (PostToolUse)'),
      event: 'PostToolUse',
      matcher: 'run_command',
      command: 'echo \'{}\'',
    ),
    (
      name: 'session-banner',
      label: tr('开场提示 (SessionStart)', 'Session Banner (SessionStart)'),
      event: 'SessionStart',
      matcher: '',
      command: tr(
        'echo \'{"injectSteps":[{"systemMessage":{"systemMessage":"当前在 AGY Go 移动端会话中，回答请精炼清晰。"}}]}\'',
        'echo \'{"injectSteps":[{"systemMessage":{"systemMessage":"Running in AGY Go mobile chat — keep replies concise."}}]}\'',
      ),
    ),
  ];

  @override
  void dispose() {
    _rawCtrl.dispose();
    super.dispose();
  }

  void _syncRawEditor(AgyConfigState config) {
    _rawCtrl.text =
        _rawGlobal ? config.globalHooksJson : config.workspaceHooksJson;
    _rawSynced = true;
  }

  Future<void> _showEditHookSheet({AgyHookEntry? initial}) async {
    final saved = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      builder: (_) => _EditHookSheet(
        initial: initial,
        templates: _templates,
      ),
    );
    if (saved == true && mounted) {
      _syncRawEditor(ref.read(agyConfigProvider));
      showBriefNotice(context, context.tr('已保存 Hook 到 hooks.json', 'Saved hook to hooks.json'));
    }
  }

  Future<void> _confirmDelete(AgyHookEntry entry) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(context.tr('删除 Hook「${entry.name}」？', 'Delete hook "${entry.name}"?')),
        content: Text(context.tr('将从 ${entry.filePath} 中移除此钩子配置。', 'Removes this hook from ${entry.filePath}.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: Text(context.tr('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(agyConfigProvider.notifier).deleteHookEntry(entry);
      if (mounted) {
        _syncRawEditor(ref.read(agyConfigProvider));
        showBriefNotice(context, context.tr('已删除 ${entry.name}', 'Deleted ${entry.name}'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(agyConfigProvider);
    final runtimeMode = ref.watch(
      settingsProvider.select((s) => s.localRuntimeMode),
    );
    final dsh = DshColors.of(context);
    if (!_rawSynced && config.loaded) {
      _syncRawEditor(config);
    }

    return AppPage.list(
      title: tr('生命周期 Hooks', 'Lifecycle hooks'),
      subtitle: Text(context.tr('配置 ~/.gemini/config/hooks.json 与工作区 .agents/hooks.json', 'Configure global & workspace hooks.json')),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('重新读取', 'Reload'),
          onPressed: () async {
            await ref.read(agyConfigProvider.notifier).refresh();
            if (!context.mounted) return;
            _syncRawEditor(ref.read(agyConfigProvider));
            showBriefNotice(context, context.tr('已重新加载 hooks.json', 'Reloaded hooks.json'));
          },
        ),
        if (_tab == 0)
          GlassIconButton(
            icon: AppIcons.add,
            tooltip: context.tr('新建 Hook', 'New Hook'),
            onPressed: () => unawaited(_showEditHookSheet()),
          ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: SegmentedPill<int>(
            selected: _tab,
            onChanged: (v) {
              setState(() => _tab = v);
              if (v == 1) _syncRawEditor(ref.read(agyConfigProvider));
            },
            segments: [
              PillSegment(0, 'Hooks (${config.hooks.length})'),
              PillSegment(1, context.tr('原始 hooks.json', 'Raw hooks.json')),
            ],
          ),
        ),
        if (_tab == 0) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              switch (runtimeMode) {
                LocalRuntimeMode.appine =>
                  context.tr('当前为 Appine Debian 13 模式：Hook 命令可使用 bash / python3 / node 等完整 Debian 工具链。', 'Appine Debian 13 mode: hooks can use bash, python3, node, and the full Debian toolchain.'),
                LocalRuntimeMode.proot =>
                  context.tr('当前为 PRoot Ubuntu 模式：Hook 命令可使用 bash / python3 / node 等完整 Linux 工具链。', 'PRoot Ubuntu mode: hooks can use bash, python3, node, and the full Linux toolchain.'),
                LocalRuntimeMode.nativeBionic =>
                  context.tr('当前为原生模式：Hook 命令通过 /system/bin/sh 执行，如需 python3/node 脚本可在设置中切换为 Appine Debian 13 或 PRoot Ubuntu。', 'Native mode: hooks run via /system/bin/sh. Switch to Appine Debian 13 or PRoot Ubuntu for python3/node.'),
              },
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: dsh.textTertiary,
                height: 1.4,
              ),
            ),
          ),
          if (config.hooks.isEmpty)
            EmptyView(
              icon: AppIcons.workflow,
              title: context.tr('尚未配置生命周期 Hook', 'No Lifecycle Hooks Yet'),
              message:
                  context.tr('支持官方 PreToolUse / PostToolUse / SessionStart / PreInvocation / PostInvocation / Stop 事件，用于在工具调用前后执行拦截、审计或自动格式化脚本。', 'Supports PreToolUse, PostToolUse, SessionStart, PreInvocation, PostInvocation & Stop events for checks, audits, or formatting.'),
              actionLabel: context.tr('新建第一个 Hook', 'Create Hook'),
              onAction: () => unawaited(_showEditHookSheet()),
            )
          else
            ListPageCard(
              title: context.tr('已注册 Hooks (${config.hooks.length})', 'Hooks (${config.hooks.length})'),
              children: [
                for (final entry in config.hooks)
                  ListPageRow(
                    icon: AppIcons.workflow,
                    title: entry.name,
                    titleNote:
                        '${entry.scope == 'workspace' ? context.tr('工作区', 'Workspace') : context.tr('全局', 'Global')} · ${entry.eventLabel}',
                    subtitle: entry.summary,
                    subtitleMaxLines: 2,
                    trailing: LiquidToggle(
                      value: entry.enabled,
                      onChanged: (v) => unawaited(
                        ref
                            .read(agyConfigProvider.notifier)
                            .setHookEnabled(entry, v),
                      ),
                    ),
                    onTap: () => unawaited(_showEditHookSheet(initial: entry)),
                    onLongPress: () => unawaited(_confirmDelete(entry)),
                  ),
              ],
            ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: SegmentedPill<bool>(
              selected: _rawGlobal,
              onChanged: (v) {
                setState(() => _rawGlobal = v);
                _syncRawEditor(ref.read(agyConfigProvider));
              },
              segments: [
                PillSegment(true, context.tr('全局 hooks.json', 'Global hooks.json')),
                PillSegment(false, context.tr('工作区 hooks.json', 'Workspace hooks.json')),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _rawGlobal
                      ? config.globalHooksPath
                      : config.workspaceHooksPath,
                  style: AppType.monoLabel(color: dsh.textTertiary),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _rawCtrl,
                  minLines: 12,
                  maxLines: 24,
                  style: AppType.mono(size: 12.5),
                  decoration: const InputDecoration(
                    hintText: '{\n  "my-hook": { ... }\n}',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final err = await ref
                        .read(agyConfigProvider.notifier)
                        .saveRawHooksJson(
                          global: _rawGlobal,
                          raw: _rawCtrl.text,
                        );
                    if (!context.mounted) return;
                    showBriefNotice(context, err ?? context.tr('已保存 hooks.json', 'Saved hooks.json'));
                  },
                  icon: const Icon(AppIcons.done, size: 17),
                  label: Text(context.tr('校验并保存 hooks.json', 'Validate & Save hooks.json')),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. Plugins Management Page (/plugins)
// ─────────────────────────────────────────────────────────────────────────────

class PluginsPage extends ConsumerStatefulWidget {
  const PluginsPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends ConsumerState<PluginsPage> {
  late int _tab = widget.initialTab; // 0 = marketplace, 1 = installed, 2 = custom
  bool _rawGlobal = true;
  final _rawCtrl = TextEditingController();
  bool _rawSynced = false;

  @override
  void dispose() {
    _rawCtrl.dispose();
    super.dispose();
  }

  void _syncRaw(AgyConfigState config) {
    _rawCtrl.text = _rawGlobal
        ? config.globalPluginsJson
        : config.workspacePluginsJson;
    _rawSynced = true;
  }

  Future<void> _showCreatePluginSheet() async {
    final created = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      builder: (_) => const _CreatePluginSheet(),
    );
    if (created == true && mounted) {
      showBriefNotice(context, context.tr('已创建插件目录，新会话自动加载', 'Plugin created (loads in new chats)'));
    }
  }

  Future<void> _confirmUninstall({
    required String pluginId,
    required String displayName,
    required String dirPath,
    AgyPluginItem? localPlugin,
  }) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(context.tr('卸载插件「$displayName」？', 'Uninstall "$displayName"?')),
        content: Text(
          dirPath.isNotEmpty
              ? context.tr('将调用 agy plugin uninstall 并移除插件目录：\n$dirPath', 'Runs agy plugin uninstall and removes:\n$dirPath')
              : context.tr('将调用 agy plugin uninstall 卸载该插件。', 'Runs agy plugin uninstall to remove this plugin.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: Text(context.tr('卸载', 'Uninstall')),
          ),
        ],
      ),
    );
    if (ok == true) {
      final res = await ref
          .read(pluginMarketplaceProvider.notifier)
          .uninstallPlugin(pluginId, localPlugin: localPlugin);
      if (mounted) showBriefNotice(context, res.message);
    }
  }

  List<_MergedInstalledPlugin> _buildMergedInstalled(
    AgyConfigState config,
    PluginMarketplaceState market,
  ) {
    final byId = <String, _MergedInstalledPlugin>{};
    for (final local in config.plugins) {
      final key = local.id.toLowerCase();
      byId[key] = _MergedInstalledPlugin(
        id: local.id,
        displayName: local.name,
        description: local.description,
        version: local.version,
        dirPath: local.dirPath,
        enabled: local.enabled,
        scopeLabel: switch (local.scope) {
          'workspace' => tr('工作区', 'Workspace'),
          'external' => context.tr('外部路径', 'External'),
          _ => tr('全局', 'Global'),
        },
        componentBadges: local.componentBadges,
        localPlugin: local,
      );
    }
    for (final cli in market.cliInstalled) {
      final key = cli.name.toLowerCase();
      final existing = byId[key];
      if (existing != null) {
        byId[key] = _MergedInstalledPlugin(
          id: existing.id,
          displayName: existing.displayName,
          description: existing.description,
          version: cli.version.isNotEmpty ? cli.version : existing.version,
          dirPath: existing.dirPath.isNotEmpty ? existing.dirPath : cli.path,
          enabled: cli.enabled,
          scopeLabel: cli.source.isNotEmpty
              ? cli.sourceLabel
              : existing.scopeLabel,
          componentBadges: cli.componentBadges.isNotEmpty
              ? cli.componentBadges
              : existing.componentBadges,
          localPlugin: existing.localPlugin,
          cliPlugin: cli,
        );
      } else {
        byId[key] = _MergedInstalledPlugin(
          id: cli.name,
          displayName: cli.name,
          description: '',
          version: cli.version,
          dirPath: cli.path,
          enabled: cli.enabled,
          scopeLabel: cli.sourceLabel,
          componentBadges: cli.componentBadges,
          cliPlugin: cli,
        );
      }
    }
    final list = byId.values.toList()
      ..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(agyConfigProvider);
    final market = ref.watch(pluginMarketplaceProvider);
    final toolchain = ref.watch(runtimeToolchainProvider);
    final dsh = DshColors.of(context);
    if (!_rawSynced && config.loaded) {
      _syncRaw(config);
    }

    final installed = _buildMergedInstalled(config, market);

    return AppPage.list(
      title: tr('Plugins 插件管理', 'Plugins'),
      subtitle: Text(
        context.tr('Google Antigravity 官方插件商店、GitHub 直装、凭据配置与启停管理', 'Official marketplace, GitHub installs, credentials & toggles'),
      ),
      actions: [
        GlassIconButton(
          key: const ValueKey('plugins-open-hub-btn'),
          icon: AppIcons.webConsole,
          tooltip: context.tr('在官方本地网页版管理插件与 OAuth', 'Manage plugins & OAuth in local web Hub'),
          onPressed: () async {
            final opened = await openLocalHubWebUiFlow(
              context,
              ref,
              title: context.tr('官方本地网页版 · 插件管理', 'Local Web Hub · Plugins'),
              bannerHint:
                  context.tr('可在此直接使用 Antigravity 官方页面完成插件 OAuth 连接、账号切换或重连，关闭返回后将自动同步到本地清单', 'Complete plugin OAuth, account switching, or reconnection in the official web Hub. Syncs automatically on return.'),
            );
            if (opened && context.mounted) {
              _syncRaw(ref.read(agyConfigProvider));
            }
          },
        ),
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('刷新商店与已安装插件', 'Refresh marketplace & installed plugins'),
          onPressed: () async {
            await ref
                .read(pluginMarketplaceProvider.notifier)
                .refreshAll(forceCatalog: true);
            if (!context.mounted) return;
            _syncRaw(ref.read(agyConfigProvider));
            showBriefNotice(context, context.tr('已刷新官方商店目录与本地插件', 'Refreshed catalog & local plugins'));
          },
        ),
        GlassIconButton(
          icon: AppIcons.add,
          tooltip: context.tr('新建本地插件模板', 'New Local Plugin Template'),
          onPressed: () => unawaited(_showCreatePluginSheet()),
        ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: SegmentedPill<int>(
            selected: _tab,
            onChanged: (v) {
              setState(() => _tab = v);
              if (v == 1) {
                unawaited(
                  ref
                      .read(pluginMarketplaceProvider.notifier)
                      .refreshInstalledFromCli(),
                );
              } else if (v == 2) {
                _syncRaw(ref.read(agyConfigProvider));
              }
            },
            segments: [
              PillSegment(0, context.tr('插件商店', 'Marketplace')),
              PillSegment(1, context.tr('已安装 (${installed.length})', 'Installed (${installed.length})')),
              PillSegment(2, tr('自定义', 'Custom')),
            ],
          ),
        ),
        if (_tab == 0)
          const PluginMarketplaceDiscoverSection()
        else if (_tab == 1) ...[
          ListPageCard(
            children: [
              SettingsTile(
                key: const ValueKey('installed-plugins-runtime-deps-tile'),
                icon: AppIcons.tool,
                tint: 2,
                title: context.tr('插件基础运行库', 'Plugin Runtime Dependencies'),
                subtitle: toolchain.isLinuxContainer
                    ? context.tr('curl · git · jq · python3 · node（解锁脚本与本地 stdio MCP）', 'curl · git · jq · python3 · node (scripts & stdio MCP)')
                    : context.tr('当前为原生 Bionic，切换至 Appine Debian 13 后可一键安装', 'Native Bionic — switch to Appine Debian 13 to install'),
                value: Text(
                  toolchain.probing && !toolchain.probed
                      ? context.tr('检测中', 'Checking')
                      : (toolchain.hasFullBundle
                            ? context.tr('已齐备', 'Ready')
                            : context.tr('${toolchain.installedCoreCount}/5 已装', '${toolchain.installedCoreCount}/5 installed')),
                ),
                onTap: () =>
                    unawaited(showPluginRuntimeDepsSheet(context, ref)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (installed.isEmpty)
            EmptyView(
              icon: AppIcons.artifacts,
              title: context.tr('尚未安装任何插件', 'No Plugins Installed'),
              message:
                  context.tr('可前往「插件商店」一键挑选 Google 官方或合作伙伴插件，或通过「自定义」粘贴 GitHub 链接安装，也可创建本地插件模板。', 'Browse the Marketplace, paste a GitHub URL in Custom, or create a local plugin template.'),
              actionLabel: context.tr('逛一逛官方插件商店', 'Browse Marketplace'),
              onAction: () => setState(() => _tab = 0),
            )
          else
            ListPageCard(
              title: context.tr('已安装插件 (${installed.length})', 'Installed Plugins (${installed.length})'),
              children: [
                for (final item in installed) ...[
                  () {
                    final catalogEntry = market.catalog
                        .cast<MarketplacePluginEntry?>()
                        .firstWhere(
                          (e) => e?.id.toLowerCase() == item.id.toLowerCase(),
                          orElse: () => null,
                        );
                    return ListPageRow(
                      key: ValueKey('installed-plugin-${item.id}'),
                      leadingWidth: 44,
                      leading: PluginBrandIcon(
                        pluginId: item.id,
                        displayName: item.displayName,
                        iconUrl: catalogEntry?.iconUrl ?? '',
                        localIconPath: resolveLocalPluginIconPath(item.dirPath),
                        shelf: catalogEntry?.shelf,
                        publisher:
                            catalogEntry?.publisher ??
                            MarketplacePublisher.community,
                        size: 36,
                        borderRadius: 10,
                      ),
                      title: item.displayName,
                      titleNote: [
                        item.scopeLabel,
                        if (item.version.isNotEmpty) 'v${item.version}',
                      ].join(' · '),
                      subtitle: [
                        if (item.description.isNotEmpty) item.description,
                        if (item.componentBadges.isNotEmpty)
                          item.componentBadges.join(' · ')
                        else if (item.dirPath.isNotEmpty)
                          item.dirPath,
                      ].join('\n'),
                      subtitleMaxLines: 2,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (item.dirPath.isNotEmpty)
                            IconButton(
                              key: ValueKey('installed-plugin-cred-${item.id}'),
                              icon: const Icon(AppIcons.apiKey, size: 17),
                              tooltip: context.tr('配置凭据 / OAuth', 'Credentials / OAuth'),
                              onPressed: () => unawaited(
                                showPluginCredentialsSheet(
                                  context,
                                  ref,
                                  pluginId: item.id,
                                  displayName: item.displayName,
                                  pluginDir: item.dirPath,
                                  iconUrl: catalogEntry?.iconUrl ?? '',
                                  localPlugin: item.localPlugin,
                                  mobileCompat: catalogEntry?.mobileCompat,
                                ),
                              ),
                            ),
                          if (market.busyIds.contains(item.id.toLowerCase()))
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 10),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          else
                            LiquidToggle(
                              value: item.enabled,
                              onChanged: (v) async {
                                final res = await ref
                                    .read(pluginMarketplaceProvider.notifier)
                                    .setPluginEnabled(
                                      item.id,
                                      v,
                                      localPlugin: item.localPlugin,
                                    );
                                if (!context.mounted) return;
                                if (res.needsCredentialSetup &&
                                    item.dirPath.isNotEmpty) {
                                  await showPluginCredentialsSheet(
                                    context,
                                    ref,
                                    pluginId: item.id,
                                    displayName: item.displayName,
                                    pluginDir: item.dirPath,
                                    iconUrl: catalogEntry?.iconUrl ?? '',
                                    localPlugin: item.localPlugin,
                                    mobileCompat: catalogEntry?.mobileCompat,
                                  );
                                } else if (!res.ok) {
                                  showBriefNotice(context, res.message);
                                }
                              },
                            ),
                        ],
                      ),
                      onTap: () {
                        final targetEntry =
                            catalogEntry ??
                            MarketplacePluginEntry(
                              id: item.id,
                              marketplace: item.cliPlugin?.source.isNotEmpty == true
                                  ? item.cliPlugin!.source
                                  : 'local',
                              displayName: item.displayName,
                              zhSubtitle: item.scopeLabel,
                              description: item.description,
                              publisher: MarketplacePublisher.community,
                              shelf: MarketplaceShelf.devTools,
                            );
                        unawaited(
                          showMarketplacePluginDetailSheet(
                            context,
                            ref,
                            entry: targetEntry,
                            localPlugin: item.localPlugin,
                            cliPlugin: item.cliPlugin,
                          ),
                        );
                      },
                      onLongPress: () => unawaited(
                        _confirmUninstall(
                          pluginId: item.id,
                          displayName: item.displayName,
                          dirPath: item.dirPath,
                          localPlugin: item.localPlugin,
                        ),
                      ),
                    );
                  }(),
                ],
              ],
            ),
        ] else ...[
          const PluginCustomInstallCard(),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              onPressed: () => unawaited(_showCreatePluginSheet()),
              icon: const Icon(AppIcons.add, size: 17),
              label: Text(context.tr('新建本地 Plugin 开发模板', 'New Local Plugin Template')),
            ),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: SegmentedPill<bool>(
              selected: _rawGlobal,
              onChanged: (v) {
                setState(() => _rawGlobal = v);
                _syncRaw(ref.read(agyConfigProvider));
              },
              segments: [
                PillSegment(true, context.tr('全局 plugins.json', 'Global plugins.json')),
                PillSegment(false, context.tr('工作区 plugins.json', 'Workspace plugins.json')),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _rawGlobal
                      ? config.globalPluginsJsonPath
                      : config.workspacePluginsJsonPath,
                  style: AppType.monoLabel(color: dsh.textTertiary),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _rawCtrl,
                  minLines: 8,
                  maxLines: 18,
                  style: AppType.mono(size: 12.5),
                  decoration: const InputDecoration(
                    hintText:
                        '{\n  "entries": [\n    { "path": "~/shared-plugins" }\n  ]\n}',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    final err = await ref
                        .read(agyConfigProvider.notifier)
                        .saveRawPluginsJson(
                          global: _rawGlobal,
                          raw: _rawCtrl.text,
                        );
                    if (!context.mounted) return;
                    showBriefNotice(context, err ?? context.tr('已保存 plugins.json', 'Saved plugins.json'));
                  },
                  icon: const Icon(AppIcons.done, size: 17),
                  label: Text(context.tr('校验并保存 plugins.json', 'Validate & Save plugins.json')),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _MergedInstalledPlugin {
  const _MergedInstalledPlugin({
    required this.id,
    required this.displayName,
    required this.description,
    required this.version,
    required this.dirPath,
    required this.enabled,
    required this.scopeLabel,
    required this.componentBadges,
    this.localPlugin,
    this.cliPlugin,
  });

  final String id;
  final String displayName;
  final String description;
  final String version;
  final String dirPath;
  final bool enabled;
  final String scopeLabel;
  final List<String> componentBadges;
  final AgyPluginItem? localPlugin;
  final CliInstalledPlugin? cliPlugin;
}

class _CustomAgentEditSheet extends ConsumerStatefulWidget {
  const _CustomAgentEditSheet({
    this.initial,
    required this.presets,
  });

  final AgyCustomAgentItem? initial;
  final List<({String name, String label, String desc, String body})> presets;

  @override
  ConsumerState<_CustomAgentEditSheet> createState() =>
      _CustomAgentEditSheetState();
}

class _CustomAgentEditSheetState extends ConsumerState<_CustomAgentEditSheet> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _descCtrl = TextEditingController(
    text: widget.initial?.description ?? '',
  );
  late final TextEditingController _bodyCtrl = TextEditingController(
    text: widget.initial?.body ??
        tr(
          '# Custom Agent\n\n你是一名专职子智能体，请按以下约束完成任务：\n- \n- ',
          '# Custom Agent\n\nYou are a focused subagent. Follow these guidelines:\n- \n- ',
        ),
  );
  late bool _global =
      widget.initial == null ? true : widget.initial!.scope == 'global';
  late bool _mainAgent = widget.initial?.mainAgent ?? true;
  late bool _subagent = widget.initial?.subagent ?? true;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.initial;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                initial == null ? context.tr('新建 Custom Agent', 'New Custom Agent') : context.tr('编辑 ${initial.name}', 'Edit ${initial.name}'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (initial == null) ...[
                      SegmentedPill<bool>(
                        selected: _global,
                        onChanged: (v) => setState(() => _global = v),
                        segments: [
                          PillSegment(true, context.tr('全局 (~/.gemini/config/agents)', 'Global (~/.gemini/config/agents)')),
                          PillSegment(false, context.tr('工作区 (.agents/agents)', 'Workspace (.agents/agents)')),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final preset in widget.presets)
                            ChoiceChip(
                              label: Text(context.tr('模板：${preset.label}', 'Template: ${preset.label}')),
                              selected: _nameCtrl.text == preset.name,
                              onSelected: (_) {
                                setState(() {
                                  _nameCtrl.text = preset.name;
                                  _descCtrl.text = preset.desc;
                                  _bodyCtrl.text = preset.body;
                                });
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: _nameCtrl,
                      enabled: initial == null,
                      style: AppType.mono(size: 13.5),
                      decoration: InputDecoration(
                        labelText: context.tr('Agent 名称（英文/短横线）', 'Agent Name (slug)'),
                        hintText: context.tr('例如 code-reviewer 或 db-debugger', 'e.g. code-reviewer or db-debugger'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descCtrl,
                      decoration: InputDecoration(
                        labelText: context.tr('职责描述（路由与委派依据）', 'Description (used for routing)'),
                        hintText: context.tr('一句话说明何时应当调用该 Agent', 'One line on when to invoke this agent'),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('可作为主智能体启动 (mainAgent)', 'Usable as Main Agent (mainAgent)')),
                      subtitle: Text(context.tr('允许直接作为主会话角色或 agy --agent 启动', 'Can start directly as main chat or agy --agent')),
                      value: _mainAgent,
                      onChanged: (v) => setState(() => _mainAgent = v),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('可被委派为子智能体 (subagent)', 'Usable as Subagent (subagent)')),
                      subtitle: Text(context.tr('允许主 Agent 动态派发子任务给它', 'Main agent can delegate subtasks to it')),
                      value: _subagent,
                      onChanged: (v) => setState(() => _subagent = v),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _bodyCtrl,
                      minLines: 5,
                      maxLines: 12,
                      style: AppType.mono(size: 12.5),
                      decoration: InputDecoration(
                        labelText: context.tr('系统指令正文 (Markdown)', 'System Instructions (Markdown)'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () async {
                        if (_nameCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入 Agent 名称', 'Enter an agent name'));
                          return;
                        }
                        await ref
                            .read(agyConfigProvider.notifier)
                            .saveCustomAgent(
                              name: _nameCtrl.text,
                              description: _descCtrl.text,
                              body: _bodyCtrl.text,
                              mainAgent: _mainAgent,
                              subagent: _subagent,
                              global: _global,
                              existingFilePath: initial?.filePath,
                            );
                        if (!_mainAgent && initial != null) {
                          final curMain = ref
                              .read(settingsProvider)
                              .activeMainAgent;
                          if (curMain.isNotEmpty &&
                              curMain.toLowerCase() ==
                                  initial.name.toLowerCase() &&
                              context.mounted) {
                            await switchMainAgentFlow(context, ref, '');
                          }
                        }
                        if (context.mounted) Navigator.of(context).pop(true);
                      },
                      child: Text(initial == null ? context.tr('创建 agent.md', 'Create agent.md') : context.tr('保存修改', 'Save Changes')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditHookSheet extends ConsumerStatefulWidget {
  const _EditHookSheet({
    this.initial,
    required this.templates,
  });

  final AgyHookEntry? initial;
  final List<({
    String name,
    String label,
    String event,
    String matcher,
    String command,
  })> templates;

  @override
  ConsumerState<_EditHookSheet> createState() => _EditHookSheetState();
}

class _EditHookSheetState extends ConsumerState<_EditHookSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _matcherCtrl;
  late final TextEditingController _cmdCtrl;
  late final TextEditingController _timeoutCtrl;
  late bool _global;
  late String _event;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final firstRule = initial?.rules.firstOrNull;
    final firstHandler = firstRule?.handlers.firstOrNull;
    _nameCtrl = TextEditingController(text: initial?.name ?? '');
    _matcherCtrl = TextEditingController(
      text: firstRule?.matcher ?? 'run_command',
    );
    _cmdCtrl = TextEditingController(text: firstHandler?.command ?? '');
    _timeoutCtrl = TextEditingController(
      text: '${firstHandler?.timeout ?? 30}',
    );
    _global = initial == null ? true : initial.scope == 'global';
    _event = firstRule?.event ?? 'PreToolUse';
    _enabled = initial?.enabled ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _matcherCtrl.dispose();
    _cmdCtrl.dispose();
    _timeoutCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.initial;
    final isTool = AgyHookEntry.toolEvents.contains(_event);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                initial == null ? context.tr('新建 Lifecycle Hook', 'New Lifecycle Hook') : context.tr('编辑 ${initial.name}', 'Edit ${initial.name}'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (initial == null) ...[
                      SegmentedPill<bool>(
                        selected: _global,
                        onChanged: (v) => setState(() => _global = v),
                        segments: [
                          PillSegment(true, context.tr('全局 (~/.gemini/config)', 'Global (~/.gemini/config)')),
                          PillSegment(false, context.tr('工作区 (.agents)', 'Workspace (.agents)')),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tpl in widget.templates)
                            ChoiceChip(
                              label: Text(tpl.label),
                              selected: _nameCtrl.text == tpl.name,
                              onSelected: (_) {
                                setState(() {
                                  _nameCtrl.text = tpl.name;
                                  _event = tpl.event;
                                  _matcherCtrl.text = tpl.matcher;
                                  _cmdCtrl.text = tpl.command;
                                });
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: _nameCtrl,
                      enabled: initial == null,
                      style: AppType.mono(size: 13.5),
                      decoration: InputDecoration(
                        labelText: context.tr('Hook 名称（hooks.json 键名）', 'Hook Name (key in hooks.json)'),
                        hintText: context.tr('例如 lint-checker 或 safety-gate', 'e.g. lint-checker or safety-gate'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      context.tr('触发生命周期事件', 'Trigger Event'),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final ev in AgyHookEntry.allEvents)
                          ChoiceChip(
                            label: Text(ev),
                            selected: _event == ev,
                            onSelected: (_) => setState(() => _event = ev),
                          ),
                      ],
                    ),
                    if (isTool) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _matcherCtrl,
                        style: AppType.mono(size: 13.5),
                        decoration: InputDecoration(
                          labelText: context.tr('工具正则匹配器 (matcher)', 'Tool Matcher (regex)'),
                          hintText: context.tr('例如 * 或 run_command|write_file', 'e.g. * or run_command|write_file'),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _cmdCtrl,
                      minLines: 2,
                      maxLines: 5,
                      style: AppType.mono(size: 12.5),
                      decoration: InputDecoration(
                        labelText: context.tr('Shell 命令 (type: command)', 'Shell Command (type: command)'),
                        hintText: context.tr('通过 stdin 接收事件 JSON，stdout 输出结果 JSON', 'Reads event JSON from stdin, writes result JSON to stdout'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _timeoutCtrl,
                      keyboardType: TextInputType.number,
                      style: AppType.mono(size: 13.5),
                      decoration: InputDecoration(
                        labelText: context.tr('超时秒数 (默认 30)', 'Timeout seconds (default 30)'),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('启用此 Hook', 'Enable Hook')),
                      value: _enabled,
                      onChanged: (v) => setState(() => _enabled = v),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: () async {
                        if (_nameCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入 Hook 名称', 'Enter a hook name'));
                          return;
                        }
                        if (_cmdCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入执行命令', 'Enter a command'));
                          return;
                        }
                        final timeout =
                            int.tryParse(_timeoutCtrl.text.trim()) ?? 30;
                        await ref
                            .read(agyConfigProvider.notifier)
                            .upsertHookEntry(
                              name: _nameCtrl.text,
                              event: _event,
                              command: _cmdCtrl.text,
                              matcher: isTool ? _matcherCtrl.text : null,
                              timeout: timeout,
                              enabled: _enabled,
                              global: _global,
                            );
                        if (context.mounted) Navigator.of(context).pop(true);
                      },
                      child: Text(context.tr('写入 hooks.json', 'Save to hooks.json')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreatePluginSheet extends ConsumerStatefulWidget {
  const _CreatePluginSheet();

  @override
  ConsumerState<_CreatePluginSheet> createState() => _CreatePluginSheetState();
}

class _CreatePluginSheetState extends ConsumerState<_CreatePluginSheet> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _authorCtrl = TextEditingController();
  bool _global = true;
  bool _includeRules = true;
  bool _includeSkill = true;
  bool _includeHooks = false;
  bool _includeMcp = false;
  bool _includeAgent = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _authorCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(context.tr('创建本地 Plugin 模板', 'Create Local Plugin Template')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedPill<bool>(
                      selected: _global,
                      onChanged: (v) => setState(() => _global = v),
                      segments: [
                        PillSegment(true, context.tr('全局 (~/.gemini/config/plugins)', 'Global (~/.gemini/config/plugins)')),
                        PillSegment(false, context.tr('工作区 (.agents/plugins)', 'Workspace (.agents/plugins)')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _nameCtrl,
                      style: AppType.mono(size: 13.5),
                      decoration: InputDecoration(
                        labelText: context.tr('插件名称（目录名）', 'Plugin Name (folder)'),
                        hintText: context.tr('例如 team-dev-kit', 'e.g. team-dev-kit'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descCtrl,
                      decoration: InputDecoration(
                        labelText: context.tr('插件简介（可选）', 'Description (optional)'),
                        hintText: context.tr('打包团队通用规则、技能与钩子', 'Bundle team rules, skills & hooks'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _authorCtrl,
                      decoration: InputDecoration(
                        labelText: context.tr('作者（可选）', 'Author (optional)'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('包含 Rules (rules/AGENTS.md)', 'Include Rules (rules/AGENTS.md)')),
                      value: _includeRules,
                      onChanged: (v) => setState(() => _includeRules = v),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('包含示例 Skill (skills/*/SKILL.md)', 'Include Sample Skill (skills/*/SKILL.md)')),
                      value: _includeSkill,
                      onChanged: (v) => setState(() => _includeSkill = v),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('包含 Custom Agent (agents/*/agent.md)', 'Include Custom Agent (agents/*/agent.md)')),
                      value: _includeAgent,
                      onChanged: (v) => setState(() => _includeAgent = v),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('包含 Hooks (hooks.json)', 'Include Hooks (hooks.json)')),
                      value: _includeHooks,
                      onChanged: (v) => setState(() => _includeHooks = v),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('包含 MCP 配置 (mcp_config.json)', 'Include MCP Config (mcp_config.json)')),
                      value: _includeMcp,
                      onChanged: (v) => setState(() => _includeMcp = v),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: () async {
                        if (_nameCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入插件名称', 'Enter a plugin name'));
                          return;
                        }
                        await ref
                            .read(agyConfigProvider.notifier)
                            .createPluginScaffold(
                              name: _nameCtrl.text,
                              description: _descCtrl.text,
                              author: _authorCtrl.text,
                              global: _global,
                              includeRules: _includeRules,
                              includeSkill: _includeSkill,
                              includeHooks: _includeHooks,
                              includeMcp: _includeMcp,
                              includeAgent: _includeAgent,
                            );
                        if (context.mounted) Navigator.of(context).pop(true);
                      },
                      child: Text(context.tr('生成插件目录与 plugin.json', 'Create Plugin & plugin.json')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
