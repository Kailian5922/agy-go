// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.
// Native Antigravity CLI (`agy`) extensions management: MCP servers, Skills, GEMINI.md rules, and settings.json.

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../state/agy_config_state.dart';
import '../../state/phone_state.dart';
import '../../state/settings_state.dart';
import '../chat/diff_and_output_page.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/settings_widgets.dart';
import '../common/status_chip.dart';
import '../phone/phone_control_screen.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import '../workspace/workspaces_ui.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 1. MCP Servers Management Page (/mcp)
// ─────────────────────────────────────────────────────────────────────────────

class McpServersPage extends ConsumerWidget {
  const McpServersPage({super.key});

  Future<void> _showEditSheet(
    BuildContext context,
    WidgetRef ref, {
    AgyMcpServerEntry? initial,
  }) async {
    final saved = await showAppSheet<AgyMcpServerEntry>(
      context,
      isScrollControlled: true,
      builder: (_) => _McpServerEditSheet(initial: initial),
    );
    if (saved != null) {
      await ref.read(agyConfigProvider.notifier).upsertMcpServer(saved);
      if (context.mounted) {
        showBriefNotice(
          context,
          context.tr('已保存 MCP「${saved.name}」，新建对话后自动注入', 'Saved MCP "${saved.name}". Active in new chats'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(agyConfigProvider);
    final phone = ref.watch(phoneControlProvider);

    return AppPage.list(
      title: context.tr('MCP 服务管理', 'MCP Servers'),
      subtitle: Text(
        context.tr(
          '配置 ~/.gemini/config/mcp_config.json 中的 MCP 扩展',
          'Configure MCP extensions in ~/.gemini/config/mcp_config.json',
        ),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('重新读取', 'Reload'),
          onPressed: () =>
              unawaited(ref.read(agyConfigProvider.notifier).refresh()),
        ),
        GlassIconButton(
          icon: AppIcons.add,
          tooltip: context.tr('添加 MCP', 'Add MCP'),
          onPressed: () => unawaited(_showEditSheet(context, ref)),
        ),
      ],
      children: [
        SettingsSection(
          title: context.tr('内置本机服务', 'Built-in Local Service'),
          children: [
            SettingsTile(
              icon: AppIcons.phoneControl,
              tint: 3,
              title: context.tr('phone（手机操控 MCP）', 'phone (Phone Control MCP)'),
              subtitle: phone.isMcpReady
                  ? (phone.mcpUrl ?? context.tr('已就绪', 'Ready'))
                  : context.tr(
                      '启用无障碍后自动向本机 agy 注入手机操控工具',
                      'Auto-injects phone control tools after enabling accessibility',
                    ),
              value: StatusChip(
                tone: phone.isMcpReady
                    ? StatusTone.ok
                    : phone.enabled
                    ? StatusTone.warn
                    : StatusTone.idle,
                label: phone.isMcpReady
                    ? context.tr('已注入', 'Active')
                    : phone.enabled
                    ? context.tr('待无障碍', 'Needs A11y')
                    : context.tr('未开启', 'Off'),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PhoneControlScreen(),
                ),
              ),
            ),
          ],
        ),
        if (config.mcpServers.isEmpty)
          EmptyView(
            icon: AppIcons.plugin,
            title: context.tr('还没有自定义 MCP 服务器', 'No custom MCP servers yet'),
            message: context.tr(
              '可添加 HTTP / SSE / Stdio MCP 服务器，保存后同步写入 Antigravity CLI 配置并在新会话中自动加载。',
              'Add HTTP, SSE, or Stdio MCP servers. Saved directly to Antigravity CLI config and loaded in new chats.',
            ),
            actionLabel: context.tr('添加 MCP 服务器', 'Add MCP Server'),
            onAction: () => unawaited(_showEditSheet(context, ref)),
          )
        else
          ListPageCard(
            title: context.tr(
              '用户配置 (${config.mcpServers.length})',
              'User Config (${config.mcpServers.length})',
            ),
            children: [
              for (final entry in config.mcpServers)
                ListPageRow(
                  icon: entry.isRemote ? AppIcons.web : AppIcons.terminal,
                  title: entry.name,
                  titleNote: entry.transport.toUpperCase(),
                  subtitle: entry.isRemote
                      ? entry.url
                      : '${entry.command} ${entry.args.join(' ')}'.trim(),
                  trailing: LiquidToggle(
                    value: entry.enabled,
                    onChanged: (v) => unawaited(
                      ref
                          .read(agyConfigProvider.notifier)
                          .upsertMcpServer(entry.copyWith(enabled: v)),
                    ),
                  ),
                  onTap: () =>
                      unawaited(_showEditSheet(context, ref, initial: entry)),
                  onLongPress: () async {
                    final ok = await showAppDialog<bool>(
                      context: context,
                      builder: (d) => AlertDialog(
                        title: Text(d.tr('删除 MCP「${entry.name}」？', 'Delete MCP "${entry.name}"?')),
                        content: Text(d.tr('将从 settings.json 中移除此项配置。', 'This entry will be removed from settings.json.')),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(d).pop(false),
                            child: Text(d.tr('取消', 'Cancel')),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.of(d).pop(true),
                            child: Text(d.tr('删除', 'Delete')),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await ref
                          .read(agyConfigProvider.notifier)
                          .deleteMcpServer(entry.name);
                      if (context.mounted) {
                        showBriefNotice(context, context.tr('已删除 ${entry.name}', 'Deleted ${entry.name}'));
                      }
                    }
                  },
                ),
            ],
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. Skills & Memory Rules Page (/skills, /memory, /rules)
// ─────────────────────────────────────────────────────────────────────────────

class SkillsAndRulesPage extends ConsumerStatefulWidget {
  const SkillsAndRulesPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<SkillsAndRulesPage> createState() => _SkillsAndRulesPageState();
}

class _SkillsAndRulesPageState extends ConsumerState<SkillsAndRulesPage> {
  late int _tab = widget.initialTab;

  Future<void> _openCreateSkillSheet() async {
    final created = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      builder: (_) => const _CreateSkillSheet(),
    );
    if (created == true && mounted) {
      showBriefNotice(context, context.tr('已创建 Skill，输入 / 即可快速调用', 'Skill created. Type / to use it'));
    }
  }

  Future<void> _openMemoryEditor({
    required bool global,
    required String title,
    required String path,
    required String initialText,
  }) async {
    final saved = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (_) => _MemoryEditorSheet(
        title: title,
        path: path,
        initialText: initialText,
      ),
    );
    if (saved != null) {
      await ref
          .read(agyConfigProvider.notifier)
          .saveMemoryFile(global: global, content: saved);
      if (mounted) showBriefNotice(context, context.tr('已保存 $title', 'Saved $title'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(agyConfigProvider);

    return AppPage.list(
      title: context.tr('Skills 与记忆规则', 'Skills & Rules'),
      subtitle: Text(
        context.tr(
          '管理 Antigravity Agent Skills 与 GEMINI.md 长期记忆',
          'Manage Antigravity Agent Skills and GEMINI.md memory',
        ),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('重新扫描', 'Rescan'),
          onPressed: () =>
              unawaited(ref.read(agyConfigProvider.notifier).refresh()),
        ),
        if (_tab == 0)
          GlassIconButton(
            icon: AppIcons.add,
            tooltip: context.tr('新建 Skill', 'New Skill'),
            onPressed: () => unawaited(_openCreateSkillSheet()),
          ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: SegmentedPill<int>(
            selected: _tab,
            onChanged: (v) => setState(() => _tab = v),
            segments: [
              PillSegment(0, 'Skills (${config.skills.length})'),
              PillSegment(1, context.tr('记忆与规则 (GEMINI.md)', 'Memory (GEMINI.md)')),
            ],
          ),
        ),
        if (_tab == 0) ...[
          if (config.skills.isEmpty)
            EmptyView(
              icon: AppIcons.skill,
              title: context.tr('未发现已安装的 Skill', 'No installed skills found'),
              message: context.tr(
                '将 SKILL.md 放在 ~/.gemini/skills/<名称>/ 或工作区 .agents/skills/<名称>/ 下即可自动发现，并出现在聊天 / 面板中。',
                'Place SKILL.md in ~/.gemini/skills/<name>/ or workspace .agents/skills/<name>/ to discover it in the / menu.',
              ),
              actionLabel: context.tr('新建第一个 Skill', 'Create first Skill'),
              onAction: () => unawaited(_openCreateSkillSheet()),
            )
          else
            ListPageCard(
              title: context.tr('已扫描的 Agent Skills', 'Discovered Agent Skills'),
              children: [
                for (final skill in config.skills)
                  ListPageRow(
                    icon: AppIcons.skill,
                    title: '/${skill.name}',
                    titleNote: skill.scope == 'workspace'
                        ? context.tr('工作区', 'Workspace')
                        : context.tr('全局', 'Global'),
                    subtitle: skill.description,
                    subtitleMaxLines: 2,
                    onTap: () async {
                      String body = '';
                      try {
                        body = await File(skill.filePath).readAsString();
                      } catch (_) {
                        body = context.tr('无法读取 ${skill.filePath}', 'Cannot read ${skill.filePath}');
                      }
                      if (!context.mounted) return;
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => OutputViewerPage(
                            title: 'Skill: /${skill.name}',
                            subtitle: skill.filePath,
                            output: body,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
        ] else ...[
          SettingsSection(
            title: context.tr('全局记忆 (~/.gemini/GEMINI.md)', 'Global Memory (~/.gemini/GEMINI.md)'),
            footer: Text(
              context.tr(
                '全局规则对所有工作区与对话生效，适合写个人回复语言偏好、通用代码风格与安全红线。',
                'Applies to all workspaces and chats. Great for language preferences, code style, and safety rules.',
              ),
            ),
            children: [
              SettingsTile(
                icon: AppIcons.document,
                tint: 0,
                title: context.tr('编辑全局 GEMINI.md', 'Edit global GEMINI.md'),
                subtitle: config.globalMemoryText.trim().isEmpty
                    ? context.tr('尚未编写（点击创建）', 'Not created yet (tap to create)')
                    : context.tr(
                        context.tr(
                          '${config.globalMemoryText.trim().split('\n').length} 行 · 点击查看与修改',
                          '${config.globalMemoryText.trim().split('\n').length} lines · Tap to view & edit',
                        ),
                        '${config.globalMemoryText.trim().split('\n').length} lines · Tap to edit',
                      ),
                onTap: () => unawaited(
                  _openMemoryEditor(
                    global: true,
                    title: context.tr('全局 GEMINI.md', 'Global GEMINI.md'),
                    path: config.globalMemoryPath,
                    initialText: config.globalMemoryText,
                  ),
                ),
              ),
            ],
          ),
          SettingsSection(
            title: context.tr('当前工作区记忆 (<workspace>/GEMINI.md)', 'Workspace Memory (<workspace>/GEMINI.md)'),
            footer: Text(
              context.tr(
                '工作区规则仅在当前项目目录生效，适合记录构建命令、目录结构与项目架构约定。',
                'Applies only to the current project directory. Great for build commands, structure, and conventions.',
              ),
            ),
            children: [
              SettingsTile(
                icon: AppIcons.workspace,
                tint: 4,
                title: context.tr('编辑工作区 GEMINI.md', 'Edit workspace GEMINI.md'),
                subtitle: config.workspaceMemoryText.trim().isEmpty
                    ? context.tr('当前工作区尚未创建 GEMINI.md', 'No GEMINI.md in current workspace')
                    : context.tr(
                        context.tr(
                          '${config.workspaceMemoryText.trim().split('\n').length} 行 · ${config.workspaceMemoryPath}',
                          '${config.workspaceMemoryText.trim().split('\n').length} lines · ${config.workspaceMemoryPath}',
                        ),
                        '${config.workspaceMemoryText.trim().split('\n').length} lines · ${config.workspaceMemoryPath}',
                      ),
                onTap: () => unawaited(
                  _openMemoryEditor(
                    global: false,
                    title: context.tr('工作区 GEMINI.md', 'Workspace GEMINI.md'),
                    path: config.workspaceMemoryPath,
                    initialText: config.workspaceMemoryText,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. Antigravity Engine Parameters & settings.json Page (/config)
// ─────────────────────────────────────────────────────────────────────────────

class AgyEngineParamsPage extends ConsumerStatefulWidget {
  const AgyEngineParamsPage({super.key});

  @override
  ConsumerState<AgyEngineParamsPage> createState() =>
      _AgyEngineParamsPageState();
}

class _AgyEngineParamsPageState extends ConsumerState<AgyEngineParamsPage> {
  int _tab = 0;
  final _rawCtrl = TextEditingController();
  bool _rawSynced = false;

  static const _rulePresets = <(String, String, String, String)>[
    ('allow', 'command(git)', '放行只读/常规 git 命令', 'Allow read-only / common git commands'),
    ('allow', 'command(flutter test)', '放行 flutter test 测试', 'Allow flutter test'),
    ('ask', 'command(rm)', '删除命令总是先询问', 'Always ask before rm commands'),
    ('deny', 'write_file(.git/)', '禁止直接改写 .git/ 目录', 'Block direct edits to .git/'),
    ('deny', 'read_file(.env)', '禁止读取 .env 密钥文件', 'Block reading .env secrets'),
  ];

  @override
  void dispose() {
    _rawCtrl.dispose();
    super.dispose();
  }

  Future<void> _addRuleDialog(String listName, String label) async {
    final rule = await showTextPromptDialog(
      context,
      title: context.tr('添加 $label 规则', 'Add $label Rule'),
      caption: context.tr(
        '官方语法：action(target)，例如 command(git)、write_file(src/)、read_url(docs.flutter.dev)、mcp(github/*)',
        'Syntax: action(target), e.g. command(git), write_file(src/), read_url(docs.flutter.dev), mcp(github/*)',
      ),
      hint: 'command(git)',
      mono: true,
      confirmLabel: context.tr('添加', 'Add'),
    );
    if (rule == null || rule.trim().isEmpty) return;
    await ref
        .read(agyConfigProvider.notifier)
        .addPermissionRule(listName, rule.trim());
    if (mounted) {
      showBriefNotice(context, context.tr('已添加到 permissions.$listName', 'Added to permissions.$listName'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final config = ref.watch(agyConfigProvider);
    final dsh = DshColors.of(context);

    if (!_rawSynced && config.loaded) {
      _rawCtrl.text = config.rawSettingsJson;
      _rawSynced = true;
    }

    return AppPage.list(
      title: context.tr('引擎参数与规则', 'Engine Settings & Rules'),
      subtitle: Text(
        context.tr(
          '可视化配置或直接编辑 ~/.gemini/antigravity-cli/settings.json',
          'Visually configure or edit ~/.gemini/antigravity-cli/settings.json',
        ),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('重新读取', 'Reload'),
          onPressed: () async {
            await ref.read(agyConfigProvider.notifier).refresh();
            if (context.mounted) {
              _rawCtrl.text = ref.read(agyConfigProvider).rawSettingsJson;
              showBriefNotice(context, context.tr('已重新加载 settings.json', 'Reloaded settings.json'));
            }
          },
        ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: SegmentedPill<int>(
            selected: _tab,
            onChanged: (v) {
              setState(() => _tab = v);
              if (v == 1) {
                _rawCtrl.text = ref.read(agyConfigProvider).rawSettingsJson;
              }
            },
            segments: [
              PillSegment(0, context.tr('可视化与权限规则', 'Visual & Rules')),
              PillSegment(1, context.tr('原始 settings.json', 'Raw settings.json')),
            ],
          ),
        ),
        if (_tab == 0) ...[
          SettingsSection(
            title: context.tr('核心行为参数', 'Core Behavior'),
            children: [
              SettingsSegmentTile<AgyArtifactReviewPolicy>(
                icon: AppIcons.plan,
                tint: 0,
                title: context.tr('计划产物审核策略', 'Artifact review policy'),
                segments: [
                  PillSegment(AgyArtifactReviewPolicy.asksForReview, context.tr('等待审核', 'Ask')),
                  PillSegment(AgyArtifactReviewPolicy.alwaysProceed, context.tr('自动继续', 'Proceed')),
                ],
                selected: settings.artifactReviewPolicy,
                onChanged: (v) => unawaited(notifier.setArtifactReviewPolicy(v)),
              ),
              SettingsSegmentTile<AgyQueuedMessageBehavior>(
                icon: AppIcons.queued,
                tint: 4,
                title: context.tr('生成中再发消息的行为', 'Message while running'),
                segments: [
                  PillSegment(AgyQueuedMessageBehavior.queue, context.tr('排队等本轮完', 'Queue')),
                  PillSegment(AgyQueuedMessageBehavior.steer, context.tr('立即插话引导', 'Steer')),
                ],
                selected: settings.queuedBehavior,
                onChanged: (v) => unawaited(notifier.setQueuedBehavior(v)),
              ),
              SettingsSwitchTile(
                icon: AppIcons.folderOpen,
                tint: 5,
                title: context.tr('允许访问工作区外目录', 'Non-workspace access'),
                subtitle: context.tr(
                  '对应 allowNonWorkspaceAccess，支持读取已挂载手机存储与额外目录',
                  'Maps to allowNonWorkspaceAccess for mounted phone storage & extra dirs',
                ),
                value: settings.allowNonWorkspaceAccess,
                onChanged: (v) =>
                    unawaited(notifier.setAllowNonWorkspaceAccess(v)),
              ),
            ],
          ),
          _RuleSection(
            title: context.tr('自动放行 (permissions.allow)', 'Allow (permissions.allow)'),
            rules: config.permissionRules.allow,
            icon: AppIcons.allowed,
            iconColor: dsh.success,
            onAdd: () => unawaited(_addRuleDialog('allow', context.tr('allow 放行', 'allow'))),
            onRemove: (r) => unawaited(
              ref
                  .read(agyConfigProvider.notifier)
                  .removePermissionRule('allow', r),
            ),
          ),
          _RuleSection(
            title: context.tr('始终询问 (permissions.ask)', 'Ask (permissions.ask)'),
            rules: config.permissionRules.ask,
            icon: AppIcons.question,
            iconColor: dsh.warning,
            onAdd: () => unawaited(_addRuleDialog('ask', context.tr('ask 询问', 'ask'))),
            onRemove: (r) => unawaited(
              ref
                  .read(agyConfigProvider.notifier)
                  .removePermissionRule('ask', r),
            ),
          ),
          _RuleSection(
            title: context.tr('强制禁止 (permissions.deny)', 'Deny (permissions.deny)'),
            rules: config.permissionRules.deny,
            icon: AppIcons.blocked,
            iconColor: dsh.danger,
            onAdd: () => unawaited(_addRuleDialog('deny', context.tr('deny 禁止', 'deny'))),
            onRemove: (r) => unawaited(
              ref
                  .read(agyConfigProvider.notifier)
                  .removePermissionRule('deny', r),
            ),
          ),
          ListPageCard(
            title: context.tr('一键添加常用官方规则模板', 'Quick Rule Presets'),
            children: [
              for (final (bucket, rule, descZh, descEn) in _rulePresets)
                ListPageRow(
                  icon: AppIcons.addEntry,
                  title: rule,
                  titleNote: bucket,
                  subtitle: context.tr(descZh, descEn),
                  chevron: false,
                  onTap: () async {
                    await ref
                        .read(agyConfigProvider.notifier)
                        .addPermissionRule(bucket, rule);
                    if (context.mounted) {
                      showBriefNotice(context, context.tr('已添加 $bucket: $rule', 'Added $bucket: $rule'));
                    }
                  },
                ),
            ],
          ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              config.settingsPath,
              style: AppType.monoLabel(color: dsh.textTertiary),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GlassSurface(
              tier: GlassTier.card,
              borderRadius: AppShape.radiusLg,
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _rawCtrl,
                minLines: 14,
                maxLines: 28,
                style: AppType.monoSmall(
                  color: Theme.of(context).colorScheme.onSurface,
                ).copyWith(fontSize: 12.5, height: 1.5),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: FilledButton.icon(
              icon: const Icon(AppIcons.done, size: 18),
              label: Text(context.tr('校验并保存 settings.json', 'Validate & save settings.json')),
              onPressed: () async {
                final err = await ref
                    .read(agyConfigProvider.notifier)
                    .saveRawSettingsJson(_rawCtrl.text);
                if (!context.mounted) return;
                if (err != null) {
                  showBriefNotice(context, err);
                } else {
                  showBriefNotice(context, context.tr('settings.json 已校验保存', 'settings.json validated & saved'));
                }
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _RuleSection extends StatelessWidget {
  const _RuleSection({
    required this.title,
    required this.rules,
    required this.icon,
    required this.iconColor,
    required this.onAdd,
    required this.onRemove,
  });

  final String title;
  final List<String> rules;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    return ListPageCard(
      title: title,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      children: [
        for (final rule in rules)
          ListPageRow(
            icon: icon,
            iconColor: iconColor,
            title: rule,
            titleStyle: AppType.mono(size: 13.5),
            trailing: IconButton(
              icon: const Icon(AppIcons.delete, size: 18),
              tooltip: context.tr('移除规则', 'Remove rule'),
              onPressed: () => onRemove(rule),
            ),
            chevron: false,
          ),
        ListPageRow(
          icon: AppIcons.add,
          title: context.tr('添加规则', 'Add rule'),
          chevron: false,
          onTap: onAdd,
        ),
      ],
    );
  }
}

class _McpServerEditSheet extends StatefulWidget {
  const _McpServerEditSheet({this.initial});

  final AgyMcpServerEntry? initial;

  @override
  State<_McpServerEditSheet> createState() => _McpServerEditSheetState();
}

class _McpServerEditSheetState extends State<_McpServerEditSheet> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _cmdCtrl = TextEditingController(
    text: widget.initial?.command ?? '',
  );
  late final TextEditingController _argsCtrl = TextEditingController(
    text: widget.initial?.args.join(' ') ?? '',
  );
  late final TextEditingController _urlCtrl = TextEditingController(
    text: widget.initial?.url ?? '',
  );
  late String _transport = widget.initial?.transport ?? 'http';
  late bool _enabled = widget.initial?.enabled ?? true;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cmdCtrl.dispose();
    _argsCtrl.dispose();
    _urlCtrl.dispose();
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
              SheetHeader(
                widget.initial == null
                    ? context.tr('添加 MCP 服务器', 'Add MCP Server')
                    : context.tr('编辑 MCP 服务器', 'Edit MCP Server'),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _nameCtrl,
                      enabled: widget.initial == null,
                      decoration: InputDecoration(
                        labelText: context.tr('名称（唯一标识）', 'Name (unique ID)'),
                        hintText: context.tr('例如 github / filesystem / context7', 'e.g. github / filesystem / context7'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedPill<String>(
                      selected: _transport,
                      onChanged: (v) => setState(() => _transport = v),
                      segments: const [
                        PillSegment('http', 'HTTP'),
                        PillSegment('sse', 'SSE'),
                        PillSegment('stdio', 'Stdio'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_transport == 'stdio') ...[
                      TextField(
                        controller: _cmdCtrl,
                        style: AppType.mono(size: 13.5),
                        decoration: InputDecoration(
                          labelText: context.tr('启动命令', 'Command'),
                          hintText: context.tr('例如 npx 或 /usr/bin/python3', 'e.g. npx or /usr/bin/python3'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _argsCtrl,
                        style: AppType.mono(size: 13.5),
                        decoration: InputDecoration(
                          labelText: context.tr('参数（空格分隔）', 'Arguments (space-separated)'),
                          hintText: context.tr('例如 -y @modelcontextprotocol/server-github', 'e.g. -y @modelcontextprotocol/server-github'),
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: _urlCtrl,
                        style: AppType.mono(size: 13.5),
                        decoration: InputDecoration(
                          labelText: context.tr('服务器 URL', 'Server URL'),
                          hintText: 'https://example.com/mcp',
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr('启用此服务器', 'Enable this server')),
                      value: _enabled,
                      onChanged: (v) => setState(() => _enabled = v),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: () {
                        final name = _nameCtrl.text.trim();
                        if (name.isEmpty) {
                          showBriefNotice(context, context.tr('请输入服务器名称', 'Enter server name'));
                          return;
                        }
                        if (_transport == 'stdio' &&
                            _cmdCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入启动命令', 'Enter command'));
                          return;
                        }
                        if (_transport != 'stdio' &&
                            _urlCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入服务器 URL', 'Enter server URL'));
                          return;
                        }
                        Navigator.of(context).pop(
                          AgyMcpServerEntry(
                            name: name,
                            transport: _transport,
                            command: _cmdCtrl.text.trim(),
                            args: _argsCtrl.text
                                .trim()
                                .split(RegExp(r'\s+'))
                                .where((s) => s.isNotEmpty)
                                .toList(),
                            url: _urlCtrl.text.trim(),
                            headers: widget.initial?.headers ?? const {},
                            env: widget.initial?.env ?? const {},
                            enabled: _enabled,
                          ),
                        );
                      },
                      child: Text(context.tr('写入 settings.json', 'Save to settings.json')),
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

class _CreateSkillSheet extends ConsumerStatefulWidget {
  const _CreateSkillSheet();

  @override
  ConsumerState<_CreateSkillSheet> createState() => _CreateSkillSheetState();
}

class _CreateSkillSheetState extends ConsumerState<_CreateSkillSheet> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController(
    text: tr(
      '## 使用说明\n\n当用户调用本技能时，请按以下步骤执行：\n1. \n2. ',
      '## Usage\n\nWhen the user invokes this skill, follow these steps:\n1. \n2. ',
    ),
  );
  bool _global = true;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _bodyCtrl.dispose();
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
              SheetHeader(context.tr('新建 Agent Skill', 'New Agent Skill')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedPill<bool>(
                      selected: _global,
                      onChanged: (v) => setState(() => _global = v),
                      segments: [
                        PillSegment(true, context.tr('全局 (~/.gemini/skills)', 'Global (~/.gemini/skills)')),
                        PillSegment(false, context.tr('当前工作区 (.agents/skills)', 'Workspace (.agents/skills)')),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _nameCtrl,
                      style: AppType.mono(size: 13.5),
                      decoration: InputDecoration(
                        labelText: context.tr('Skill 名称（英文/短横线）', 'Skill name (kebab-case)'),
                        hintText: context.tr('例如 code-review 或 daily-brief', 'e.g. code-review or daily-brief'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _descCtrl,
                      decoration: InputDecoration(
                        labelText: context.tr('简要说明', 'Description'),
                        hintText: context.tr('一句话描述这个技能的用途与触发时机', 'Briefly describe what this skill does'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _bodyCtrl,
                      minLines: 4,
                      maxLines: 8,
                      style: AppType.mono(size: 12.5),
                      decoration: InputDecoration(
                        labelText: context.tr('SKILL.md 指令正文', 'SKILL.md body'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () async {
                        if (_nameCtrl.text.trim().isEmpty) {
                          showBriefNotice(context, context.tr('请输入 Skill 名称', 'Enter a skill name'));
                          return;
                        }
                        await ref.read(agyConfigProvider.notifier).createSkill(
                          name: _nameCtrl.text,
                          description: _descCtrl.text.isEmpty
                              ? context.tr('自定义 Antigravity 技能', 'Custom Antigravity skill')
                              : _descCtrl.text,
                          body: _bodyCtrl.text,
                          global: _global,
                        );
                        if (context.mounted) Navigator.of(context).pop(true);
                      },
                      child: Text(context.tr('创建并注册到 / 面板', 'Create & add to / menu')),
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

class _MemoryEditorSheet extends StatefulWidget {
  const _MemoryEditorSheet({
    required this.title,
    required this.path,
    required this.initialText,
  });

  final String title;
  final String path;
  final String initialText;

  @override
  State<_MemoryEditorSheet> createState() => _MemoryEditorSheetState();
}

class _MemoryEditorSheetState extends State<_MemoryEditorSheet> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _ctrl.dispose();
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
              SheetHeader(widget.title),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.path,
                      style: AppType.monoLabel(
                        color: DshColors.of(context).textTertiary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _ctrl,
                      minLines: 8,
                      maxLines: 16,
                      style: AppType.mono(size: 13),
                      decoration: InputDecoration(
                        hintText: context.tr(
                          '写入长期编码约定、项目规范或回答偏好（Markdown 格式）…',
                          'Write coding conventions, project rules, or response preferences (Markdown)…',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(_ctrl.text),
                      child: Text(context.tr('保存 GEMINI.md', 'Save GEMINI.md')),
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
