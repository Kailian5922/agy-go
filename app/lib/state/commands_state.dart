// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.
// Tailored natively for Google Antigravity CLI (`agy` / `agy acp`) commands & skills.

import '../l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/theme/app_icons.dart';
import 'agy_config_state.dart';
import 'chat_state.dart';

enum SlashCommandKind {
  /// Executed directly by AGY Go UI (opens native sheet/page or calls ACP RPC).
  app,

  /// Native Antigravity CLI (`agy`) command sent in the conversation prompt.
  agy,

  /// Discovered Agent Skill (`SKILL.md`); inserted as `/skill-name ` for prompting.
  skill,
}

class SlashCommand {
  SlashCommand({
    required this.name,
    required this.label,
    required this.description,
    required this.icon,
    this.aliases = const [],
    this.hint,
    this.kind = SlashCommandKind.app,
  });

  final String name;
  final String label;
  final String description;
  final IconData icon;
  final List<String> aliases;

  /// Non-null when the command accepts arguments (shows `PaletteHint` after space).
  final String? hint;
  final SlashCommandKind kind;

  bool get takesInput => hint != null;
}

/// Complete AGY Go + Antigravity CLI (`agy`) slash command catalog.
List<SlashCommand> builtInAgySlashCommands = <SlashCommand>[
  // ── Core App & Control Panels ───────────────────────────────────────────────
  SlashCommand(
    name: 'new',
    label: tr('新对话', 'New chat'),
    aliases: ['clear', '新对话', '清空'],
    description: tr('清空当前界面并开始全新对话', 'Clear the screen and start a fresh chat'),
    icon: AppIcons.newChat,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'permissions',
    label: tr('审批与权限', 'Approvals & permissions'),
    aliases: ['permission', 'perm', '权限', '审批'],
    description: tr('切换执行模式（标准/自动改写/计划/YOLO）与工具权限规则', 'Switch execution mode (Standard / Auto-edit / Plan / YOLO) and tool permission rules'),
    icon: AppIcons.permissions,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'mode',
    label: tr('执行模式', 'Execution mode'),
    aliases: ['模式'],
    description: tr('快速切换 default / accept-edits / auto / plan', 'Quick switch: default / accept-edits / auto / plan'),
    icon: AppIcons.modes,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'model',
    label: tr('切换模型', 'Switch model'),
    aliases: ['模型'],
    description: tr('选择当前会话模型与认证通道', 'Choose this session\'s model and auth channel'),
    icon: AppIcons.providers,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'effort',
    label: tr('思考深度', 'Thinking depth'),
    aliases: ['thinking', '思考'],
    description: tr('切换模型推理力度（Low / Medium / High / Extra / Max）', 'Switch reasoning effort (Low / Medium / High / Extra / Max)'),
    icon: AppIcons.askAi,
    kind: SlashCommandKind.app,
  ),
  // ── Native Antigravity CLI (`agy`) Agent Workflows ──────────────────────────
  SlashCommand(
    name: 'plan',
    label: tr('计划模式', 'Plan mode'),
    aliases: ['计划', '规划'],
    description: tr('先调研代码并输出可审核的实施方案，再动手修改', 'Research the code and produce a reviewable plan before making changes'),
    hint: tr('[任务说明，留空则直接切换为计划模式]', '[Task description; leave empty to just switch to plan mode]'),
    icon: AppIcons.goal,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'compact',
    label: tr('压缩上下文', 'Compact context'),
    aliases: ['压缩'],
    description: tr('总结当前对话释放上下文窗口，可附带后续指令', 'Summarize the chat to free the context window; follow-up instructions optional'),
    hint: tr('[可选：压缩后继续执行的说明]', '[Optional: instructions to continue after compacting]'),
    icon: AppIcons.compact,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'goal',
    label: tr('目标闭环', 'Goal loop'),
    aliases: ['目标'],
    description: tr('自主持续推进直到验收通过（agy 原生 /goal）', 'Work autonomously until acceptance passes (agy native /goal)'),
    hint: tr('<明确目标与验收标准>', '<clear goal and acceptance criteria>'),
    icon: AppIcons.goal,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'grill-me',
    label: tr('设计访谈', 'Design interview'),
    aliases: ['grill', '访谈'],
    description: tr('开工前逐题提问澄清需求，每题附推荐选项', 'Ask clarifying questions one by one before starting, each with a recommended option'),
    hint: tr('[想一起推敲的方案或任务]', '[Plan or task to think through together]'),
    icon: AppIcons.chat,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'boost',
    label: tr('深度推理', 'Deep reasoning'),
    aliases: ['深度'],
    description: tr('按需开启多步深度推理循环（agy 原生 /boost）', 'Enable a multi-step deep-reasoning loop on demand (agy native /boost)'),
    hint: tr('<需要深入攻克的难题>', '<hard problem to dig into>'),
    icon: AppIcons.edgeGlow,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'btw',
    label: tr('旁路提问', 'Side question'),
    aliases: ['顺便问'],
    description: tr('不打断主线上下文，顺便问一个旁路问题', 'Ask a side question without interrupting the main context'),
    hint: tr('<简短问题>', '<short question>'),
    icon: AppIcons.tip,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'learn',
    label: tr('沉淀规则', 'Save rules'),
    aliases: ['学习', '规则'],
    description: tr('将本轮纠错整理为持久的 GEMINI.md 规则或 Skill 草案', 'Turn this turn\'s corrections into persistent GEMINI.md rules or a Skill draft'),
    hint: tr('[可选：要记住的习惯或约束]', '[Optional: habit or constraint to remember]'),
    icon: AppIcons.bookmark,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'swarm',
    label: tr('多智能体蜂群', 'Multi-agent swarm'),
    aliases: ['蜂群'],
    description: tr('启动多名协同 Worker 与验证者并行攻坚（agy 原生 /swarm）', 'Launch several cooperating workers and verifiers in parallel (agy native /swarm)'),
    hint: tr('<并行拆解的任务>', '<task to split in parallel>'),
    icon: AppIcons.subagents,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'teamwork',
    label: tr('智能体团队', 'Agent team'),
    aliases: ['团队'],
    description: tr('长周期多智能体协作编排（agy 原生 /teamwork）', 'Long-running multi-agent orchestration (agy native /teamwork)'),
    hint: tr('<复杂项目目标>', '<complex project goal>'),
    icon: AppIcons.team,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'schedule',
    label: tr('定时任务', 'Scheduled tasks'),
    aliases: ['定时'],
    description: tr('设定单次或周期 Cron 唤醒指令（agy 原生 /schedule）', 'Set a one-off or recurring cron wake-up prompt (agy native /schedule)'),
    hint: tr('<时间/cron> <任务内容>', '<time/cron> <task>'),
    icon: AppIcons.automation,
    kind: SlashCommandKind.agy,
  ),
  SlashCommand(
    name: 'antigravity-guide',
    label: tr('官方指南问答', 'Official guide Q&A'),
    aliases: ['guide', 'help', '帮助'],
    description: tr('向 Antigravity 官方文档查询用法与配置', 'Look up usage and config in the official Antigravity docs'),
    hint: tr('[想查的 agy 用法或配置]', '[agy usage or config to look up]'),
    icon: AppIcons.info,
    kind: SlashCommandKind.agy,
  ),
  // ── Workspace, Diff, Usage & Extension Panels ───────────────────────────────
  SlashCommand(
    name: 'workspace',
    label: tr('切换工作区', 'Switch workspace'),
    aliases: ['工作区'],
    description: tr('切换或挂载本机目录与手机存储', 'Switch or mount local folders and phone storage'),
    icon: AppIcons.workspace,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'add-dir',
    label: tr('挂载额外目录', 'Mount extra folder'),
    aliases: ['挂载'],
    description: tr('选择额外目录（如 Download）作为本会话的 additionalDirectories', 'Pick an extra folder (e.g. Download) as this session\'s additionalDirectories'),
    icon: AppIcons.newFolder,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'diff',
    label: tr('查看变更 Diff', 'View diff'),
    aliases: ['变更'],
    description: tr('全屏查看当前对话产生的所有文件修改对比', 'Full-screen diff of all file changes made in this chat'),
    icon: AppIcons.code,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'context',
    label: tr('上下文与用量', 'Context & usage'),
    aliases: ['usage', 'quota', '用量', '上下文'],
    description: tr('查看 Token 占用进度条与费用，支持一键压缩', 'View token usage bar and cost; one-tap compact'),
    icon: AppIcons.diagnostics,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'resume',
    label: tr('切换历史对话', 'Switch past chat'),
    aliases: ['switch', '搜索', '切换'],
    description: tr('搜索并跳转到历史会话', 'Search and jump to a past session'),
    icon: AppIcons.search,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'files',
    label: tr('工作区文件', 'Workspace files'),
    aliases: ['文件'],
    description: tr('浏览、编辑或新建工作区文件', 'Browse, edit or create workspace files'),
    icon: AppIcons.files,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'terminal',
    label: tr('打开终端', 'Open terminal'),
    aliases: ['终端'],
    description: tr('启动本机 Shell 或 SSH 交互终端', 'Start a local shell or SSH interactive terminal'),
    icon: AppIcons.terminal,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'mcp',
    label: tr('MCP 服务管理', 'MCP servers'),
    aliases: ['mcp服务'],
    description: tr('管理 settings.json 中的 Stdio / HTTP MCP 服务器', 'Manage Stdio / HTTP MCP servers in settings.json'),
    icon: AppIcons.plugin,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'skills',
    label: tr('Skills 技能', 'Skills'),
    aliases: ['技能'],
    description: tr('查看、新建与重载 Agent Skills', 'View, create and reload Agent Skills'),
    icon: AppIcons.skill,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'agents',
    label: tr('自定义 Agents', 'Custom Agents'),
    aliases: ['agent', 'subagents', '智能体'],
    description: tr('管理 ~/.gemini/config/agents 与工作区 Custom Agents', 'Manage ~/.gemini/config/agents and workspace Custom Agents'),
    icon: AppIcons.subagents,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'hooks',
    label: tr('生命周期 Hooks', 'Lifecycle hooks'),
    aliases: ['hook', '钩子'],
    description: tr('查看、开关与编辑 hooks.json 生命周期钩子', 'View, toggle and edit hooks.json lifecycle hooks'),
    icon: AppIcons.workflow,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'plugins',
    label: tr('Plugins 插件管理', 'Plugins'),
    aliases: ['plugin', '插件'],
    description: tr('发现、创建与启停 Antigravity 插件包', 'Discover, create and enable/disable Antigravity plugin packs'),
    icon: AppIcons.artifacts,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'memory',
    label: tr('记忆与规则', 'Memory & rules'),
    aliases: ['rules', '记忆', '指令文件'],
    description: tr('查看或编辑全局与工作区 GEMINI.md', 'View or edit global and workspace GEMINI.md'),
    icon: AppIcons.document,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'copy',
    label: tr('复制上条回复', 'Copy last reply'),
    aliases: ['复制'],
    description: tr('直接复制最近一条 AI 回复到剪贴板', 'Copy the latest AI reply to the clipboard'),
    icon: AppIcons.copy,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'rename',
    label: tr('重命名对话', 'Rename chat'),
    aliases: ['重命名'],
    description: tr('修改当前对话在侧边栏显示的标题', 'Change the title shown for this chat in the sidebar'),
    hint: tr('[新标题，留空则弹窗输入]', '[New title; leave empty to enter it in a dialog]'),
    icon: AppIcons.rename,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'remote-control',
    label: tr('官方网页版', 'Official web app'),
    aliases: ['web', 'rc', '网页版', '远程控制'],
    description: tr('启动本机/SSH 远程隧道并通过应用内浏览器切换官方网页版', 'Start the local/SSH remote tunnel and switch to the official web app in the in-app browser'),
    icon: AppIcons.webConsole,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'phone',
    label: tr('手机操控', 'Phone Control'),
    aliases: ['手机'],
    description: tr('配置无障碍 MCP 服务与 SafetyGate 闸门', 'Configure the accessibility MCP service and SafetyGate'),
    icon: AppIcons.phoneControl,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'share',
    label: tr('分享与导出', 'Share & export'),
    aliases: ['export', '导出', '分享'],
    description: tr('生成脱敏分享长图、Markdown 或回放包', 'Generate a redacted share image, Markdown or replay pack'),
    icon: AppIcons.share,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'config',
    label: tr('引擎与设置', 'Engine & settings'),
    aliases: ['settings', '设置'],
    description: tr('打开 settings.json 参数编辑器与偏好设置', 'Open the settings.json editor and preferences'),
    icon: AppIcons.settings,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'features',
    label: tr('全部功能', 'All features'),
    aliases: ['功能'],
    description: tr('打开 AGY Go 全部功能中枢', 'Open the AGY Go all-features hub'),
    icon: AppIcons.allFeatures,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'logout',
    label: tr('退出账号', 'Sign out'),
    aliases: ['退出'],
    description: tr('调用 ACP logout 断开当前登录态', 'Call ACP logout to end the current login session'),
    icon: AppIcons.logout,
    kind: SlashCommandKind.app,
  ),
];

class SlashInput {
  const SlashInput(this.token, this.rest);

  final String token;
  final String? rest;

  bool get hasArgs => rest != null;
}

SlashInput? parseSlashInput(String text) {
  final trimmed = text.trimLeft();
  if (!trimmed.startsWith('/') && !trimmed.startsWith('／')) return null;
  final match = RegExp(r'\s').firstMatch(trimmed);
  if (match == null) return SlashInput(trimmed.substring(1), null);
  return SlashInput(trimmed.substring(1, match.start), trimmed.substring(match.start));
}

bool _isSubsequence(String needle, String haystack) {
  var i = 0;
  for (var j = 0; j < haystack.length && i < needle.length; j++) {
    if (haystack.codeUnitAt(j) == needle.codeUnitAt(i)) i++;
  }
  return i == needle.length;
}

List<SlashCommand> filterSlashCommands(List<SlashCommand> all, String token) {
  final q = token.trim().toLowerCase();
  if (q.isEmpty) return all;

  int? score(SlashCommand c) {
    final name = c.name.toLowerCase();
    final label = c.label.toLowerCase();
    final aliases = [for (final a in c.aliases) a.toLowerCase()];
    if (name.startsWith(q)) return 0;
    if (aliases.any((a) => a.startsWith(q)) || label.startsWith(q)) return 1;
    if (name.contains(q) ||
        label.contains(q) ||
        aliases.any((a) => a.contains(q))) {
      return 2;
    }
    if (_isSubsequence(q, name)) return 3;
    return null;
  }

  final scored = <(int, int, SlashCommand)>[
    for (final (i, c) in all.indexed)
      if (score(c) case final s?) (s, i, c),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return [for (final (_, _, c) in scored) c];
}

SlashCommand? resolveSlashCommand(List<SlashCommand> all, String token) {
  final q = token.trim().toLowerCase();
  if (q.isEmpty) return null;
  for (final c in all) {
    if (c.name.toLowerCase() == q ||
        c.label.toLowerCase() == q ||
        c.aliases.any((a) => a.toLowerCase() == q)) {
      return c;
    }
  }
  return null;
}

sealed class SlashPaletteContent {
  const SlashPaletteContent();

  static SlashPaletteContent? of(List<SlashCommand> commands, String text) {
    final input = parseSlashInput(text);
    if (input == null) return null;
    if (!input.hasArgs) {
      return SlashPaletteMatches(
        filterSlashCommands(commands, input.token),
        typed: input.token.isNotEmpty,
      );
    }
    if (input.rest!.trim().isNotEmpty || text.contains('\n')) return null;
    final cmd = resolveSlashCommand(commands, input.token);
    if (cmd != null && (cmd.hint?.isNotEmpty ?? false)) {
      return SlashPaletteHint(cmd);
    }
    return null;
  }
}

final class SlashPaletteMatches extends SlashPaletteContent {
  const SlashPaletteMatches(this.commands, {this.typed = false});
  final List<SlashCommand> commands;
  final bool typed;
}

final class SlashPaletteHint extends SlashPaletteContent {
  const SlashPaletteHint(this.command);
  final SlashCommand command;
}

/// Unified command catalog merging:
/// 1. Built-in AGY Go + official Antigravity CLI (`agy`) commands
/// 2. Live commands advertised by `agy acp` (`available_commands_update`)
/// 3. Discovered Agent Skills (`SKILL.md`)
final slashCommandsProvider = Provider<List<SlashCommand>>((ref) {
  final liveAcp = ref.watch(
    chatProvider.select((c) => c.transcript.availableCommands),
  );
  final skills = ref.watch(agyConfigProvider.select((c) => c.skills));

  final seen = <String>{for (final c in builtInAgySlashCommands) c.name};
  final merged = <SlashCommand>[...builtInAgySlashCommands];

  for (final acp in liveAcp) {
    final name = acp.name.trim();
    if (name.isEmpty || !seen.add(name)) continue;
    merged.add(
      SlashCommand(
        name: name,
        label: name,
        description: acp.description ?? tr('Antigravity 引擎动态指令', 'Antigravity engine commands'),
        hint: acp.inputHint,
        icon: AppIcons.command,
        kind: SlashCommandKind.agy,
      ),
    );
  }

  for (final s in skills) {
    if (!seen.add(s.name)) continue;
    merged.add(
      SlashCommand(
        name: s.name,
        label: s.name,
        description: '${s.scope == 'workspace' ? tr('工作区技能', 'Workspace skill') : tr('全局技能', 'Global skill')} · ${s.description}',
        hint: tr('[附带说明，直接发送调用该 Skill]', '[Optional note; send directly to invoke this Skill]'),
        icon: AppIcons.skill,
        kind: SlashCommandKind.skill,
      ),
    );
  }

  return merged;
});
