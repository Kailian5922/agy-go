// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/search_capsule.dart';
import '../engine/engine_screen.dart';
import '../features/activity_heatmap_page.dart';
import '../features/agy_customizations_pages.dart';
import '../features/agy_extensions_pages.dart';
import '../features/schedules_page.dart';
import '../pet/starling_pet.dart';
import '../phone/phone_control_screen.dart';
import '../remote/ssh_hosts_screen.dart';
import '../share/share_screen.dart';
import '../shell/page_frame.dart';
import '../system/keep_alive_screen.dart';
import '../terminal/terminal_screen.dart';
import '../theme/theme.dart';
import '../web/remote_control_sheet.dart';
import '../workspace/workspace_screen.dart';
import '../workspace/workspaces_ui.dart';
import 'settings_screen.dart';
import 'slim_mode_page.dart';

class _SettingSearchEntry {
  const _SettingSearchEntry({
    required this.title,
    required this.titleEn,
    required this.subtitle,
    required this.subtitleEn,
    required this.group,
    required this.groupEn,
    required this.icon,
    required this.keywords,
    required this.builder,
  });

  final String title;
  final String titleEn;
  final String subtitle;
  final String subtitleEn;
  final String group;
  final String groupEn;
  final IconData icon;
  final List<String> keywords;
  final WidgetBuilder builder;

  bool matches(String q) {
    if (q.isEmpty) return true;
    return title.toLowerCase().contains(q) ||
        titleEn.toLowerCase().contains(q) ||
        subtitle.toLowerCase().contains(q) ||
        subtitleEn.toLowerCase().contains(q) ||
        group.toLowerCase().contains(q) ||
        groupEn.toLowerCase().contains(q) ||
        keywords.any((k) => k.toLowerCase().contains(q));
  }
}

final _catalog = <_SettingSearchEntry>[
  _SettingSearchEntry(
    title: '官方网页版 (agy --hub / Remote Control)',
    titleEn: 'Web Console (agy --hub / Remote Control)',
    subtitle: '应用内打开本地/SSH agy --hub 官方网页版，或启用跨设备云端远程控制',
    subtitleEn: 'Open local/SSH agy --hub web UI in-app or enable cloud Remote Control',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.webConsole,
    keywords: [
      'web',
      'hub',
      '--hub',
      'localhost',
      'remote-control',
      'remote control',
      'antigravity.google.com',
      'chrome',
      'browser',
      'webview',
      '网页',
      tr('网页版', 'Web app'),
      tr('官方网页版', 'Official web app'),
      tr('远程控制', 'Remote control'),
      '隧道',
    ],
    builder: (_) => const RemoteControlPage(),
  ),
  _SettingSearchEntry(
    title: '认证与本机引擎（Appine / 原生 / PRoot 运行模式）',
    titleEn: 'Auth & Local Engine (Appine / Native / PRoot)',
    subtitle: '安装官方 agy、在 Appine Debian 13 / 原生 Android / PRoot Ubuntu 间切换、Google 登录或 API Key',
    subtitleEn: 'Install official agy, switch Appine Debian 13 / Native / PRoot, Google sign-in or API Key',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.engine,
    keywords: [
      'oauth',
      'api key',
      'gemini',
      'login',
      'appine',
      'debian',
      'debian 13',
      'trixie',
      'proot',
      'ubuntu',
      'linux',
      'bionic',
      '原生',
      '容器',
      '运行模式',
      '登录',
      '引擎',
      '安装',
      'agy',
    ],
    builder: (_) => const EngineScreen(),
  ),
  _SettingSearchEntry(
    title: tr('权限层级', 'Permission level'),
    titleEn: 'Permissions',
    subtitle: '严格确认 / 询问确认 / 沙箱放行 / 完全放行 与计划模式',
    subtitleEn: 'Strict / Ask / Sandbox / Full Auto & Plan mode',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.permissions,
    keywords: ['permission', 'approval', 'yolo', 'plan', 'sandbox', 'strict', '权限', '审批', '放行'],
    builder: (_) => const PermissionPage(),
  ),
  _SettingSearchEntry(
    title: tr('MCP 服务管理', 'MCP servers'),
    titleEn: 'MCP Servers',
    subtitle: '管理 settings.json 中的 Stdio / HTTP / SSE MCP 服务器',
    subtitleEn: 'Manage Stdio / HTTP / SSE MCP servers in settings.json',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.plugin,
    keywords: ['mcp', 'server', 'stdio', 'http', 'sse', '工具', '扩展'],
    builder: (_) => const McpServersPage(),
  ),
  _SettingSearchEntry(
    title: 'Skills 与记忆规则',
    titleEn: 'Skills & Rules',
    subtitle: '管理 SKILL.md 技能与全局 / 工作区 GEMINI.md',
    subtitleEn: 'Manage SKILL.md skills and global / workspace GEMINI.md rules',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.skill,
    keywords: ['skill', 'skills', 'memory', 'rules', 'gemini.md', '记忆', '技能', '规则'],
    builder: (_) => const SkillsAndRulesPage(),
  ),
  _SettingSearchEntry(
    title: tr('自定义 Agents', 'Custom Agents'),
    titleEn: 'Custom Agents',
    subtitle: '管理 ~/.gemini/config/agents 与 .agents/agents 中的 Custom Agents',
    subtitleEn: 'Manage Custom Agents in ~/.gemini/config/agents & .agents/agents',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.subagents,
    keywords: ['agent', 'agents', 'custom agent', 'subagent', 'mainagent', '智能体', '子智能体'],
    builder: (_) => const CustomAgentsPage(),
  ),
  _SettingSearchEntry(
    title: tr('生命周期 Hooks', 'Lifecycle hooks'),
    titleEn: 'Lifecycle Hooks',
    subtitle: '配置 hooks.json（PreToolUse / PostToolUse / SessionStart / Stop）',
    subtitleEn: 'Configure hooks.json (PreToolUse / PostToolUse / SessionStart / Stop)',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.workflow,
    keywords: ['hook', 'hooks', 'hooks.json', 'pretooluse', 'posttooluse', 'sessionstart', '钩子'],
    builder: (_) => const HooksPage(),
  ),
  _SettingSearchEntry(
    title: tr('Plugins 插件管理', 'Plugins'),
    titleEn: 'Plugins',
    subtitle: '扫描、创建并启停 Antigravity 插件与 plugins.json 外部路径',
    subtitleEn: 'Scan, create, and toggle Antigravity plugins & external paths in plugins.json',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.artifacts,
    keywords: ['plugin', 'plugins', 'plugin.json', 'plugins.json', '插件'],
    builder: (_) => const PluginsPage(),
  ),
  _SettingSearchEntry(
    title: '引擎参数与权限规则 (settings.json)',
    titleEn: 'Engine Settings (settings.json)',
    subtitle: '配置 allow / ask / deny 规则、队列插话行为与原始 JSON',
    subtitleEn: 'Configure allow / ask / deny rules, queue steering & raw JSON',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.configure,
    keywords: ['settings.json', 'config', 'allow', 'deny', 'ask', 'steer', 'queue', '参数'],
    builder: (_) => const AgyEngineParamsPage(),
  ),
  _SettingSearchEntry(
    title: '工作区管理',
    titleEn: 'Workspace Management',
    subtitle: '挂载本机目录、手机存储与分组',
    subtitleEn: 'Mount local folders, phone storage & groups',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.workspace,
    keywords: ['workspace', 'folder', 'storage', '目录', '挂载', '工作区'],
    builder: (_) => const WorkspacesPage(),
  ),
  _SettingSearchEntry(
    title: '手机存储挂载',
    titleEn: 'Phone Storage Mount',
    subtitle: '授权挂载 /storage/emulated/0 与 ~/手机存储',
    subtitleEn: 'Authorize mounting /storage/emulated/0 and ~/PhoneStorage',
    group: 'AI 与工作区',
    groupEn: 'AI & Workspace',
    icon: AppIcons.phoneStorage,
    keywords: ['storage', 'sdcard', 'emulated', '存储', '相册', '权限'],
    builder: (_) => const PhoneStoragePage(),
  ),
  _SettingSearchEntry(
    title: '工作区文件浏览',
    titleEn: 'Workspace Files',
    subtitle: '浏览、编辑或新建当前工作区文件',
    subtitleEn: 'Browse, edit, or create files in the current workspace',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.files,
    keywords: ['files', 'editor', '文件', '编辑'],
    builder: (_) => const WorkspaceScreen(),
  ),
  _SettingSearchEntry(
    title: '本机与 SSH 终端',
    titleEn: 'Local & SSH Terminal',
    subtitle: '在手机内直接运行 agy 命令或连接远程 PTY',
    subtitleEn: 'Run agy commands locally or connect to remote PTYs',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.terminal,
    keywords: ['terminal', 'shell', 'pty', 'bash', '终端', '命令行'],
    builder: (_) => const TerminalScreen(),
  ),
  _SettingSearchEntry(
    title: '定时自动化任务',
    titleEn: 'Scheduled Tasks',
    subtitle: '本地 AlarmManager 调度无头 agy -p 巡检、日报与定时脚本',
    subtitleEn: 'Schedule headless agy -p checks, digests & scripts via AlarmManager',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.scheduled,
    keywords: ['schedule', 'cron', 'timer', 'alarm', 'auto', '定时', '计划任务', '自动化'],
    builder: (_) => const SchedulesPage(),
  ),
  _SettingSearchEntry(
    title: '来过的日子（活跃热力图）',
    titleEn: 'Activity Heatmap',
    subtitle: '过去 52 周每日对话热力图、连续活跃天数与按日回溯',
    subtitleEn: '52-week daily chat heatmap, streaks & daily history',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.calendar,
    keywords: ['heatmap', 'activity', 'streak', 'calendar', 'stats', '热力图', '来过的日子', '活跃', '统计'],
    builder: (_) => const ActivityHeatmapPage(),
  ),
  _SettingSearchEntry(
    title: '手机操控（MCP）',
    titleEn: 'Phone Control (MCP)',
    subtitle: 'Shizuku 后台虚拟屏、无障碍双引擎操控与 SafetyGate 支付安全闸门',
    subtitleEn: 'Shizuku virtual display, Accessibility engine & SafetyGate payment guard',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.phoneControl,
    keywords: [
      'phone',
      'shizuku',
      'ruto',
      'virtual',
      'display',
      'accessibility',
      'safetygate',
      '虚拟屏',
      '后台',
      '无障碍',
      '操控',
      tr('手机', 'Phone'),
    ],
    builder: (_) => const PhoneControlScreen(),
  ),
  _SettingSearchEntry(
    title: '语音与朗读',
    titleEn: 'Voice & Read Aloud',
    subtitle: '系统语音听写输入与 TTS 回复朗读',
    subtitleEn: 'System voice dictation & TTS read-aloud',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.voice,
    keywords: ['voice', 'tts', 'stt', '语音', '朗读', '听写'],
    builder: (_) => const VoiceSettingsPage(),
  ),
  _SettingSearchEntry(
    title: '分享与对话回放',
    titleEn: 'Share & Replay',
    subtitle: '脱敏长图、Markdown 导出与步骤回放',
    subtitleEn: 'Redacted long screenshots, Markdown export & step replay',
    group: '能力',
    groupEn: 'Capabilities',
    icon: AppIcons.share,
    keywords: ['share', 'export', 'replay', '分享', '长图', '导出', '回放'],
    builder: (_) => const ShareScreen(),
  ),
  _SettingSearchEntry(
    title: '外观、液态玻璃与壁纸',
    titleEn: 'Appearance, Liquid Glass & Wallpaper',
    subtitle: '液态玻璃透镜折射、棱镜色散、浅色/深色主题、OKLCH 配色、隐藏状态栏与全局壁纸',
    subtitleEn: 'Liquid Glass refraction, dispersion, light/dark theme, OKLCH accents, status bar & wallpaper',
    group: '外观',
    groupEn: 'Appearance',
    icon: AppIcons.theme,
    keywords: [
      'theme',
      'dark',
      'light',
      'liquid',
      'glass',
      'refraction',
      'dispersion',
      'transparency',
      'opacity',
      'blur',
      'status bar',
      'wallpaper',
      '液态',
      '玻璃',
      '透明',
      '通透',
      '折射',
      '色散',
      '状态栏',
      '壁纸',
      '配色',
      '模糊',
      'icon',
      'launcher',
      '图标',
      '动态取色',
      '自定义主题色',
    ],
    builder: (_) => const AppearancePage(),
  ),
  _SettingSearchEntry(
    title: '精简模式',
    titleEn: 'Slim Mode',
    subtitle: '按需隐藏手机操控、极其喵、SSH、定时任务、终端或活跃热力图入口',
    subtitleEn: 'Hide Phone Control, Starling Pet, SSH, Schedules, Terminal or Heatmap entries',
    group: '通用',
    groupEn: 'General',
    icon: AppIcons.configure,
    keywords: ['slim', 'minimal', 'clean', 'hide', '精简', '极简', '隐藏'],
    builder: (_) => const SlimModePage(),
  ),
  _SettingSearchEntry(
    title: '极其喵',
    titleEn: 'Starling Pet',
    subtitle: '状态联动宠物与系统桌面悬浮球',
    subtitleEn: 'Status-reactive pixel pet & floating system overlay',
    group: '外观',
    groupEn: 'Appearance',
    icon: AppIcons.pet,
    keywords: ['pet', 'overlay', '桌宠', '悬浮球'],
    builder: (_) => const PetSettingsPage(),
  ),
  _SettingSearchEntry(
    title: '通知与胶囊提醒（实时活动）',
    titleEn: 'Notifications & Live Capsule',
    subtitle: '状态栏胶囊 / 灵动岛 / 流体云 / 超级岛、审批高优与完成通知',
    subtitleEn: 'Status bar live capsule, priority approval & completion alerts',
    group: '通用',
    groupEn: 'General',
    icon: AppIcons.notifications,
    keywords: [
      'notification',
      'alert',
      'live',
      'capsule',
      'island',
      '通知',
      '提醒',
      '后台',
      '胶囊',
      '实时活动',
      '灵动岛',
      '流体云',
      '超级岛',
    ],
    builder: (_) => const NotificationSettingsPage(),
  ),
  _SettingSearchEntry(
    title: '模型运行时保持屏幕常亮',
    titleEn: 'Keep Screen On While Running',
    subtitle: '停留在 App 页面且模型思考/执行期间不自动熄屏，结束后恢复正常',
    subtitleEn: 'Prevent screen sleep while the model is thinking or running in the foreground',
    group: '通用',
    groupEn: 'General',
    icon: AppIcons.tip,
    keywords: [
      'screen',
      'awake',
      'wakelock',
      'sleep',
      '常亮',
      '不熄屏',
      '息屏',
      '熄屏',
      '屏幕',
      '亮屏',
    ],
    builder: (_) => const KeepAliveScreen(),
  ),
  _SettingSearchEntry(
    title: '后台保活与更新',
    titleEn: 'Keep-Alive & Updates',
    subtitle: '国产 ROM 保活引导与忽略电池优化',
    subtitleEn: 'Background keep-alive guide & battery optimization',
    group: '通用',
    groupEn: 'General',
    icon: AppIcons.keepAlive,
    keywords: ['battery', 'keep alive', 'update', '保活', '电池', '更新'],
    builder: (_) => const KeepAliveScreen(),
  ),
  _SettingSearchEntry(
    title: '系统权限总览',
    titleEn: 'System Permissions',
    subtitle: '统一查看存储、无障碍、悬浮窗与省电策略授权状态',
    subtitleEn: 'Check storage, accessibility, overlay & battery permission status',
    group: '通用',
    groupEn: 'General',
    icon: AppIcons.systemAccess,
    keywords: ['system', 'access', '系统权限', '授权'],
    builder: (_) => SystemAccessPage(),
  ),
  _SettingSearchEntry(
    title: 'SSH 远程主机',
    titleEn: 'SSH Hosts',
    subtitle: '添加并连接远程 Linux / macOS 上的 agy acp',
    subtitleEn: 'Add and connect to agy acp on remote Linux / macOS hosts',
    group: tr('主机', 'Host'),
    groupEn: 'Hosts',
    icon: AppIcons.remoteHosts,
    keywords: ['ssh', 'remote', 'host', '远程', '服务器', '主机'],
    builder: (_) => const SshHostsScreen(),
  ),
  _SettingSearchEntry(
    title: '诊断与日志',
    titleEn: 'Diagnostics & Logs',
    subtitle: '查看并复制已自动脱敏的本机引擎日志',
    subtitleEn: 'View and copy auto-redacted local engine logs',
    group: '帮助与关于',
    groupEn: 'Help & About',
    icon: AppIcons.diagnostics,
    keywords: ['log', 'debug', 'diagnostics', '日志', '诊断'],
    builder: (_) => const DiagnosticsPage(),
  ),
  _SettingSearchEntry(
    title: '关于 AGY Go 与检查更新',
    titleEn: 'About AGY Go & Updates',
    subtitle: '版本号、开源协议与检查更新',
    subtitleEn: 'Version, open-source licenses & update check',
    group: '帮助与关于',
    groupEn: 'Help & About',
    icon: AppIcons.info,
    keywords: ['about', 'version', 'license', '关于', '版本', '更新'],
    builder: (_) => const AboutPage(),
  ),
];

/// Full-text search over all AGY Go settings & features, mirroring DSH Go's SettingsSearchPage.
class SettingsSearchPage extends StatefulWidget {
  const SettingsSearchPage({super.key});

  @override
  State<SettingsSearchPage> createState() => _SettingsSearchPageState();
}

class _SettingsSearchPageState extends State<SettingsSearchPage> {
  final _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final hits = _catalog.where((e) => e.matches(q)).toList();

    return AppPage.list(
      title: context.tr('搜索设置', 'Search Settings'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: SearchCapsule(
            controller: _ctrl,
            hint: context.tr(
              '搜索权限、MCP、壁纸、状态栏、SSH…',
              'Search permissions, MCP, wallpaper, status bar, SSH…',
            ),
            autofocus: true,
            onChanged: (v) => setState(() => _query = v),
            onClear: () {
              _ctrl.clear();
              setState(() => _query = '');
            },
          ),
        ),
        if (hits.isEmpty)
          EmptyView(
            icon: AppIcons.noResults,
            title: context.tr('没有匹配的设置项', 'No Matching Settings'),
            message: context.tr(
              '试试搜索「审批」「状态栏」「壁纸」「MCP」「Skills」或「存储」。',
              'Try searching "approval", "status bar", "wallpaper", "MCP", "Skills", or "storage".',
            ),
          )
        else
          ListPageCard(
            title: q.isEmpty
                ? context.tr(
                    '全部设置与能力 (${hits.length})',
                    'All Settings & Features (${hits.length})',
                  )
                : context.tr(
                    '匹配结果 (${hits.length})',
                    'Matches (${hits.length})',
                  ),
            children: [
              for (final entry in hits)
                ListPageRow(
                  icon: entry.icon,
                  title: context.tr(entry.title, entry.titleEn),
                  titleNote: context.tr(entry.group, entry.groupEn),
                  subtitle: context.tr(entry.subtitle, entry.subtitleEn),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: entry.builder),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
