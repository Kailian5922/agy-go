import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../runtime/runtime_channel.dart';
import 'agy_config_state.dart';
import 'runtime_state.dart';
import 'settings_state.dart';

/// Official Google Antigravity plugin marketplace identifiers shared by the
/// Antigravity Desktop App and Antigravity CLI (`agy plugin install`).
const kOfficialMarketplace = 'antigravity-plugins-official';
const kPartnersMarketplace = 'antigravity-plugins-partners';
const kOfficialMarketplaceDocsUrl = 'https://antigravity.google/docs/marketplace/';

enum MarketplacePublisher {
  google,
  partner,
  community;

  String get label => switch (this) {
    MarketplacePublisher.google => 'Google 官方',
    MarketplacePublisher.partner => '合作伙伴',
    MarketplacePublisher.community => '社区 / 自定义',
  };

  String get badge => switch (this) {
    MarketplacePublisher.google => 'Google',
    MarketplacePublisher.partner => 'Partner',
    MarketplacePublisher.community => 'Community',
  };

  static MarketplacePublisher fromWire(String? raw, {String? marketplace}) {
    final s = (raw ?? '').trim().toLowerCase();
    if (s == 'google' || s == 'official') return MarketplacePublisher.google;
    if (s == 'partner' || s == 'partners') return MarketplacePublisher.partner;
    if (s == 'community') return MarketplacePublisher.community;
    if (marketplace == kOfficialMarketplace) return MarketplacePublisher.google;
    if (marketplace == kPartnersMarketplace) return MarketplacePublisher.partner;
    return MarketplacePublisher.community;
  }
}

enum MarketplaceShelf {
  buildWithGoogle,
  workspace,
  devTools,
  cloudHosting,
  productivity,
  designMedia,
  science,
  business;

  String get label => switch (this) {
    MarketplaceShelf.buildWithGoogle => 'Build with Google',
    MarketplaceShelf.workspace => 'Google Workspace',
    MarketplaceShelf.devTools => '开发工具',
    MarketplaceShelf.cloudHosting => '云与部署',
    MarketplaceShelf.productivity => '效率协作',
    MarketplaceShelf.designMedia => '设计创意',
    MarketplaceShelf.science => '科研计算',
    MarketplaceShelf.business => '商业与数据',
  };

  static MarketplaceShelf fromWire(String? raw, {String? marketplace}) {
    final s = (raw ?? '').trim().toLowerCase();
    return switch (s) {
      'buildwithgoogle' || 'build with google' || 'build-with-google' =>
        MarketplaceShelf.buildWithGoogle,
      'workspace' || 'google workspace' || 'google-workspace' =>
        MarketplaceShelf.workspace,
      'devtools' || 'dev tools' || 'developer tools' || 'developer-tools' =>
        MarketplaceShelf.devTools,
      'cloudhosting' ||
      'cloud & hosting' ||
      'cloud hosting & deployment' ||
      'cloud-hosting' => MarketplaceShelf.cloudHosting,
      'productivity' || 'productivity & project management' =>
        MarketplaceShelf.productivity,
      'designmedia' || 'design & media' || 'design, creative & media' =>
        MarketplaceShelf.designMedia,
      'science' => MarketplaceShelf.science,
      'business' => MarketplaceShelf.business,
      _ =>
        marketplace == kOfficialMarketplace
            ? MarketplaceShelf.buildWithGoogle
            : MarketplaceShelf.devTools,
    };
  }
}

enum PluginMobileCompat {
  /// Skills, rules, subagents, or keyless/token remote HTTPS MCP — works out of
  /// the box on Android CLI.
  full,

  /// Requires user-configured API key / variables (supported natively via the
  /// AGY Go credential setup dialog).
  apiKey,

  /// Remote HTTPS MCP requiring browser OAuth 2.0 sign-in (`/mcp` -> Authenticate).
  oauth,

  /// Includes desktop-only components (e.g., Chrome DevTools, Unity, 3D sidecar);
  /// bundled skills & rules still work on mobile.
  desktopNote;

  String get badge => switch (this) {
    PluginMobileCompat.full => '手机直用',
    PluginMobileCompat.apiKey => '需配密钥',
    PluginMobileCompat.oauth => '需 OAuth',
    PluginMobileCompat.desktopNote => '含桌面依赖',
  };

  String get detailHint => switch (this) {
    PluginMobileCompat.full =>
      '纯技能 / 规则 / 免密远程 MCP，安装后在手机端 AGY CLI 即可直接使用。',
    PluginMobileCompat.apiKey =>
      '安装后可在 AGY Go 内点击「配置凭据」填写 API Key 或服务地址，保存后立即启用。',
    PluginMobileCompat.oauth =>
      '远程 MCP 插件，安装后首次连接需在内置终端运行 /mcp 触发浏览器 OAuth 授权。',
    PluginMobileCompat.desktopNote =>
      '包含桌面端工具或侧边栏 Sidecar；在手机端仍可正常加载其 Skills 与 Rules 指导能力。',
  };

  static PluginMobileCompat fromWire(String? raw) => switch ((raw ?? '').trim()) {
    'apiKey' => PluginMobileCompat.apiKey,
    'oauth' => PluginMobileCompat.oauth,
    'desktopNote' => PluginMobileCompat.desktopNote,
    _ => PluginMobileCompat.full,
  };
}

class MarketplacePluginEntry {
  const MarketplacePluginEntry({
    required this.id,
    required this.marketplace,
    required this.displayName,
    required this.zhSubtitle,
    required this.description,
    required this.publisher,
    required this.shelf,
    this.mobileCompat = PluginMobileCompat.full,
    this.featured = false,
    this.docsUrl = '',
    this.repoUrl = '',
    this.fromLiveSync = false,
  });

  final String id;
  final String marketplace;
  final String displayName;
  final String zhSubtitle;
  final String description;
  final MarketplacePublisher publisher;
  final MarketplaceShelf shelf;
  final PluginMobileCompat mobileCompat;
  final bool featured;
  final String docsUrl;
  final String repoUrl;
  final bool fromLiveSync;

  String get installTarget => '$id@$marketplace';
  String get cliCommand => 'agy plugin install $installTarget';

  bool matchesQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return id.toLowerCase().contains(q) ||
        displayName.toLowerCase().contains(q) ||
        zhSubtitle.toLowerCase().contains(q) ||
        description.toLowerCase().contains(q) ||
        shelf.label.toLowerCase().contains(q) ||
        marketplace.toLowerCase().contains(q);
  }

  MarketplacePluginEntry copyWith({
    String? displayName,
    String? zhSubtitle,
    String? description,
    MarketplaceShelf? shelf,
    PluginMobileCompat? mobileCompat,
    bool? featured,
    String? docsUrl,
    String? repoUrl,
    bool? fromLiveSync,
  }) => MarketplacePluginEntry(
    id: id,
    marketplace: marketplace,
    displayName: displayName ?? this.displayName,
    zhSubtitle: zhSubtitle ?? this.zhSubtitle,
    description: description ?? this.description,
    publisher: publisher,
    shelf: shelf ?? this.shelf,
    mobileCompat: mobileCompat ?? this.mobileCompat,
    featured: featured ?? this.featured,
    docsUrl: docsUrl ?? this.docsUrl,
    repoUrl: repoUrl ?? this.repoUrl,
    fromLiveSync: fromLiveSync ?? this.fromLiveSync,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'marketplace': marketplace,
    'displayName': displayName,
    'zhSubtitle': zhSubtitle,
    'description': description,
    'publisher': publisher.name,
    'shelf': shelf.name,
    'mobileCompat': mobileCompat.name,
    'featured': featured,
    'docsUrl': docsUrl,
    'repoUrl': repoUrl,
    'fromLiveSync': fromLiveSync,
  };

  static MarketplacePluginEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String? ?? '').trim();
    if (id.isEmpty) return null;
    final marketplace = (raw['marketplace'] as String? ?? '').trim().isNotEmpty
        ? (raw['marketplace'] as String).trim()
        : kOfficialMarketplace;
    final displayName = (raw['displayName'] as String? ?? '').trim();
    return MarketplacePluginEntry(
      id: id,
      marketplace: marketplace,
      displayName: displayName.isNotEmpty ? displayName : _humanizeSlug(id),
      zhSubtitle: (raw['zhSubtitle'] as String? ?? '').trim(),
      description: (raw['description'] as String? ?? '').trim(),
      publisher: MarketplacePublisher.fromWire(
        raw['publisher'] as String?,
        marketplace: marketplace,
      ),
      shelf: MarketplaceShelf.fromWire(
        raw['shelf'] as String? ?? raw['category'] as String?,
        marketplace: marketplace,
      ),
      mobileCompat: PluginMobileCompat.fromWire(raw['mobileCompat'] as String?),
      featured: raw['featured'] == true,
      docsUrl: (raw['docsUrl'] as String? ?? '').trim(),
      repoUrl: (raw['repoUrl'] as String? ?? '').trim(),
      fromLiveSync: raw['fromLiveSync'] == true,
    );
  }
}

/// Entry parsed from `agy plugin list --json`.
class CliInstalledPlugin {
  const CliInstalledPlugin({
    required this.name,
    required this.enabled,
    this.version = '',
    this.source = '',
    this.path = '',
    this.skills = const [],
    this.agents = const [],
    this.rules = const [],
    this.mcpServers = const [],
    this.hooks = const [],
  });

  final String name;
  final bool enabled;
  final String version;
  final String source;
  final String path;
  final List<String> skills;
  final List<String> agents;
  final List<String> rules;
  final List<String> mcpServers;
  final List<String> hooks;

  String get sourceLabel {
    if (source == kOfficialMarketplace) return 'Google 官方商店';
    if (source == kPartnersMarketplace) return '合作伙伴商店';
    if (source.startsWith('http://') || source.startsWith('https://')) {
      return 'GitHub / 远端';
    }
    return source.isEmpty ? '本地' : source;
  }

  List<String> get componentBadges => [
    if (skills.isNotEmpty) '${skills.length} Skills',
    if (mcpServers.isNotEmpty) '${mcpServers.length} MCP',
    if (rules.isNotEmpty) '${rules.length} Rules',
    if (agents.isNotEmpty) '${agents.length} Agents',
    if (hooks.isNotEmpty) '${hooks.length} Hooks',
  ];

  static CliInstalledPlugin? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = (raw['name'] as String? ?? '').trim();
    if (name.isEmpty) return null;
    List<String> strList(Object? v) {
      if (v is! List) return const [];
      return v
          .map((e) {
            if (e is String) return e.trim();
            if (e is Map) return (e['name'] as String? ?? '').trim();
            return '';
          })
          .where((s) => s.isNotEmpty)
          .toList();
    }

    return CliInstalledPlugin(
      name: name,
      enabled: raw['enabled'] != false,
      version: (raw['version'] as String? ?? '').trim(),
      source: (raw['source'] as String? ?? '').trim(),
      path: (raw['path'] as String? ?? '').trim(),
      skills: strList(raw['skills']),
      agents: strList(raw['agents']),
      rules: strList(raw['rules']),
      mcpServers: strList(raw['mcpServers'] ?? raw['mcp']),
      hooks: strList(raw['hooks']),
    );
  }
}

/// A single user-configurable credential / variable declared by a plugin's
/// `mcp_config.json` (`mcpServers.<server>.variables`) or `auth.json`.
class PluginCredentialVar {
  const PluginCredentialVar({
    required this.name,
    required this.label,
    this.description = '',
    this.helpUrl = '',
    this.defaultValue = '',
    this.secret = true,
    this.required = true,
    this.serverKey = '',
  });

  final String name;
  final String label;
  final String description;
  final String helpUrl;
  final String defaultValue;
  final bool secret;
  final bool required;
  final String serverKey;
}

class PluginOAuthServerInfo {
  const PluginOAuthServerInfo({
    required this.serverKey,
    this.serverUrl = '',
    this.clientId = '',
  });

  final String serverKey;
  final String serverUrl;
  final String clientId;
}

class PluginCredentialSpec {
  const PluginCredentialSpec({
    required this.pluginId,
    required this.pluginDir,
    this.variables = const [],
    this.oauthServers = const [],
    this.savedValues = const {},
  });

  final String pluginId;
  final String pluginDir;
  final List<PluginCredentialVar> variables;
  final List<PluginOAuthServerInfo> oauthServers;
  final Map<String, String> savedValues;

  bool get hasVariables => variables.isNotEmpty;
  bool get hasOAuth => oauthServers.isNotEmpty;
  bool get hasAnyAuth => hasVariables || hasOAuth;

  bool get missingRequiredVariables => variables.any(
    (v) => v.required && (savedValues[v.name] ?? v.defaultValue).trim().isEmpty,
  );
}

class PluginActionResult {
  const PluginActionResult({
    required this.ok,
    required this.message,
    this.stdout = '',
    this.stderr = '',
    this.needsCredentialSetup = false,
    this.pluginId = '',
  });

  final bool ok;
  final String message;
  final String stdout;
  final String stderr;
  final bool needsCredentialSetup;
  final String pluginId;
}

/// Curated offline snapshot of the official Google Antigravity Plugin
/// Marketplace (`antigravity-plugins-official` & `antigravity-plugins-partners`).
/// Live sync merges any newly published official entries on top of this list.
const List<MarketplacePluginEntry> kCuratedMarketplacePlugins = [
  // ── Build with Google (antigravity-plugins-official) ──
  MarketplacePluginEntry(
    id: 'flutter',
    marketplace: kOfficialMarketplace,
    displayName: 'Dart & Flutter',
    zhSubtitle: 'Flutter / Dart 官方全栈开发',
    description:
        'Official Dart & Flutter plugin bundling 20+ Flutter/Dart skills, rules, custom agents, and the Dart MCP server.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
    docsUrl: 'https://docs.flutter.dev/ai/get-started',
  ),
  MarketplacePluginEntry(
    id: 'firebase',
    marketplace: kOfficialMarketplace,
    displayName: 'Firebase',
    zhSubtitle: 'Firebase 后端、Auth 与托管',
    description:
        'Prototype, build, and run modern apps with Firebase backend, Firestore, Authentication, AI Logic, and Hosting.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
    docsUrl: 'https://antigravity.google/docs/marketplace/',
  ),
  MarketplacePluginEntry(
    id: 'gemini-api',
    marketplace: kOfficialMarketplace,
    displayName: 'Gemini API',
    zhSubtitle: 'Gemini API 与多模态开发',
    description:
        'Build apps and shell workflows with the Gemini Interactions API, Live API, and multimodal generation skills.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
    repoUrl: 'https://github.com/google-gemini/gemini-skills',
  ),
  MarketplacePluginEntry(
    id: 'android-cli-plugin',
    marketplace: kOfficialMarketplace,
    displayName: 'Android CLI',
    zhSubtitle: 'Android 工程与知识库工具',
    description:
        'Core Android engineering workflows, project scaffolding, UI inspection guidance, and official Android Knowledge Base.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.desktopNote,
    featured: true,
    docsUrl: 'https://developer.android.com/tools/agents/android-cli/agent-plugins',
    repoUrl: 'https://github.com/android/android-cli-plugin',
  ),
  MarketplacePluginEntry(
    id: 'chrome-devtools-plugin',
    marketplace: kOfficialMarketplace,
    displayName: 'Chrome DevTools',
    zhSubtitle: 'Chrome 调试、性能分析与 Puppeteer',
    description:
        'Reliable browser automation, network/cookie debugging, heap profiling, a11y audits, and LCP performance checks.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.desktopNote,
    featured: true,
    repoUrl: 'https://github.com/ChromeDevTools/chrome-devtools-mcp',
  ),
  MarketplacePluginEntry(
    id: 'google-cloud-developer',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Cloud Developer',
    zhSubtitle: 'GCP 架构、gcloud 护栏与云文档',
    description:
        'Google Cloud onboarding, IAM/ADC auth guidance, gcloud safety checks, and Developer Knowledge MCP.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    docsUrl: 'https://codelabs.developers.google.com/cloud-dev-plugin-agy',
  ),
  MarketplacePluginEntry(
    id: 'google-developer-knowledge',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Developer Knowledge',
    zhSubtitle: '谷歌官方开发者文档精准检索',
    description:
        'Grounded search across official Google Cloud, Gemini, Android, Firebase, Flutter, and Web documentation.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'modern-web-guidance-plugin',
    marketplace: kOfficialMarketplace,
    displayName: 'Modern Web Guidance',
    zhSubtitle: '现代 Web Baseline 与 Chrome 规范',
    description:
        'Official Google Chrome guidance keeping agents aligned with Baseline HTML/CSS/JS and Manifest V3 best practices.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    repoUrl: 'https://github.com/GoogleChrome/modern-web-guidance',
  ),
  MarketplacePluginEntry(
    id: 'google-antigravity-sdk',
    marketplace: kOfficialMarketplace,
    displayName: 'Antigravity SDK',
    zhSubtitle: 'Antigravity Python SDK 开发指南',
    description:
        'Official skills and architecture patterns for building programmatic AI agents with the Antigravity Python SDK.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    repoUrl: 'https://github.com/google-antigravity/antigravity-sdk-python',
  ),
  MarketplacePluginEntry(
    id: 'egm',
    marketplace: kOfficialMarketplace,
    displayName: 'Elephant-Goldfish Model',
    zhSubtitle: '双视角文档起草与零偏见审阅',
    description:
        'Develop specs and design docs with full project context, then review them with fresh-eyes critic subagents.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    repoUrl: 'https://github.com/google/elephant-goldfish-model',
  ),
  MarketplacePluginEntry(
    id: 'data-agent-kit-plugin',
    marketplace: kOfficialMarketplace,
    displayName: 'Data Agent Kit',
    zhSubtitle: 'BigQuery 与云数据工程技能集',
    description:
        'Specialized skills for data engineers, SQL pipelines, and database practitioners on Google Cloud.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'cicd',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Cloud CI/CD',
    zhSubtitle: 'Cloud Build 与持续交付流水线',
    description:
        'Configure, troubleshoot, and optimize Google Cloud Build and Cloud Deploy CI/CD workflows.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    repoUrl: 'https://github.com/gemini-cli-extensions/cicd',
  ),
  MarketplacePluginEntry(
    id: 'looker',
    marketplace: kOfficialMarketplace,
    displayName: 'Looker',
    zhSubtitle: 'Looker BI 查询与 LookML 校验',
    description:
        'Connect to your managed Looker MCP server over OAuth to query data, run Looks, and validate LookML.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'google_maps_platform',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Maps Platform',
    zhSubtitle: '谷歌地图与地理定位 API',
    description:
        'Integration skills, grounding rules, and tooling for Google Maps Platform APIs and Places/Routes.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'google-home-developer',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Home Developer',
    zhSubtitle: '智能家居、Matter 与 OpenThread',
    description:
        'Official HomeDevelopers MCP server and rules for Google Home, Matter, and OpenThread integration.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    docsUrl: 'https://developers.home.google.com/mcp/developer',
  ),
  MarketplacePluginEntry(
    id: 'google-health-developer',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Health Developer',
    zhSubtitle: 'Google Health API 与开发文档 MCP',
    description:
        'Official HealthDevelopers MCP server and documentation grounding rule (no API key required).',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.full,
    docsUrl: 'https://developers.google.com/health/mcp',
  ),
  MarketplacePluginEntry(
    id: 'robotics',
    marketplace: kOfficialMarketplace,
    displayName: 'Robotics',
    zhSubtitle: '机器人仿真与 MuJoCo 工作流',
    description:
        '3D perception, collision-free motion planning, sim2real workflows, and MuJoCo simulation skills.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.buildWithGoogle,
    mobileCompat: PluginMobileCompat.desktopNote,
  ),

  // ── Google Workspace (antigravity-plugins-official) ──
  MarketplacePluginEntry(
    id: 'gmail',
    marketplace: kOfficialMarketplace,
    displayName: 'Gmail',
    zhSubtitle: '搜索、阅读、起草与发送邮件',
    description:
        'Search, read, draft, and send emails in Gmail directly from Antigravity.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.workspace,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'gdocs',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Docs',
    zhSubtitle: '读写与编辑谷歌在线文档',
    description:
        'Read document content, draft and edit Google Docs, and sync local Markdown with docs.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.workspace,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'gdrive',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Drive',
    zhSubtitle: '浏览、检索与管理云端硬盘文件',
    description:
        'Browse, search, export, and manage files and folders in Google Drive.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.workspace,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'gsheets',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Sheets',
    zhSubtitle: '读写电子表格数据与格式',
    description:
        'Read and write spreadsheet ranges, create and format Google Sheets, and export tabular results.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.workspace,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'gslides',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Slides',
    zhSubtitle: '检查与编辑幻灯片演示文稿',
    description:
        'Inspect presentations and perform structured slide updates in Google Slides.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.workspace,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'gcalendar',
    marketplace: kOfficialMarketplace,
    displayName: 'Google Calendar',
    zhSubtitle: '查询日程与安排会议事件',
    description:
        'Inspect schedules, create events, and coordinate calendar invites in Google Calendar.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.workspace,
    mobileCompat: PluginMobileCompat.oauth,
  ),

  // ── Science (antigravity-plugins-official) ──
  MarketplacePluginEntry(
    id: 'science-overview',
    marketplace: kOfficialMarketplace,
    displayName: 'Science Overview',
    zhSubtitle: '科学计算插件总览与入门',
    description:
        'Antigravity for Science highlights and an overview of the core scientific computing plugins.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.science,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'scientific-literature',
    marketplace: kOfficialMarketplace,
    displayName: 'Scientific Literature',
    zhSubtitle: '学术论文、临床试验与 FDA 检索',
    description:
        'Search peer-reviewed scientific papers, clinical trials, FDA records, and research literature.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.science,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'chemistry',
    marketplace: kOfficialMarketplace,
    displayName: 'Chemistry',
    zhSubtitle: '分子结构、RDKit 与 PubChem',
    description:
        'Tools and skills for working with molecules, chemical properties, RDKit, ChEMBL, and PubChem.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.science,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'genomics',
    marketplace: kOfficialMarketplace,
    displayName: 'Genomics',
    zhSubtitle: 'AlphaGenome 与基因组数据库',
    description:
        'AlphaGenome and genetics databases to analyze DNA variants, gene regulation, and disease links.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.science,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'structural-biology',
    marketplace: kOfficialMarketplace,
    displayName: 'Structural Biology',
    zhSubtitle: 'AlphaFold 与蛋白质结构数据库',
    description:
        'AlphaFold structure analysis and protein database tooling for structural biology workflows.',
    publisher: MarketplacePublisher.google,
    shelf: MarketplaceShelf.science,
    mobileCompat: PluginMobileCompat.full,
  ),

  // ── Cloud Hosting & Deployment (antigravity-plugins-partners) ──
  MarketplacePluginEntry(
    id: 'cloudflare',
    marketplace: kPartnersMarketplace,
    displayName: 'Cloudflare',
    zhSubtitle: 'Workers、KV/R2/D1 与边缘部署',
    description:
        'Build, deploy, and manage Cloudflare Workers, KV/R2/D1 storage, and AI Gateway via the official MCP server.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.cloudHosting,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
    docsUrl: 'https://developers.cloudflare.com/agent-setup/antigravity-cli/',
  ),
  MarketplacePluginEntry(
    id: 'vercel-plugin',
    marketplace: kPartnersMarketplace,
    displayName: 'Vercel',
    zhSubtitle: 'Next.js、AI SDK 与云部署',
    description:
        'Build and deploy web apps and AI agents on Vercel with Next.js & AI SDK skills plus the official Vercel MCP.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.cloudHosting,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'netlify',
    marketplace: kPartnersMarketplace,
    displayName: 'Netlify',
    zhSubtitle: 'Serverless 边缘函数与站点部署',
    description:
        'Serverless & edge functions, blobs, database, image CDN, and the official Netlify MCP server.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.cloudHosting,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'railway',
    marketplace: kPartnersMarketplace,
    displayName: 'Railway',
    zhSubtitle: '应用与数据库一键云托管',
    description:
        'Deploy, configure, and troubleshoot apps, databases, and services via the Railway MCP server.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.cloudHosting,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'base44',
    marketplace: kPartnersMarketplace,
    displayName: 'Base44',
    zhSubtitle: 'Base44 全栈应用构建与诊断',
    description:
        'Build and deploy Base44 full-stack applications with project management, SDK skills, and diagnostics.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.cloudHosting,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'spacefast',
    marketplace: kPartnersMarketplace,
    displayName: 'Spacefast',
    zhSubtitle: '聊天中一键发布网页与仪表盘',
    description:
        'Turn an idea or local artifact into a shareable website, dashboard, or lightweight web tool.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.cloudHosting,
    mobileCompat: PluginMobileCompat.oauth,
  ),

  // ── Developer Tools (antigravity-plugins-partners) ──
  MarketplacePluginEntry(
    id: 'context7',
    marketplace: kPartnersMarketplace,
    displayName: 'Context7',
    zhSubtitle: '实时最新开源库官方文档查询',
    description:
        'Fetch up-to-date, version-specific documentation and code examples for popular libraries and frameworks.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'parallel',
    marketplace: kPartnersMarketplace,
    displayName: 'Parallel',
    zhSubtitle: '免密钥实时联网搜索与网页抓取',
    description:
        'Keyless live web search and clean page content fetching via Parallel hosted MCP with zero account setup.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'keenable',
    marketplace: kPartnersMarketplace,
    displayName: 'Keenable AI',
    zhSubtitle: '免密钥 AI 网页检索与 Markdown 提取',
    description:
        'Keyless AI-first web search and Markdown page reader for fast grounded research.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'keenable-select',
    marketplace: kPartnersMarketplace,
    displayName: 'Keenable SELECT',
    zhSubtitle: '多源并行搜索与结构化表格抽取',
    description:
        'Ask a question of the live web and get a structured table back via parallel search and extraction.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'firecrawl',
    marketplace: kPartnersMarketplace,
    displayName: 'Firecrawl',
    zhSubtitle: '网页爬取、Markdown 转换与检索',
    description:
        'Search the web, scrape pages into clean Markdown or structured JSON, and query Firecrawl data providers.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
    featured: true,
    repoUrl: 'https://github.com/firecrawl/firecrawl-antigravity-plugin',
  ),
  MarketplacePluginEntry(
    id: 'tavily',
    marketplace: kPartnersMarketplace,
    displayName: 'Tavily',
    zhSubtitle: 'AI 深度研究、爬取与内容抽取',
    description:
        'Real-time web search, content extraction, site crawling, and deep research via Tavily hosted MCP.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.oauth,
    docsUrl: 'https://docs.tavily.com/documentation/integrations/antigravity',
  ),
  MarketplacePluginEntry(
    id: 'supabase',
    marketplace: kPartnersMarketplace,
    displayName: 'Supabase',
    zhSubtitle: 'Postgres 数据库、Auth 与存储管理',
    description:
        'Manage Supabase projects, Postgres schemas, SQL queries, Edge Functions, auth, and storage.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'sentry',
    marketplace: kPartnersMarketplace,
    displayName: 'Sentry',
    zhSubtitle: '线上异常排查、堆栈与发布告警',
    description:
        'Triage production exceptions, inspect stack traces, and manage alerts and releases in Sentry.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'datadog',
    marketplace: kPartnersMarketplace,
    displayName: 'Datadog',
    zhSubtitle: '生产日志、链路追踪与监控排障',
    description:
        'Query Datadog logs, metrics, traces, monitors, and dashboards to trace production bugs back to code.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
    repoUrl: 'https://github.com/datadog-labs/antigravity-plugin',
  ),
  MarketplacePluginEntry(
    id: 'grafana-cloud-mcp',
    marketplace: kPartnersMarketplace,
    displayName: 'Grafana Cloud',
    zhSubtitle: 'Prometheus 指标、Loki 日志与告警',
    description:
        'Query Grafana Cloud metrics, logs, traces, profiles, dashboards, alerts, and incidents via hosted MCP.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'coderabbit',
    marketplace: kPartnersMarketplace,
    displayName: 'CodeRabbit',
    zhSubtitle: 'AI 代码审查与质量把关',
    description:
        'AI code review skills and agents to catch defects and enforce engineering standards.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.full,
    docsUrl: 'https://docs.coderabbit.ai/cli/antigravity',
  ),
  MarketplacePluginEntry(
    id: 'sonarqube',
    marketplace: kPartnersMarketplace,
    displayName: 'SonarQube',
    zhSubtitle: '40+ 语言静态安全与密钥扫描',
    description:
        'Enforce code quality gates, vulnerability checks, and secret scanning across 7,500+ rules.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'clerk',
    marketplace: kPartnersMarketplace,
    displayName: 'Clerk',
    zhSubtitle: '用户认证、组织管理与计费集成',
    description:
        'Add authentication, organizations, billing, and webhooks with Clerk MCP server and framework skills.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'auth0',
    marketplace: kPartnersMarketplace,
    displayName: 'Auth0',
    zhSubtitle: '登录、MFA、SSO 与 RBAC 权限',
    description:
        'Add login, MFA, SSO, Organizations, RBAC, and custom domains to any app with Auth0.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'postman',
    marketplace: kPartnersMarketplace,
    displayName: 'Postman',
    zhSubtitle: 'API 设计、测试、Mock 与文档',
    description:
        'Official Postman skills for API discovery, design, testing, mocking, documentation, and monitoring.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'superpowers',
    marketplace: kPartnersMarketplace,
    displayName: 'Superpowers',
    zhSubtitle: '结构化 TDD、调试与规划工作流',
    description:
        'Opinionated software engineering skills covering brainstorming, TDD, systematic debugging, and code review.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.full,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'neo4j',
    marketplace: kPartnersMarketplace,
    displayName: 'Neo4j',
    zhSubtitle: 'Cypher 图数据库与 GraphRAG',
    description:
        'Write Cypher queries, design graph models, build GraphRAG pipelines, and manage Aura instances.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'mongodb',
    marketplace: kPartnersMarketplace,
    displayName: 'MongoDB',
    zhSubtitle: 'MongoDB 集合查询、索引与 Atlas',
    description:
        'Inspect schemas, run aggregations, optimize indexes, and manage MongoDB databases.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'browse',
    marketplace: kPartnersMarketplace,
    displayName: 'Browserbase',
    zhSubtitle: '云端无头浏览器自动化与截图',
    description:
        'Run cloud headless browsers for navigation, interaction, screenshots, and web data extraction.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'n8n-skills',
    marketplace: kPartnersMarketplace,
    displayName: 'n8n',
    zhSubtitle: 'n8n 自动化工作流构建与调试',
    description:
        'Build, test, and debug n8n automation workflows and AI agents through your n8n MCP server.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'better-stack',
    marketplace: kPartnersMarketplace,
    displayName: 'Better Stack',
    zhSubtitle: '值班告警、日志与可用性监控',
    description:
        'Investigate incidents, inspect logs/traces/errors, and manage uptime monitors in Better Stack.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'arize-skills',
    marketplace: kPartnersMarketplace,
    displayName: 'Arize AX',
    zhSubtitle: 'LLM 追踪、评测与 Prompt 优化',
    description:
        'Query Arize AX traces, datasets, and experiments with skills for evals and prompt optimization.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.apiKey,
  ),
  MarketplacePluginEntry(
    id: 'unity',
    marketplace: kPartnersMarketplace,
    displayName: 'Unity',
    zhSubtitle: 'Unity 实时 3D 游戏开发工作流',
    description:
        'Connect Unity to Antigravity to build, simulate, and manage real-time 3D development workflows.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.devTools,
    mobileCompat: PluginMobileCompat.desktopNote,
  ),

  // ── Productivity & Project Management (antigravity-plugins-partners) ──
  MarketplacePluginEntry(
    id: 'linear',
    marketplace: kPartnersMarketplace,
    displayName: 'Linear',
    zhSubtitle: 'Issue 跟踪、迭代周期与路线图',
    description:
        'Manage issues, cycles, projects, and engineering documents across your Linear workspace.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
    repoUrl: 'https://github.com/linear/antigravity-plugin',
  ),
  MarketplacePluginEntry(
    id: 'notion',
    marketplace: kPartnersMarketplace,
    displayName: 'Notion',
    zhSubtitle: '知识库检索、文档起草与任务看板',
    description:
        'Connect Antigravity to Notion with MCP tools and skills for specs, meeting prep, and trackers.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'atlassian-twg-cli',
    marketplace: kPartnersMarketplace,
    displayName: 'Atlassian',
    zhSubtitle: 'Jira、Confluence 与 Bitbucket',
    description:
        'Access Jira issues, Confluence pages, and Bitbucket PRs across your Atlassian workspace.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'clickup',
    marketplace: kPartnersMarketplace,
    displayName: 'ClickUp',
    zhSubtitle: '团队任务、工时与清单协作',
    description:
        'Connect Antigravity to ClickUp to manage tasks, track time, and coordinate team updates.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'zapier',
    marketplace: kPartnersMarketplace,
    displayName: 'Zapier',
    zhSubtitle: '联动 10,000+ 应用的自动化触发',
    description:
        'Trigger actions and build cross-app automations across Slack, Gmail, LinkedIn, YouTube, and more.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'dropbox',
    marketplace: kPartnersMarketplace,
    displayName: 'Dropbox',
    zhSubtitle: '云端文件搜索、整理与元数据读取',
    description:
        'Search and organize Dropbox files and folders and turn documents into actionable context.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'docusign',
    marketplace: kPartnersMarketplace,
    displayName: 'Docusign',
    zhSubtitle: '电子签名模板与信封状态工作流',
    description:
        'Build, test, and debug Docusign eSignature integrations, templates, and envelope status checks.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.full,
  ),
  MarketplacePluginEntry(
    id: 'anydo',
    marketplace: kPartnersMarketplace,
    displayName: 'Any.do',
    zhSubtitle: '个人待办、子任务与提醒管理',
    description:
        'Manage personal tasks, workspace boards, subtasks, reminders, and connected calendar events.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.productivity,
    mobileCompat: PluginMobileCompat.oauth,
  ),

  // ── Design, Creative & Media (antigravity-plugins-partners) ──
  MarketplacePluginEntry(
    id: 'figma',
    marketplace: kPartnersMarketplace,
    displayName: 'Figma',
    zhSubtitle: '设计稿转代码与 Code Connect',
    description:
        'Turn Figma designs into production code, map components with Code Connect, and edit Figma files.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.designMedia,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'canva',
    marketplace: kPartnersMarketplace,
    displayName: 'Canva',
    zhSubtitle: '海报、演示文稿生成与尺寸适配',
    description:
        'Generate visual designs, review layouts, resize assets, and validate Brand Kits via Canva MCP.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.designMedia,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'mobbin',
    marketplace: kPartnersMarketplace,
    displayName: 'Mobbin',
    zhSubtitle: '检索 60 万+ 真实应用 UI 交互范例',
    description:
        'Search 600,000+ real-world mobile and web app UI flows directly from your agent.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.designMedia,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'kling-ai',
    marketplace: kPartnersMarketplace,
    displayName: 'Kling AI',
    zhSubtitle: '可灵 AI 图像与高清视频生成',
    description:
        'Generate and edit images with Kling Image 4.0 and produce Kling 4.0 / Flash HDR videos.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.designMedia,
    mobileCompat: PluginMobileCompat.apiKey,
  ),

  // ── Business (antigravity-plugins-partners) ──
  MarketplacePluginEntry(
    id: 'stripe',
    marketplace: kPartnersMarketplace,
    displayName: 'Stripe',
    zhSubtitle: '支付集成、订阅查询与账单管理',
    description:
        'Look up customers, payments, subscriptions, and invoices, and debug Stripe integrations via MCP.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.business,
    mobileCompat: PluginMobileCompat.oauth,
    featured: true,
  ),
  MarketplacePluginEntry(
    id: 'databricks',
    marketplace: kPartnersMarketplace,
    displayName: 'Databricks',
    zhSubtitle: 'SQL 仓库、Genie 与数据湖流水线',
    description:
        'Query SQL warehouses, ask Genie for semantic answers, and build notebooks & pipelines with Unity Catalog.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.business,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'zoho-crm-plugin',
    marketplace: kPartnersMarketplace,
    displayName: 'Zoho CRM',
    zhSubtitle: 'Zoho CRM 客户与销售线索管理',
    description:
        'Official Zoho CRM MCP and agent skills for querying records, pipelines, and customer workflows.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.business,
    mobileCompat: PluginMobileCompat.oauth,
  ),
  MarketplacePluginEntry(
    id: 'levels-fyi',
    marketplace: kPartnersMarketplace,
    displayName: 'Levels.fyi',
    zhSubtitle: '科技公司职级与薪酬基准查询',
    description:
        'Look up verified salary data and company leveling to benchmark compensation and roles.',
    publisher: MarketplacePublisher.partner,
    shelf: MarketplaceShelf.business,
    mobileCompat: PluginMobileCompat.full,
  ),
];

String _humanizeSlug(String slug) {
  final parts = slug
      .replaceAll(RegExp(r'[-_]+'), ' ')
      .split(' ')
      .where((p) => p.isNotEmpty);
  return parts
      .map((p) => p.length <= 1 ? p.toUpperCase() : '${p[0].toUpperCase()}${p.substring(1)}')
      .join(' ');
}

/// Strips ANSI escape codes from CLI output.
String stripAnsiEscapes(String raw) => raw.replaceAll(
  RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]|\x1B\][^\x07]*\x07'),
  '',
);

/// Parses `agy plugin list --json` output even when the CLI prints non-JSON
/// startup notices before the JSON array.
List<CliInstalledPlugin> parseCliPluginListJson(String rawStdout) {
  final clean = stripAnsiEscapes(rawStdout).trim();
  if (clean.isEmpty) return const [];
  Object? decoded;
  try {
    decoded = jsonDecode(clean);
  } catch (_) {
    final start = clean.indexOf('[');
    final end = clean.lastIndexOf(']');
    if (start >= 0 && end > start) {
      try {
        decoded = jsonDecode(clean.substring(start, end + 1));
      } catch (_) {}
    }
  }
  if (decoded is List) {
    return decoded
        .map(CliInstalledPlugin.fromJson)
        .whereType<CliInstalledPlugin>()
        .toList();
  }
  if (decoded is Map && decoded['plugins'] is List) {
    return (decoded['plugins'] as List)
        .map(CliInstalledPlugin.fromJson)
        .whereType<CliInstalledPlugin>()
        .toList();
  }
  return const [];
}

/// Parses live official Google Antigravity Marketplace HTML
/// (`https://antigravity.google/docs/marketplace/`) and merges any newly
/// discovered Google/partner plugins onto [baseline].
List<MarketplacePluginEntry> parseOfficialMarketplaceHtml(
  String html, {
  List<MarketplacePluginEntry> baseline = kCuratedMarketplacePlugins,
}) {
  final byKey = <String, MarketplacePluginEntry>{
    for (final item in baseline) '${item.id}@${item.marketplace}': item,
  };

  final discovered = <(String id, String marketplace)>{};

  // Pattern 1: antigravity://customizations/marketplaces/<mp>/plugins/<id>
  final deepPathRe = RegExp(
    r'antigravity://customizations/marketplaces/(antigravity-plugins-(?:official|partners))/plugins/([a-zA-Z0-9._-]+)',
  );
  for (final m in deepPathRe.allMatches(html)) {
    final mp = m.group(1)!;
    final id = m.group(2)!;
    if (_isValidDiscoveredPluginId(id)) {
      discovered.add((id, mp));
    }
  }

  // Pattern 2: antigravity://plugin/<id>?marketplace=<mp>
  final deepQueryRe = RegExp(
    r'antigravity://plugin/([a-zA-Z0-9._-]+)(?:\?marketplace=(antigravity-plugins-(?:official|partners)))?',
  );
  for (final m in deepQueryRe.allMatches(html)) {
    final id = m.group(1)!;
    final mp = m.group(2) ?? kOfficialMarketplace;
    if (_isValidDiscoveredPluginId(id)) {
      discovered.add((id, mp));
    }
  }

  // Pattern 3: agy plugin install <id>@<mp>
  final cliRe = RegExp(
    r'agy\s+plugin\s+install\s+([a-zA-Z0-9._-]+)@(antigravity-plugins-(?:official|partners))',
  );
  for (final m in cliRe.allMatches(html)) {
    final id = m.group(1)!;
    final mp = m.group(2)!;
    if (_isValidDiscoveredPluginId(id)) {
      discovered.add((id, mp));
    }
  }

  for (final (id, mp) in discovered) {
    final key = '$id@$mp';
    final existing = byKey[key];
    if (existing != null) {
      byKey[key] = existing.copyWith(fromLiveSync: true);
      continue;
    }
    // Try extracting nearby displayName/description if present in inline JSON/HTML.
    final extracted = _extractPluginMetadataNearId(html, id);
    byKey[key] = MarketplacePluginEntry(
      id: id,
      marketplace: mp,
      displayName: extracted.title.isNotEmpty
          ? extracted.title
          : _humanizeSlug(id),
      zhSubtitle: mp == kOfficialMarketplace ? 'Google 官方新增插件' : '官方商店新增合作伙伴插件',
      description: extracted.description.isNotEmpty
          ? extracted.description
          : 'Discovered live from the official Google Antigravity Marketplace ($mp).',
      publisher: mp == kOfficialMarketplace
          ? MarketplacePublisher.google
          : MarketplacePublisher.partner,
      shelf: MarketplaceShelf.fromWire(extracted.shelf, marketplace: mp),
      mobileCompat: PluginMobileCompat.full,
      docsUrl: kOfficialMarketplaceDocsUrl,
      fromLiveSync: true,
    );
  }

  return byKey.values.toList();
}

bool _isValidDiscoveredPluginId(String id) {
  final lower = id.toLowerCase();
  if (lower.length < 2 || lower.length > 64) return false;
  if (lower.startsWith('my-') ||
      lower == 'plugin-name' ||
      lower == 'name' ||
      lower == 'example') {
    return false;
  }
  return RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$').hasMatch(id);
}

({String title, String description, String shelf}) _extractPluginMetadataNearId(
  String html,
  String id,
) {
  final escaped = RegExp.escape(id);
  final jsonLike = RegExp(
    '["\']?(?:id|name|slug)["\']?\\s*:\\s*["\']$escaped["\'][^}]{0,600}',
  ).firstMatch(html);
  if (jsonLike == null) return (title: '', description: '', shelf: '');
  final chunk = jsonLike.group(0)!;
  String pick(String field) {
    final m = RegExp(
      '["\']?$field["\']?\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"',
    ).firstMatch(chunk);
    if (m == null) return '';
    return m
        .group(1)!
        .replaceAll(r'\"', '"')
        .replaceAll(r'\n', ' ')
        .trim();
  }

  return (
    title: pick('displayName').isNotEmpty ? pick('displayName') : pick('title'),
    description: pick('description'),
    shelf: pick('shelf').isNotEmpty ? pick('shelf') : pick('category'),
  );
}

/// Parses a custom JSON marketplace document (`{"plugins": [...]}` or `[...]`).
List<MarketplacePluginEntry> parseMarketplaceJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    final list = decoded is List
        ? decoded
        : (decoded is Map && decoded['plugins'] is List
              ? decoded['plugins'] as List
              : const []);
    return list
        .map(MarketplacePluginEntry.fromJson)
        .whereType<MarketplacePluginEntry>()
        .toList();
  } catch (_) {
    return const [];
  }
}

/// Inspects an installed plugin's `mcp_config.json` and `auth.json` to extract
/// user-prompted credential variables and OAuth servers.
Future<PluginCredentialSpec> inspectPluginCredentials({
  required String pluginId,
  required String pluginDir,
  required String globalConfigJsonPath,
}) async {
  final varsByName = <String, PluginCredentialVar>{};
  final oauthServers = <PluginOAuthServerInfo>[];

  // 1. Read saved values from ~/.gemini/config/config.json -> plugins[id].variables
  final savedValues = <String, String>{};
  if (globalConfigJsonPath.isNotEmpty) {
    final cfg = await _readJsonFileSafe(globalConfigJsonPath);
    final plugins = cfg['plugins'];
    if (plugins is Map) {
      final entry = plugins[pluginId];
      if (entry is Map && entry['variables'] is Map) {
        for (final kv in (entry['variables'] as Map).entries) {
          if (kv.key is String && kv.value != null) {
            savedValues[kv.key as String] = kv.value.toString();
          }
        }
      }
    }
  }

  // 2. Inspect <pluginDir>/mcp_config.json
  final mcpFile = File('$pluginDir/mcp_config.json');
  if (await mcpFile.exists()) {
    final mcpJson = await _readJsonFileSafe(mcpFile.path);
    final servers = mcpJson['mcpServers'];
    if (servers is Map) {
      for (final entry in servers.entries) {
        final serverKey = entry.key.toString();
        final server = entry.value;
        if (server is! Map) continue;

        final serverUrl =
            (server['serverUrl'] as String? ?? server['url'] as String? ?? '')
                .trim();

        // Check OAuth declaration
        if (server['oauth'] is Map) {
          final oauth = server['oauth'] as Map;
          oauthServers.add(
            PluginOAuthServerInfo(
              serverKey: serverKey,
              serverUrl: serverUrl,
              clientId: (oauth['clientId'] as String? ?? '').trim(),
            ),
          );
        }

        // Check explicit `variables` (array or map form)
        final rawVars = server['variables'];
        if (rawVars is List) {
          for (final item in rawVars) {
            if (item is! Map) continue;
            final name = (item['name'] as String? ?? '').trim();
            if (name.isEmpty) continue;
            varsByName[name] = PluginCredentialVar(
              name: name,
              label: (item['label'] as String? ?? '').trim().isNotEmpty
                  ? (item['label'] as String).trim()
                  : name,
              description: (item['description'] as String? ?? '').trim(),
              helpUrl:
                  (item['helpUrl'] as String? ?? item['url'] as String? ?? '')
                      .trim(),
              defaultValue: (item['default']?.toString() ?? '').trim(),
              secret: item['secret'] != false && _looksSecretVarName(name, item['secret']),
              required: item['required'] != false && item['optional'] != true,
              serverKey: serverKey,
            );
          }
        } else if (rawVars is Map) {
          for (final kv in rawVars.entries) {
            final name = kv.key.toString().trim();
            if (name.isEmpty) continue;
            final meta = kv.value is Map ? kv.value as Map : const {};
            varsByName[name] = PluginCredentialVar(
              name: name,
              label: (meta['label'] as String? ?? '').trim().isNotEmpty
                  ? (meta['label'] as String).trim()
                  : name,
              description: (meta['description'] as String? ?? '').trim(),
              helpUrl:
                  (meta['helpUrl'] as String? ?? meta['url'] as String? ?? '')
                      .trim(),
              defaultValue: (meta['default']?.toString() ?? '').trim(),
              secret: _looksSecretVarName(name, meta['secret']),
              required: meta['required'] != false && meta['optional'] != true,
              serverKey: serverKey,
            );
          }
        }

        // Also scan ${VAR_NAME} placeholders in server definition as fallback
        final serialized = jsonEncode(server);
        for (final m in RegExp(r'\$\{([A-Z][A-Z0-9_]{1,63})\}').allMatches(serialized)) {
          final varName = m.group(1)!;
          if (varName == 'PLUGIN_ROOT' ||
              varName == 'PLUGIN_DATA' ||
              varName == 'HOME' ||
              varName == 'PWD') {
            continue;
          }
          varsByName.putIfAbsent(
            varName,
            () => PluginCredentialVar(
              name: varName,
              label: varName,
              secret: _looksSecretVarName(varName, null),
              required: true,
              serverKey: serverKey,
            ),
          );
        }
      }
    }
  }

  // 3. Inspect <pluginDir>/auth.json (API key providers)
  final authFile = File('$pluginDir/auth.json');
  if (await authFile.exists()) {
    final authJson = await _readJsonFileSafe(authFile.path);
    final providers = <Map<Object?, Object?>>[];
    if (authJson['providers'] is List) {
      for (final p in authJson['providers'] as List) {
        if (p is Map) providers.add(p);
      }
    } else if (authJson['envVar'] is String || authJson['name'] is String) {
      providers.add(authJson);
    }
    for (final p in providers) {
      final name = (p['envVar'] as String? ?? p['name'] as String? ?? '').trim();
      if (name.isEmpty) continue;
      varsByName.putIfAbsent(
        name,
        () => PluginCredentialVar(
          name: name,
          label: (p['label'] as String? ?? '').trim().isNotEmpty
              ? (p['label'] as String).trim()
              : name,
          description: (p['description'] as String? ?? '').trim(),
          helpUrl:
              (p['helpUrl'] as String? ?? p['url'] as String? ?? '').trim(),
          secret: _looksSecretVarName(name, p['secret']),
          required: p['optional'] != true && p['required'] != false,
        ),
      );
    }
  }

  return PluginCredentialSpec(
    pluginId: pluginId,
    pluginDir: pluginDir,
    variables: varsByName.values.toList(),
    oauthServers: oauthServers,
    savedValues: savedValues,
  );
}

bool _looksSecretVarName(String name, Object? explicitSecret) {
  if (explicitSecret is bool) return explicitSecret;
  final upper = name.toUpperCase();
  if (upper.endsWith('_URL') ||
      upper.endsWith('_HOST') ||
      upper.endsWith('_FQDN') ||
      upper.endsWith('_REGION') ||
      upper.endsWith('_ORG') ||
      upper.endsWith('_PROJECT') ||
      upper.endsWith('_EMAIL')) {
    return false;
  }
  return true;
}

/// Expands `${VAR}` placeholders in a plugin MCP server object using [values]
/// plus `PLUGIN_ROOT` / `PLUGIN_DATA`.
Object? expandPluginTemplateValue(
  Object? node,
  Map<String, String> values,
) {
  if (node is String) {
    return node.replaceAllMapped(RegExp(r'\$\{([A-Za-z0-9_]+)\}'), (m) {
      final key = m.group(1)!;
      return values.containsKey(key) ? values[key]! : m.group(0)!;
    });
  }
  if (node is List) {
    return node.map((e) => expandPluginTemplateValue(e, values)).toList();
  }
  if (node is Map) {
    final out = <String, Object?>{};
    for (final kv in node.entries) {
      final k = kv.key.toString();
      if (k == 'variables') continue;
      out[k] = expandPluginTemplateValue(kv.value, values);
    }
    return out;
  }
  return node;
}

/// Persists plugin credential variables into `~/.gemini/config/config.json`
/// (`plugins.<id>.variables`) and writes namespaced MCP server overrides
/// (`<pluginId>_<serverKey>`) into `~/.gemini/config/mcp_config.json` so both
/// `agy` CLI and `agy acp` resolve them immediately without TUI prompts.
Future<void> persistPluginCredentials({
  required String pluginId,
  required String pluginDir,
  required String globalConfigJsonPath,
  required String globalMcpConfigPath,
  required Map<String, String> values,
  bool markEnabled = true,
}) async {
  final cleaned = <String, String>{};
  for (final kv in values.entries) {
    final k = kv.key.trim();
    final v = kv.value.trim();
    if (k.isNotEmpty && v.isNotEmpty) {
      cleaned[k] = v;
    }
  }

  // 1. Update ~/.gemini/config/config.json
  if (globalConfigJsonPath.isNotEmpty) {
    final cfg = await _readJsonFileSafe(globalConfigJsonPath);
    final pluginsMap = cfg['plugins'] is Map
        ? Map<String, Object?>.from(cfg['plugins'] as Map)
        : <String, Object?>{};
    final current = pluginsMap[pluginId] is Map
        ? Map<String, Object?>.from(pluginsMap[pluginId] as Map)
        : <String, Object?>{};
    current['variables'] = cleaned;
    if (markEnabled) {
      current['enabled'] = true;
    }
    pluginsMap[pluginId] = current;
    cfg['plugins'] = pluginsMap;
    await _writeJsonFileSafe(globalConfigJsonPath, cfg);
  }

  // 2. Write namespaced MCP overrides into ~/.gemini/config/mcp_config.json
  if (globalMcpConfigPath.isNotEmpty && pluginDir.isNotEmpty) {
    final pluginMcpFile = File('$pluginDir/mcp_config.json');
    if (await pluginMcpFile.exists()) {
      final pluginMcp = await _readJsonFileSafe(pluginMcpFile.path);
      final pluginServers = pluginMcp['mcpServers'];
      if (pluginServers is Map && pluginServers.isNotEmpty) {
        final globalMcp = await _readJsonFileSafe(globalMcpConfigPath);
        final mcpServers = globalMcp['mcpServers'] is Map
            ? Map<String, Object?>.from(globalMcp['mcpServers'] as Map)
            : <String, Object?>{};

        final expansionMap = <String, String>{
          ...cleaned,
          'PLUGIN_ROOT': pluginDir,
          'PLUGIN_DATA': '$pluginDir/.data',
        };

        for (final kv in pluginServers.entries) {
          final serverKey = kv.key.toString().trim();
          if (serverKey.isEmpty || kv.value is! Map) continue;
          final namespacedKey = '${pluginId}_$serverKey';
          final expanded = expandPluginTemplateValue(kv.value, expansionMap);
          if (expanded is Map) {
            final serverMap = Map<String, Object?>.from(expanded);
            // Attach env entries for non-empty variables if command-based stdio server.
            if (serverMap.containsKey('command') && cleaned.isNotEmpty) {
              final env = serverMap['env'] is Map
                  ? Map<String, Object?>.from(serverMap['env'] as Map)
                  : <String, Object?>{};
              for (final cv in cleaned.entries) {
                env.putIfAbsent(cv.key, () => cv.value);
              }
              serverMap['env'] = env;
            }
            mcpServers[namespacedKey] = serverMap;
          }
        }
        globalMcp['mcpServers'] = mcpServers;
        await _writeJsonFileSafe(globalMcpConfigPath, globalMcp);
      }
    }
  }
}

Future<Map<String, Object?>> _readJsonFileSafe(String path) async {
  try {
    final file = File(path);
    if (!await file.exists()) return <String, Object?>{};
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    }
  } catch (_) {}
  return <String, Object?>{};
}

Future<void> _writeJsonFileSafe(String path, Map<String, Object?> map) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  final encoder = const JsonEncoder.withIndent('  ');
  await file.writeAsString('${encoder.convert(map)}\n');
}

class PluginMarketplaceState {
  const PluginMarketplaceState({
    this.catalog = kCuratedMarketplacePlugins,
    this.cliInstalled = const [],
    this.syncingCatalog = false,
    this.syncingInstalled = false,
    this.busyIds = const {},
    this.syncedFromLive = false,
    this.lastSyncedAt,
    this.lastSyncError,
  });

  final List<MarketplacePluginEntry> catalog;
  final List<CliInstalledPlugin> cliInstalled;
  final bool syncingCatalog;
  final bool syncingInstalled;
  final Set<String> busyIds;
  final bool syncedFromLive;
  final DateTime? lastSyncedAt;
  final String? lastSyncError;

  Map<String, CliInstalledPlugin> get cliInstalledById => {
    for (final p in cliInstalled) p.name.toLowerCase(): p,
  };

  PluginMarketplaceState copyWith({
    List<MarketplacePluginEntry>? catalog,
    List<CliInstalledPlugin>? cliInstalled,
    bool? syncingCatalog,
    bool? syncingInstalled,
    Set<String>? busyIds,
    bool? syncedFromLive,
    DateTime? lastSyncedAt,
    String? lastSyncError,
    bool clearSyncError = false,
  }) => PluginMarketplaceState(
    catalog: catalog ?? this.catalog,
    cliInstalled: cliInstalled ?? this.cliInstalled,
    syncingCatalog: syncingCatalog ?? this.syncingCatalog,
    syncingInstalled: syncingInstalled ?? this.syncingInstalled,
    busyIds: busyIds ?? this.busyIds,
    syncedFromLive: syncedFromLive ?? this.syncedFromLive,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    lastSyncError: clearSyncError
        ? null
        : (lastSyncError ?? this.lastSyncError),
  );
}

final pluginMarketplaceProvider =
    NotifierProvider<PluginMarketplaceNotifier, PluginMarketplaceState>(
      PluginMarketplaceNotifier.new,
    );

class PluginMarketplaceNotifier extends Notifier<PluginMarketplaceState> {
  static const _kCacheCatalog = 'agy.marketplaceCatalog.v1';
  static const _kCacheTimestampMs = 'agy.marketplaceCatalogTs.v1';
  static const _cacheTtl = Duration(hours: 24);

  final RuntimeChannel _runtimeChannel = RuntimeChannel();

  @override
  PluginMarketplaceState build() {
    unawaited(_hydrateCacheThenRefresh());
    return const PluginMarketplaceState();
  }

  Future<void> _hydrateCacheThenRefresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString(_kCacheCatalog);
      final cachedTs = prefs.getInt(_kCacheTimestampMs);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final parsed = parseMarketplaceJson(cachedRaw);
        if (parsed.isNotEmpty && ref.mounted) {
          state = state.copyWith(
            catalog: parsed,
            syncedFromLive: true,
            lastSyncedAt: cachedTs != null
                ? DateTime.fromMillisecondsSinceEpoch(cachedTs)
                : null,
          );
        }
      }
      final stale =
          cachedTs == null ||
          DateTime.now().difference(
                DateTime.fromMillisecondsSinceEpoch(cachedTs),
              ) >
              _cacheTtl;
      await Future.wait([
        refreshInstalledFromCli(),
        if (stale) syncCatalog(force: false),
      ]);
    } catch (_) {}
  }

  Future<void> refreshAll({bool forceCatalog = true}) async {
    await Future.wait([
      syncCatalog(force: forceCatalog),
      refreshInstalledFromCli(),
      ref.read(agyConfigProvider.notifier).refresh(),
    ]);
  }

  /// Syncs the official Google Antigravity Marketplace catalog online and
  /// merges newly published plugins onto the curated baseline.
  Future<bool> syncCatalog({bool force = false}) async {
    if (state.syncingCatalog) return false;
    state = state.copyWith(syncingCatalog: true, clearSyncError: true);
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      final req = await client.getUrl(Uri.parse(kOfficialMarketplaceDocsUrl));
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'AGY-Go/1.0 (Android; Antigravity CLI Client)',
      );
      final resp = await req.close().timeout(const Duration(seconds: 14));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final body = await resp.transform(utf8.decoder).join();
      final merged = parseOfficialMarketplaceHtml(body);
      final now = DateTime.now();
      if (ref.mounted) {
        state = state.copyWith(
          catalog: merged,
          syncingCatalog: false,
          syncedFromLive: true,
          lastSyncedAt: now,
          clearSyncError: true,
        );
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _kCacheCatalog,
          jsonEncode(merged.map((e) => e.toJson()).toList()),
        );
        await prefs.setInt(_kCacheTimestampMs, now.millisecondsSinceEpoch);
      } catch (_) {}
      return true;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          syncingCatalog: false,
          lastSyncError: force ? '在线同步官方目录失败（已保留内置目录）：$e' : null,
        );
      }
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  /// Queries `agy plugin list --json` via the active Android runtime backend.
  Future<void> refreshInstalledFromCli() async {
    if (state.syncingInstalled) return;
    final runtime = ref.read(localRuntimeProvider);
    if (!runtime.status.isAnyBackendInstalled) return;
    state = state.copyWith(syncingInstalled: true);
    try {
      final res = await _runtimeChannel.runPluginCommand(
        const ['list', '--json'],
        timeoutSeconds: 25,
      );
      if (!ref.mounted) return;
      if (res['unsupported'] == true) {
        state = state.copyWith(syncingInstalled: false);
        return;
      }
      final exitCode = (res['exitCode'] as num?)?.toInt() ?? -1;
      final stdout = (res['stdout'] as String? ?? '');
      if (exitCode == 0) {
        final parsed = parseCliPluginListJson(stdout);
        state = state.copyWith(cliInstalled: parsed, syncingInstalled: false);
      } else {
        state = state.copyWith(syncingInstalled: false);
      }
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(syncingInstalled: false);
      }
    }
  }

  /// Installs a plugin from the official Marketplace (`name@marketplace`),
  /// GitHub repository URL, or local directory via `agy plugin install`.
  Future<PluginActionResult> installPlugin(
    String rawTarget, {
    String? knownId,
  }) async {
    final target = normalizePluginInstallTarget(rawTarget);
    if (target.isEmpty) {
      return const PluginActionResult(ok: false, message: '请输入有效的插件 ID、GitHub 链接或本地目录');
    }

    final busyKey = (knownId ?? _inferPluginIdFromTarget(target)).toLowerCase();
    final isOfficial =
        !target.startsWith('http://') &&
        !target.startsWith('https://') &&
        !target.startsWith('/') &&
        !target.startsWith('~') &&
        !target.startsWith('.');
    final settings = ref.read(settingsProvider);
    if (isOfficial && settings.authMode == LocalAuthMode.geminiApiKey) {
      return const PluginActionResult(
        ok: false,
        message: '官方插件商店需要 Google 账号 OAuth 登录（当前为 API Key 模式，请先切换登录方式，或改用 GitHub 链接安装）',
      );
    }

    _setBusy(busyKey, true);
    try {
      final res = await _runtimeChannel.runPluginCommand(
        ['install', target],
        timeoutSeconds: 120,
      );
      if (res['unsupported'] == true) {
        return const PluginActionResult(
          ok: false,
          message: '当前平台不支持调用本地 agy CLI 安装插件',
        );
      }
      final exitCode = (res['exitCode'] as num?)?.toInt() ?? -1;
      final stdout = stripAnsiEscapes(res['stdout'] as String? ?? '').trim();
      final stderr = stripAnsiEscapes(res['stderr'] as String? ?? '').trim();
      final combined = '$stdout\n$stderr'.trim();

      if (exitCode != 0) {
        return PluginActionResult(
          ok: false,
          message: _summarizeCliError(combined, fallback: '插件安装失败（退出码 $exitCode）'),
          stdout: stdout,
          stderr: stderr,
        );
      }

      await Future.wait([
        refreshInstalledFromCli(),
        ref.read(agyConfigProvider.notifier).refresh(),
      ]).timeout(const Duration(seconds: 15), onTimeout: () => const []);

      final lower = combined.toLowerCase();
      final needsCreds =
          lower.contains('disabled until its mcp') ||
          lower.contains('variables') ||
          lower.contains('configured');
      final resolvedId = _inferPluginIdFromInstallOutput(stdout) ??
          (knownId ?? _inferPluginIdFromTarget(target));

      return PluginActionResult(
        ok: true,
        message: needsCreds
            ? '已安装「$resolvedId」，需要填写凭据变量后才能启用'
            : '已安装插件「$resolvedId」',
        stdout: stdout,
        stderr: stderr,
        needsCredentialSetup: needsCreds,
        pluginId: resolvedId,
      );
    } catch (e) {
      return PluginActionResult(ok: false, message: '安装失败：$e');
    } finally {
      _setBusy(busyKey, false);
    }
  }

  Future<PluginActionResult> uninstallPlugin(
    String pluginId, {
    AgyPluginItem? localPlugin,
  }) async {
    final cleanId = pluginId.trim();
    if (cleanId.isEmpty) {
      return const PluginActionResult(ok: false, message: '插件名称为空');
    }
    _setBusy(cleanId.toLowerCase(), true);
    try {
      final res = await _runtimeChannel.runPluginCommand(
        ['uninstall', cleanId],
        timeoutSeconds: 45,
      );
      final exitCode = (res['exitCode'] as num?)?.toInt() ?? -1;
      final stdout = stripAnsiEscapes(res['stdout'] as String? ?? '').trim();
      final stderr = stripAnsiEscapes(res['stderr'] as String? ?? '').trim();

      if (exitCode != 0 && localPlugin != null && localPlugin.scope != 'external') {
        // Fallback to local filesystem removal for manually scaffolded or workspace plugins.
        await ref.read(agyConfigProvider.notifier).deletePlugin(localPlugin);
        await refreshInstalledFromCli();
        return PluginActionResult(
          ok: true,
          message: '已移除本地插件「${localPlugin.name}」',
          pluginId: cleanId,
        );
      }

      if (exitCode != 0) {
        return PluginActionResult(
          ok: false,
          message: _summarizeCliError(
            '$stdout\n$stderr',
            fallback: '卸载插件失败（退出码 $exitCode）',
          ),
          stdout: stdout,
          stderr: stderr,
        );
      }

      await Future.wait([
        refreshInstalledFromCli(),
        ref.read(agyConfigProvider.notifier).refresh(),
      ]).timeout(const Duration(seconds: 15), onTimeout: () => const []);
      return PluginActionResult(
        ok: true,
        message: '已卸载插件「$cleanId」',
        stdout: stdout,
        pluginId: cleanId,
      );
    } catch (e) {
      return PluginActionResult(ok: false, message: '卸载失败：$e');
    } finally {
      _setBusy(cleanId.toLowerCase(), false);
    }
  }

  Future<PluginActionResult> setPluginEnabled(
    String pluginId,
    bool enabled, {
    AgyPluginItem? localPlugin,
  }) async {
    final cleanId = pluginId.trim();
    if (cleanId.isEmpty) {
      return const PluginActionResult(ok: false, message: '插件名称为空');
    }
    _setBusy(cleanId.toLowerCase(), true);
    try {
      final res = await _runtimeChannel.runPluginCommand(
        [enabled ? 'enable' : 'disable', cleanId],
        timeoutSeconds: 30,
      );
      final exitCode = (res['exitCode'] as num?)?.toInt() ?? -1;
      final stdout = stripAnsiEscapes(res['stdout'] as String? ?? '').trim();
      final stderr = stripAnsiEscapes(res['stderr'] as String? ?? '').trim();
      final combined = '$stdout\n$stderr';

      if (localPlugin != null) {
        await ref
            .read(agyConfigProvider.notifier)
            .setPluginEnabled(localPlugin, enabled);
      }

      await refreshInstalledFromCli();

      if (exitCode != 0 && localPlugin == null) {
        final needsCreds =
            combined.toLowerCase().contains('variable') ||
            combined.toLowerCase().contains('configure');
        return PluginActionResult(
          ok: false,
          message: _summarizeCliError(
            combined,
            fallback: enabled ? '启用插件失败' : '停用插件失败',
          ),
          needsCredentialSetup: needsCreds,
          pluginId: cleanId,
        );
      }

      return PluginActionResult(
        ok: true,
        message: enabled ? '已启用插件「$cleanId」' : '已停用插件「$cleanId」',
        pluginId: cleanId,
      );
    } catch (e) {
      if (localPlugin != null) {
        await ref
            .read(agyConfigProvider.notifier)
            .setPluginEnabled(localPlugin, enabled);
        return PluginActionResult(
          ok: true,
          message: enabled ? '已写入启用状态' : '已写入停用状态',
          pluginId: cleanId,
        );
      }
      return PluginActionResult(ok: false, message: '切换失败：$e');
    } finally {
      _setBusy(cleanId.toLowerCase(), false);
    }
  }

  Future<PluginActionResult> saveCredentialsAndEnable({
    required String pluginId,
    required String pluginDir,
    required Map<String, String> values,
    AgyPluginItem? localPlugin,
  }) async {
    final cfg = ref.read(agyConfigProvider);
    final mcpConfigPath = cfg.globalConfigJsonPath.isEmpty
        ? ''
        : cfg.globalConfigJsonPath.replaceFirst(
            RegExp(r'config\.json$'),
            'mcp_config.json',
          );
    await persistPluginCredentials(
      pluginId: pluginId,
      pluginDir: pluginDir,
      globalConfigJsonPath: cfg.globalConfigJsonPath,
      globalMcpConfigPath: mcpConfigPath,
      values: values,
      markEnabled: true,
    );
    await ref.read(agyConfigProvider.notifier).refresh();
    final toggleRes = await setPluginEnabled(
      pluginId,
      true,
      localPlugin: localPlugin,
    );
    return PluginActionResult(
      ok: true,
      message: toggleRes.ok
          ? '凭据已保存并启用「$pluginId」（下次会话生效）'
          : '凭据已写入配置与 MCP 覆盖（重连会话即可生效）',
      pluginId: pluginId,
    );
  }

  void _setBusy(String key, bool busy) {
    if (!ref.mounted) return;
    final next = Set<String>.from(state.busyIds);
    if (busy) {
      next.add(key);
    } else {
      next.remove(key);
    }
    state = state.copyWith(busyIds: next);
  }
}

/// Cleans pasted install targets such as `agy plugin install firebase`,
/// `firebase@antigravity-plugins-official`, `https://github.com/owner/repo`,
/// or local directory paths.
String normalizePluginInstallTarget(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return '';
  // Strip copied CLI prefix if user pasted the full command.
  final prefixRe = RegExp(
    r'^(?:agy\s+plugin|/plugins?)\s+install\s+',
    caseSensitive: false,
  );
  s = s.replaceFirst(prefixRe, '').trim();
  // Strip surrounding quotes.
  if ((s.startsWith('"') && s.endsWith('"')) ||
      (s.startsWith("'") && s.endsWith("'"))) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

String _inferPluginIdFromTarget(String target) {
  if (target.contains('@') && !target.startsWith('http')) {
    return target.split('@').first.trim();
  }
  final uri = Uri.tryParse(target);
  if (uri != null && uri.pathSegments.isNotEmpty) {
    final last = uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => target);
    return last.endsWith('.git') ? last.substring(0, last.length - 4) : last;
  }
  return target.split('/').where((s) => s.isNotEmpty).lastOrNull ?? target;
}

String? _inferPluginIdFromInstallOutput(String stdout) {
  final m = RegExp(r'Installed plugin "([^"]+)"').firstMatch(stdout);
  return m?.group(1)?.trim();
}

String _summarizeCliError(String combined, {required String fallback}) {
  final lines = combined
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return fallback;
  final errLine = lines.firstWhere(
    (l) =>
        l.toLowerCase().contains('error') ||
        l.toLowerCase().contains('failed') ||
        l.toLowerCase().contains('sign in') ||
        l.toLowerCase().contains('not found'),
    orElse: () => lines.last,
  );
  return errLine.length > 180 ? '${errLine.substring(0, 180)}…' : errLine;
}
