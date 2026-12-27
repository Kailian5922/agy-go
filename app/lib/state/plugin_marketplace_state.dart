import '../l10n/app_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../runtime/runtime_channel.dart';
import '../runtime/runtime_models.dart';
import 'agy_config_state.dart';
import 'bundled_github_plugin.dart';
import 'mcp_oauth_client.dart';
import 'plugin_cli_auth.dart';
import 'plugin_marketplace_catalog.dart';
import 'runtime_state.dart';
import 'settings_state.dart';

export 'bundled_github_plugin.dart';
export 'mcp_oauth_client.dart';
export 'plugin_cli_auth.dart';
export 'plugin_marketplace_catalog.dart';

/// Official Google Antigravity plugin marketplace identifiers shared by the
/// Antigravity Desktop App and Antigravity CLI (`agy plugin install`).
const kOfficialMarketplace = 'antigravity-plugins-official';
const kPartnersMarketplace = 'antigravity-plugins-partners';
const kOfficialMarketplaceApiUrl = 'https://antigravity.google/api/marketplace';
const kOfficialMarketplaceDocsUrl = 'https://antigravity.google/docs/marketplace/';

enum MarketplacePublisher {
  google,
  partner,
  community;

  String get label => switch (this) {
    MarketplacePublisher.google => tr('Google 官方', 'Google official'),
    MarketplacePublisher.partner => tr('合作伙伴', 'Partner'),
    MarketplacePublisher.community => tr('社区 / 自定义', 'Community / Custom'),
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
    MarketplaceShelf.devTools => tr('开发工具', 'Dev tools'),
    MarketplaceShelf.cloudHosting => tr('云与部署', 'Cloud & deploy'),
    MarketplaceShelf.productivity => tr('效率协作', 'Productivity'),
    MarketplaceShelf.designMedia => tr('设计创意', 'Design & creative'),
    MarketplaceShelf.science => tr('科研计算', 'Science & compute'),
    MarketplaceShelf.business => tr('商业与数据', 'Business & data'),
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
      'cloud' ||
      'cloudhosting' ||
      'cloud & hosting' ||
      'cloud hosting & deployment' ||
      'cloud-hosting' => MarketplaceShelf.cloudHosting,
      'productivity' || 'productivity & project management' =>
        MarketplaceShelf.productivity,
      'design' ||
      'designmedia' ||
      'design & media' ||
      'design, creative & media' => MarketplaceShelf.designMedia,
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
    PluginMobileCompat.full => tr('手机直用', 'Phone-ready'),
    PluginMobileCompat.apiKey => tr('需配密钥', 'Needs key'),
    PluginMobileCompat.oauth => tr('需 OAuth', 'Needs OAuth'),
    PluginMobileCompat.desktopNote => tr('含桌面依赖', 'Desktop deps'),
  };

  String get detailHint => switch (this) {
    PluginMobileCompat.full =>
      tr('纯技能 / 规则 / 免密远程 MCP，安装后在手机端 AGY CLI 即可直接使用。', 'Pure skills / rules / no-key remote MCP; usable right away in AGY CLI on the phone after install.'),
    PluginMobileCompat.apiKey =>
      tr('安装后可在 AGY Go 内点击「配置凭据」填写 API Key 或服务地址，保存后立即启用。', 'After install, tap "Configure credentials" in AGY Go to enter an API key or service URL; it takes effect once saved.'),
    PluginMobileCompat.oauth =>
      tr('远程 MCP / OAuth 插件，安装后点击「登录授权 OAuth」即可通过系统浏览器一键授权并自动挂载至聊天会话。', 'Remote MCP / OAuth plugin: after install, tap "Sign in (OAuth)" to authorize via the system browser and auto-mount it in chats.'),
    PluginMobileCompat.desktopNote =>
      tr('包含桌面端工具或侧边栏 Sidecar；在手机端仍可正常加载其 Skills 与 Rules 指导能力。', 'Includes desktop tools or a sidebar sidecar; its Skills and Rules guidance still loads fine on the phone.'),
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
    this.author = '',
    this.iconUrl = '',
    this.docsUrl = '',
    this.homepageUrl = '',
    this.repoUrl = '',
    this.keywords = const [],
    this.whatsIncluded = '',
    this.capabilities = const [],
    this.permissions = const [],
    this.suggestedPrompts = const [],
    this.fromLiveSync = false,
  });

  final String id;
  final String marketplace;
  final String displayName;
  final String zhSubtitle;
  final String description;

  /// Localized subtitle: English uses the official English [description],
  /// Chinese uses [zhSubtitle] falling back to [description].
  String get displaySubtitle =>
      isEnLocale ? description : (zhSubtitle.isNotEmpty ? zhSubtitle : description);
  final MarketplacePublisher publisher;
  final MarketplaceShelf shelf;
  final PluginMobileCompat mobileCompat;
  final bool featured;
  final String author;
  final String iconUrl;
  final String docsUrl;
  final String homepageUrl;
  final String repoUrl;
  final List<String> keywords;
  final String whatsIncluded;
  final List<String> capabilities;
  final List<String> permissions;
  final List<String> suggestedPrompts;
  final bool fromLiveSync;

  String get installTarget => '$id@$marketplace';
  String get cliCommand => 'agy plugin install $installTarget';

  /// Bundled offline WebP brand asset path when available in APK assets.
  String? get bundledIconAsset =>
      kBundledPluginIconIds.contains(id) ? 'assets/plugin_icons/$id.webp' : null;

  bool matchesQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return id.toLowerCase().contains(q) ||
        displayName.toLowerCase().contains(q) ||
        zhSubtitle.toLowerCase().contains(q) ||
        description.toLowerCase().contains(q) ||
        author.toLowerCase().contains(q) ||
        shelf.label.toLowerCase().contains(q) ||
        marketplace.toLowerCase().contains(q) ||
        keywords.any((k) => k.toLowerCase().contains(q));
  }

  MarketplacePluginEntry copyWith({
    String? displayName,
    String? zhSubtitle,
    String? description,
    MarketplaceShelf? shelf,
    PluginMobileCompat? mobileCompat,
    bool? featured,
    String? author,
    String? iconUrl,
    String? docsUrl,
    String? homepageUrl,
    String? repoUrl,
    List<String>? keywords,
    String? whatsIncluded,
    List<String>? capabilities,
    List<String>? permissions,
    List<String>? suggestedPrompts,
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
    author: author ?? this.author,
    iconUrl: iconUrl ?? this.iconUrl,
    docsUrl: docsUrl ?? this.docsUrl,
    homepageUrl: homepageUrl ?? this.homepageUrl,
    repoUrl: repoUrl ?? this.repoUrl,
    keywords: keywords ?? this.keywords,
    whatsIncluded: whatsIncluded ?? this.whatsIncluded,
    capabilities: capabilities ?? this.capabilities,
    permissions: permissions ?? this.permissions,
    suggestedPrompts: suggestedPrompts ?? this.suggestedPrompts,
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
    'author': author,
    'iconUrl': iconUrl,
    'docsUrl': docsUrl,
    'homepageUrl': homepageUrl,
    'repoUrl': repoUrl,
    'keywords': keywords,
    'whatsIncluded': whatsIncluded,
    'capabilities': capabilities,
    'permissions': permissions,
    'suggestedPrompts': suggestedPrompts,
    'fromLiveSync': fromLiveSync,
  };

  static MarketplacePluginEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = ((raw['id'] ?? raw['pluginId']) as String? ?? '').trim();
    if (id.isEmpty) return null;
    final marketplace = (raw['marketplace'] as String? ?? '').trim().isNotEmpty
        ? (raw['marketplace'] as String).trim()
        : kOfficialMarketplace;
    final displayName =
        ((raw['displayName'] ?? raw['name']) as String? ?? '').trim();
    List<String> strList(Object? v) {
      if (v is! List) return const [];
      return v
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    var iconUrl = ((raw['iconUrl'] ?? raw['logo']) as String? ?? '').trim();
    if (iconUrl.startsWith('/')) {
      iconUrl = 'https://antigravity.google$iconUrl';
    }
    return MarketplacePluginEntry(
      id: id,
      marketplace: marketplace,
      displayName: displayName.isNotEmpty ? displayName : _humanizeSlug(id),
      zhSubtitle: (raw['zhSubtitle'] as String? ?? '').trim(),
      description: (raw['description'] as String? ?? '').trim(),
      publisher: MarketplacePublisher.fromWire(
        (raw['publisher'] ?? raw['source']) as String?,
        marketplace: marketplace,
      ),
      shelf: MarketplaceShelf.fromWire(
        raw['shelf'] as String? ?? raw['category'] as String?,
        marketplace: marketplace,
      ),
      mobileCompat: PluginMobileCompat.fromWire(raw['mobileCompat'] as String?),
      featured: raw['featured'] == true,
      author: (raw['author'] as String? ?? '').trim(),
      iconUrl: iconUrl,
      docsUrl: (raw['docsUrl'] as String? ?? '').trim(),
      homepageUrl: ((raw['homepageUrl'] ?? raw['homepage']) as String? ?? '')
          .trim(),
      repoUrl: ((raw['repoUrl'] ?? raw['repository']) as String? ?? '').trim(),
      keywords: strList(raw['keywords']),
      whatsIncluded: (raw['whatsIncluded'] as String? ?? '').trim(),
      capabilities: strList(raw['capabilities']),
      permissions: strList(raw['permissions']),
      suggestedPrompts: strList(raw['suggestedPrompts']),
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
      return tr('GitHub / 远端', 'GitHub / Remote');
    }
    return source.isEmpty ? tr('本地', 'Local') : source;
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
    this.scopes = const [],
    this.transportType = 'http',
    this.authorized = false,
    this.expiresAt,
    this.hasRefreshToken = false,
    this.isCliAuth = false,
    this.cliLauncher,
    this.accountEmail = '',
  });

  final String serverKey;
  final String serverUrl;
  final String clientId;
  final List<String> scopes;
  final String transportType;
  final bool authorized;
  final DateTime? expiresAt;
  final bool hasRefreshToken;
  final bool isCliAuth;
  final PluginCliLauncherInfo? cliLauncher;
  final String accountEmail;

  bool get supportsCliOAuth => cliLauncher != null;

  bool get supportsRemoteMcpOAuth {
    if (isCliAuth) return false;
    final u = serverUrl.trim();
    if (u.contains(r'${')) return false;
    return u.startsWith('https://') ||
        u.startsWith('http://127.0.0.1') ||
        u.startsWith('http://localhost');
  }

  bool get supportsInAppOAuth => supportsRemoteMcpOAuth || supportsCliOAuth;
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

  bool get hasUnauthorizedOAuth => oauthServers.any((s) => !s.authorized);

  bool get needsSetup => missingRequiredVariables || hasUnauthorizedOAuth;
}

class PluginActionResult {
  const PluginActionResult({
    required this.ok,
    required this.message,
    this.stdout = '',
    this.stderr = '',
    this.needsCredentialSetup = false,
    this.pluginId = '',
    this.cancelled = false,
  });

  final bool ok;
  final String message;
  final String stdout;
  final String stderr;
  final bool needsCredentialSetup;
  final String pluginId;
  final bool cancelled;
}

/// Live progress snapshot for an in-flight `agy plugin install` operation,
/// displayed in `PluginMarketplaceView`, `PluginDetailPage`, and
/// `PluginCustomInstallCard` with a one-tap stop/cancel button.
class PluginInstallProgress {
  const PluginInstallProgress({
    required this.opId,
    required this.pluginKey,
    required this.displayName,
    required this.target,
    required this.stage,
    required this.startedAt,
    this.stepIndex = 1,
    this.totalSteps = 4,
    this.cancelling = false,
    this.logs = const [],
  });

  final String opId;
  final String pluginKey;
  final String displayName;
  final String target;
  final String stage;
  final DateTime startedAt;
  final int stepIndex;
  final int totalSteps;
  final bool cancelling;
  final List<String> logs;

  String get latestLog => logs.isNotEmpty ? logs.last : '';

  double? get fraction =>
      totalSteps > 0 ? (stepIndex / totalSteps).clamp(0.05, 0.95) : null;

  PluginInstallProgress copyWith({
    String? stage,
    int? stepIndex,
    int? totalSteps,
    bool? cancelling,
    List<String>? logs,
  }) => PluginInstallProgress(
    opId: opId,
    pluginKey: pluginKey,
    displayName: displayName,
    target: target,
    stage: stage ?? this.stage,
    startedAt: startedAt,
    stepIndex: stepIndex ?? this.stepIndex,
    totalSteps: totalSteps ?? this.totalSteps,
    cancelling: cancelling ?? this.cancelling,
    logs: logs ?? this.logs,
  );
}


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

/// Parses the official live JSON feed (`https://antigravity.google/api/marketplace`)
/// and merges real official logos, authors, descriptions, repo URLs, keywords,
/// and newly added plugins onto [baseline] while preserving curated Chinese
/// subtitles and mobile compatibility guidance.
List<MarketplacePluginEntry> parseOfficialMarketplaceApiJson(
  String rawJson, {
  List<MarketplacePluginEntry> baseline = kCuratedMarketplacePlugins,
}) {
  final byKey = <String, MarketplacePluginEntry>{
    for (final item in baseline) '${item.id}@${item.marketplace}': item,
  };
  final decoded = jsonDecode(rawJson);
  final rawList = decoded is List
      ? decoded
      : (decoded is Map && decoded['plugins'] is List
            ? decoded['plugins'] as List
            : const []);

  for (final raw in rawList) {
    final parsed = MarketplacePluginEntry.fromJson(raw);
    if (parsed == null || !_isValidDiscoveredPluginId(parsed.id)) continue;
    final key = '${parsed.id}@${parsed.marketplace}';
    final existing = byKey[key];
    if (existing != null) {
      byKey[key] = existing.copyWith(
        displayName: parsed.displayName.isNotEmpty
            ? parsed.displayName
            : existing.displayName,
        description: parsed.description.isNotEmpty
            ? parsed.description
            : existing.description,
        shelf: parsed.shelf,
        author: parsed.author.isNotEmpty ? parsed.author : existing.author,
        iconUrl: parsed.iconUrl.isNotEmpty ? parsed.iconUrl : existing.iconUrl,
        homepageUrl: parsed.homepageUrl.isNotEmpty
            ? parsed.homepageUrl
            : existing.homepageUrl,
        repoUrl: parsed.repoUrl.isNotEmpty ? parsed.repoUrl : existing.repoUrl,
        keywords: parsed.keywords.isNotEmpty
            ? parsed.keywords
            : existing.keywords,
        fromLiveSync: true,
      );
    } else {
      byKey[key] = parsed.copyWith(
        zhSubtitle: parsed.publisher == MarketplacePublisher.google
            ? tr('Google 官方新增插件', 'New Google official plugins')
            : tr('官方商店合作伙伴插件', 'Official store partner plugins'),
        docsUrl: parsed.docsUrl.isNotEmpty
            ? parsed.docsUrl
            : kOfficialMarketplaceDocsUrl,
        fromLiveSync: true,
      );
    }
  }
  return byKey.values.toList();
}

/// Ensures every plugin in [baseline] (e.g. newly added official plugins such
/// as `github`) is present even when hydrating an older cached marketplace list
/// from `SharedPreferences`.
List<MarketplacePluginEntry> mergeCuratedBaselineIntoCatalog(
  List<MarketplacePluginEntry> cached, {
  List<MarketplacePluginEntry> baseline = kCuratedMarketplacePlugins,
}) {
  final byKey = <String, MarketplacePluginEntry>{
    for (final item in baseline) '${item.id}@${item.marketplace}': item,
  };
  for (final item in cached) {
    final key = '${item.id}@${item.marketplace}';
    if (byKey.containsKey(key) && !item.fromLiveSync) {
      continue;
    }
    byKey[key] = item;
  }
  return byKey.values.toList();
}

/// Parses live official Google Antigravity Marketplace HTML
/// (`https://antigravity.google/docs/marketplace/`) and merges any newly
/// discovered Google/partner plugins (including official `data-plugin-logo`
/// image URLs) onto [baseline].
List<MarketplacePluginEntry> parseOfficialMarketplaceHtml(
  String html, {
  List<MarketplacePluginEntry> baseline = kCuratedMarketplacePlugins,
}) {
  final byKey = <String, MarketplacePluginEntry>{
    for (final item in baseline) '${item.id}@${item.marketplace}': item,
  };

  // Pattern 0: structured <article data-mp-card ...> cards with official logos
  final cardRe = RegExp(
    r'<article\b[^>]*data-mp-card[^>]*>[\s\S]*?</article>',
    caseSensitive: false,
  );
  for (final m in cardRe.allMatches(html)) {
    final card = m.group(0)!;
    final id = _readHtmlAttr(card, 'data-plugin-id');
    final mp = _readHtmlAttr(card, 'data-marketplace');
    if (id.isEmpty ||
        !_isValidDiscoveredPluginId(id) ||
        (mp != kOfficialMarketplace && mp != kPartnersMarketplace)) {
      continue;
    }
    final shelfWire = _readHtmlAttr(card, 'data-shelf');
    final featured = _readHtmlAttr(card, 'data-featured') == 'true';
    final logoM = RegExp(
      r'''<img\b[^>]*src="([^"]+)"[^>]*data-plugin-logo|<img\b[^>]*data-plugin-logo[^>]*src="([^"]+)"''',
      caseSensitive: false,
    ).firstMatch(card);
    var iconUrl = (logoM?.group(1) ?? logoM?.group(2) ?? '').trim();
    if (iconUrl.startsWith('/')) {
      iconUrl = 'https://antigravity.google$iconUrl';
    }
    final titleM = RegExp(
      r'<h3[^>]*class="[^"]*mp-card-title[^"]*"[^>]*>([\s\S]*?)</h3>',
      caseSensitive: false,
    ).firstMatch(card);
    final title = _stripHtmlTags(titleM?.group(1) ?? '').trim();
    final descM = RegExp(
      r'<p[^>]*class="[^"]*mp-card-desc[^"]*"[^>]*>([\s\S]*?)</p>',
      caseSensitive: false,
    ).firstMatch(card);
    final desc = _stripHtmlTags(descM?.group(1) ?? '').trim();

    final key = '$id@$mp';
    final existing = byKey[key];
    if (existing != null) {
      byKey[key] = existing.copyWith(
        displayName: title.isNotEmpty ? title : existing.displayName,
        description: desc.isNotEmpty ? desc : existing.description,
        iconUrl: iconUrl.isNotEmpty ? iconUrl : existing.iconUrl,
        shelf: shelfWire.isNotEmpty
            ? MarketplaceShelf.fromWire(shelfWire, marketplace: mp)
            : existing.shelf,
        featured: existing.featured || featured,
        fromLiveSync: true,
      );
    } else {
      byKey[key] = MarketplacePluginEntry(
        id: id,
        marketplace: mp,
        displayName: title.isNotEmpty ? title : _humanizeSlug(id),
        zhSubtitle: mp == kOfficialMarketplace ? 'Google 官方新增插件' : '官方商店新增合作伙伴插件',
        description: desc.isNotEmpty
            ? desc
            : 'Discovered live from the official Google Antigravity Marketplace ($mp).',
        publisher: mp == kOfficialMarketplace
            ? MarketplacePublisher.google
            : MarketplacePublisher.partner,
        shelf: MarketplaceShelf.fromWire(shelfWire, marketplace: mp),
        featured: featured,
        iconUrl: iconUrl,
        docsUrl: kOfficialMarketplaceDocsUrl,
        fromLiveSync: true,
      );
    }
  }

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

String _readHtmlAttr(String tag, String attr) {
  final m = RegExp(
    '$attr="([^"]*)"',
    caseSensitive: false,
  ).firstMatch(tag);
  return (m?.group(1) ?? '').trim();
}

String _stripHtmlTags(String html) => html
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&apos;', "'")
    .replaceAll(RegExp(r'\s+'), ' ');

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

/// Inspects an installed plugin's `mcp_config.json` (`.mcp.json` / `mcp.json`)
/// and `auth.json` to extract user-prompted credential variables, remote OAuth
/// MCP servers, and live authorization status.
Future<PluginCredentialSpec> inspectPluginCredentials({
  required String pluginId,
  required String pluginDir,
  required String globalConfigJsonPath,
  String globalMcpConfigPath = '',
  String homePath = '',
  PluginMobileCompat? mobileCompatHint,
}) async {
  final varsByName = <String, PluginCredentialVar>{};
  final oauthServers = <PluginOAuthServerInfo>[];
  final seenOAuthKeys = <String>{};

  final effectiveMcpPath = globalMcpConfigPath.trim().isNotEmpty
      ? globalMcpConfigPath.trim()
      : (globalConfigJsonPath.trim().endsWith('config.json')
            ? globalConfigJsonPath.trim().replaceFirst(
                RegExp(r'config\.json$'),
                'mcp_config.json',
              )
            : '');
  final effectiveHomePath = homePath.trim().isNotEmpty
      ? homePath.trim()
      : _inferHomeFromConfigPath(globalConfigJsonPath);

  pluginDir = pluginDir.trim();
  if (effectiveHomePath.isNotEmpty) {
    final cleanHome = effectiveHomePath.replaceAll(RegExp(r'/+$'), '');
    if (pluginDir.startsWith('/root/')) {
      pluginDir = '$cleanHome/${pluginDir.substring(6)}';
    } else if (pluginDir.isEmpty) {
      final candidate = '$cleanHome/.gemini/config/plugins/$pluginId';
      if (await Directory(candidate).exists()) {
        pluginDir = candidate;
      }
    }
  }

  final oauthTokens = await readMcpOAuthTokens(effectiveHomePath);
  final globalMcpJson = effectiveMcpPath.isNotEmpty
      ? await _readJsonFileSafe(effectiveMcpPath)
      : const <String, Object?>{};

  McpOAuthTokenRecord? findTokenForUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final direct = oauthTokens[trimmed];
    if (direct != null) return direct;
    final normalized = trimmed.replaceAll(RegExp(r'/+$'), '').toLowerCase();
    for (final kv in oauthTokens.entries) {
      if (kv.key.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase() ==
          normalized) {
        return kv.value;
      }
    }
    return null;
  }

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

  // 2. Inspect <pluginDir>/mcp_config.json, .mcp.json, and mcp.json
  final seenServerKeys = <String>{};
  for (final rel in const ['mcp_config.json', '.mcp.json', 'mcp.json']) {
    final mcpFile = File('$pluginDir/$rel');
    if (!await mcpFile.exists()) continue;
    final mcpJson = await _readJsonFileSafe(mcpFile.path);
    final servers = mcpJson['mcpServers'];
    if (servers is! Map) continue;
    for (final entry in servers.entries) {
      final serverKey = entry.key.toString().trim();
      if (serverKey.isEmpty || !seenServerKeys.add(serverKey)) continue;
      final server = entry.value;
      if (server is! Map) continue;

      final rawServerUrl =
          (server['serverUrl'] as String? ??
                  server['url'] as String? ??
                  server['httpUrl'] as String? ??
                  '')
              .trim();
      final serverUrl = expandPluginTemplateValue(
        rawServerUrl,
        savedValues,
      ).toString().trim();
      final transportType =
          ((server['type'] as String? ?? '').trim().toLowerCase() == 'sse')
              ? 'sse'
              : 'http';

      var serverHasVars = false;

      // Check explicit `variables` (array or map form; official plugins use
      // either `label` or `title` for the display label).
      final rawVars = server['variables'];
      if (rawVars is List) {
        for (final item in rawVars) {
          if (item is! Map) continue;
          final name = (item['name'] as String? ?? '').trim();
          if (name.isEmpty) continue;
          serverHasVars = true;
          final displayLabel =
              (item['label'] as String? ?? item['title'] as String? ?? '')
                  .trim();
          varsByName[name] = PluginCredentialVar(
            name: name,
            label: displayLabel.isNotEmpty ? displayLabel : name,
            description: (item['description'] as String? ?? '').trim(),
            helpUrl:
                (item['setupUrl'] as String? ??
                        item['helpUrl'] as String? ??
                        item['link'] as String? ??
                        item['url'] as String? ??
                        '')
                    .trim(),
            defaultValue: (item['default']?.toString() ?? '').trim(),
            secret:
                item['secret'] != false &&
                _looksSecretVarName(name, item['secret']),
            required: item['required'] != false && item['optional'] != true,
            serverKey: serverKey,
          );
        }
      } else if (rawVars is Map) {
        for (final kv in rawVars.entries) {
          final name = kv.key.toString().trim();
          if (name.isEmpty) continue;
          serverHasVars = true;
          final meta = kv.value is Map ? kv.value as Map : const {};
          final displayLabel =
              (meta['label'] as String? ?? meta['title'] as String? ?? '')
                  .trim();
          varsByName[name] = PluginCredentialVar(
            name: name,
            label: displayLabel.isNotEmpty ? displayLabel : name,
            description: (meta['description'] as String? ?? '').trim(),
            helpUrl:
                (meta['setupUrl'] as String? ??
                        meta['helpUrl'] as String? ??
                        meta['link'] as String? ??
                        meta['url'] as String? ??
                        '')
                    .trim(),
            defaultValue: (meta['default']?.toString() ?? '').trim(),
            secret: _looksSecretVarName(name, meta['secret']),
            required: meta['required'] != false && meta['optional'] != true,
            serverKey: serverKey,
          );
        }
      }

      // Also scan ${VAR_NAME} (including mixed-case like ${LookerFQDN}) placeholders.
      final serialized = jsonEncode(server);
      for (final m in RegExp(
        r'\$\{([A-Za-z][A-Za-z0-9_]{1,63})\}',
      ).allMatches(serialized)) {
        final varName = m.group(1)!;
        if (varName == 'PLUGIN_ROOT' ||
            varName == 'PLUGIN_DATA' ||
            varName == 'HOME' ||
            varName == 'PWD') {
          continue;
        }
        serverHasVars = true;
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

      // Check explicit or implicit OAuth 2.1 declaration.
      // Per official Antigravity MCP docs, remote HTTPS servers supporting
      // MCP OAuth 2.1 auto-discovery (e.g. Cloudflare, Linear, Figma, Notion)
      // declare only `serverUrl` without an explicit `oauth` block.
      final rawOAuth = server['oauth'];
      final explicitOAuthDisabled =
          rawOAuth == false ||
          (rawOAuth is Map && rawOAuth['enabled'] == false);
      final explicitOAuthEnabled =
          rawOAuth == true || (rawOAuth is Map && rawOAuth['enabled'] != false);

      final headers = server['headers'];
      final hasStaticAuthHeader =
          headers is Map &&
          headers.entries.any((h) {
            final hk = h.key.toString().toLowerCase();
            final hv = (h.value?.toString() ?? '').trim();
            return hv.isNotEmpty &&
                (hk == 'authorization' ||
                    hk == 'x-api-key' ||
                    hk == 'api-key' ||
                    hk == 'apikey' ||
                    hk == 'x-auth-token');
          });
      final authProviderType = (server['authProviderType'] as String? ?? '')
          .trim()
          .toLowerCase();
      final isResolvedRemoteUrl =
          !serverUrl.contains(r'${') &&
          (serverUrl.startsWith('https://') ||
              serverUrl.startsWith('http://127.0.0.1') ||
              serverUrl.startsWith('http://localhost'));
      final implicitRemoteOAuth =
          !explicitOAuthDisabled &&
          isResolvedRemoteUrl &&
          !hasStaticAuthHeader &&
          authProviderType != 'google_credentials' &&
          ((!serverHasVars && mobileCompatHint != PluginMobileCompat.full) ||
              (serverHasVars &&
                  mobileCompatHint == PluginMobileCompat.oauth));

      if (explicitOAuthEnabled || implicitRemoteOAuth) {
        final oauthMap = rawOAuth is Map ? rawOAuth : const <Object?, Object?>{};
        final scopes = <String>[];
        if (oauthMap['scopes'] is List) {
          for (final s in oauthMap['scopes'] as List) {
            final str = s?.toString().trim() ?? '';
            if (str.isNotEmpty) scopes.add(str);
          }
        }
        final expandedClientId = expandPluginTemplateValue(
          (oauthMap['clientId'] as String? ??
                  oauthMap['client_id'] as String? ??
                  '')
              .trim(),
          savedValues,
        ).toString().trim();
        final effectiveClientId =
            expandedClientId.contains(r'${') ? '' : expandedClientId;
        final tokenRec = findTokenForUrl(serverUrl);
        final inGlobalMcp = hasAuthorizedPluginMcpInConfig(
          globalMcpJson: globalMcpJson,
          pluginId: pluginId,
          serverKey: serverKey,
          serverUrl: serverUrl,
        );
        final authorized =
            (tokenRec != null &&
                tokenRec.hasAccessToken &&
                (!tokenRec.isExpired || tokenRec.hasRefreshToken)) ||
            inGlobalMcp;
        if (seenOAuthKeys.add(serverKey.toLowerCase())) {
          oauthServers.add(
            PluginOAuthServerInfo(
              serverKey: serverKey,
              serverUrl: serverUrl,
              clientId: effectiveClientId,
              scopes: scopes,
              transportType: transportType,
              authorized: authorized,
              expiresAt: tokenRec?.expiry,
              hasRefreshToken: tokenRec?.hasRefreshToken ?? false,
            ),
          );
        }
      }
    }
  }

  // 3. Discover official CLI-backed plugin launcher scripts (e.g. Google
  // Workspace gdrive/gmail/gdocs/gsheets/gslides/gcalendar).
  final cliLauncher = await discoverPluginCliLauncher(
    pluginId: pluginId,
    pluginDir: pluginDir,
  );
  if (cliLauncher != null && effectiveHomePath.isNotEmpty) {
    await syncCliPluginBinaryLayout(
      launcher: cliLauncher,
      homePath: effectiveHomePath,
    );
  }

  // 4. Inspect <pluginDir>/auth.json (API key and OAuth providers).
  // Supports official Map-form `{"providers": {"google": {...}}}`, List-form
  // `{"providers": [...]}`, and flat single-provider objects.
  final authFile = File('$pluginDir/auth.json');
  if (await authFile.exists()) {
    final authJson = await _readJsonFileSafe(authFile.path);
    final providers = <(String, Map<Object?, Object?>)>[];
    final rawProviders = authJson['providers'];
    if (rawProviders is Map) {
      for (final kv in rawProviders.entries) {
        if (kv.value is Map) {
          providers.add((kv.key.toString().trim(), kv.value as Map));
        }
      }
    } else if (rawProviders is List) {
      for (final p in rawProviders) {
        if (p is Map) providers.add(('', p));
      }
    } else if (authJson.isNotEmpty) {
      providers.add(('', authJson));
    }

    for (final (providerKey, p) in providers) {
      final type = (p['type'] as String? ?? '').trim().toLowerCase();
      final oauth2Node = p['oauth2'] is Map ? p['oauth2'] as Map : p;
      final clientId =
          (oauth2Node['clientId'] as String? ??
                  oauth2Node['client_id'] as String? ??
                  p['clientId'] as String? ??
                  p['client_id'] as String? ??
                  '')
              .trim();
      final clientSecret =
          (oauth2Node['clientSecret'] as String? ??
                  oauth2Node['client_secret'] as String? ??
                  p['clientSecret'] as String? ??
                  p['client_secret'] as String? ??
                  '')
              .trim();
      final authUrl =
          (oauth2Node['authorizeUrl'] as String? ??
                  oauth2Node['authUrl'] as String? ??
                  oauth2Node['authorizationUrl'] as String? ??
                  oauth2Node['authorization_endpoint'] as String? ??
                  p['authorizeUrl'] as String? ??
                  p['authUrl'] as String? ??
                  p['authorizationUrl'] as String? ??
                  p['authorization_endpoint'] as String? ??
                  '')
              .trim();
      final scopes = <String>[];
      final rawScopes = oauth2Node['scopes'] ?? p['scopes'];
      if (rawScopes is List) {
        for (final s in rawScopes) {
          final str = s?.toString().trim() ?? '';
          if (str.isNotEmpty) scopes.add(str);
        }
      }

      final isOAuthProvider =
          type == 'oauth' ||
          type == 'oauth2' ||
          p['oauth2'] is Map ||
          clientId.isNotEmpty ||
          authUrl.isNotEmpty;
      if (isOAuthProvider) {
        if (cliLauncher != null) {
          final enrichedLauncher = PluginCliLauncherInfo(
            pluginId: cliLauncher.pluginId,
            pluginDir: cliLauncher.pluginDir,
            pluginDirName: cliLauncher.pluginDirName,
            toolName: cliLauncher.toolName,
            scriptPath: cliLauncher.scriptPath,
            cliVersion: cliLauncher.cliVersion,
            baseUrl: cliLauncher.baseUrl,
            oauthClientId: clientId,
            oauthClientSecret: clientSecret,
            oauthScopes: scopes,
          );
          final tokenStatus = await readCliPluginTokenStatus(
            homePath: effectiveHomePath,
            pluginDirName: cliLauncher.pluginDirName,
          );
          final key = cliLauncher.toolName.isNotEmpty
              ? cliLauncher.toolName
              : (providerKey.isNotEmpty ? providerKey : pluginId);
          if (key.isNotEmpty && seenOAuthKeys.add(key.toLowerCase())) {
            oauthServers.add(
              PluginOAuthServerInfo(
                serverKey: key,
                clientId: clientId,
                scopes: scopes,
                authorized: tokenStatus.authenticated,
                expiresAt: tokenStatus.expiry,
                hasRefreshToken: tokenStatus.hasRefreshToken,
                isCliAuth: true,
                cliLauncher: enrichedLauncher,
                accountEmail: tokenStatus.email,
              ),
            );
          }
          continue;
        }

        final key =
            (p['name'] as String? ??
                    p['id'] as String? ??
                    (providerKey.isNotEmpty ? providerKey : pluginId))
                .trim();
        final serverUrl = (p['serverUrl'] as String? ?? '').trim();
        final tokenRec = findTokenForUrl(serverUrl);
        if (key.isNotEmpty && seenOAuthKeys.add(key.toLowerCase())) {
          oauthServers.add(
            PluginOAuthServerInfo(
              serverKey: key,
              serverUrl: serverUrl,
              clientId: clientId,
              scopes: scopes,
              authorized: tokenRec != null && tokenRec.hasAccessToken,
              expiresAt: tokenRec?.expiry,
              hasRefreshToken: tokenRec?.hasRefreshToken ?? false,
              isCliAuth: serverUrl.isEmpty,
            ),
          );
        }
        continue;
      }

      if (p['env'] is Map) {
        final envMap = p['env'] as Map;
        final desc = (p['description'] as String? ?? '').trim();
        final helpUrl =
            (p['setupUrl'] as String? ??
                    p['helpUrl'] as String? ??
                    p['url'] as String? ??
                    '')
                .trim();
        final required = p['optional'] != true && p['required'] != false;
        final explicitLabel = (p['label'] as String? ?? '').trim();
        for (final envKeyRaw in envMap.keys) {
          final envName = envKeyRaw.toString().trim();
          if (envName.isEmpty) continue;
          final label = explicitLabel.isNotEmpty
              ? explicitLabel
              : (providerKey.isNotEmpty ? '$providerKey ($envName)' : envName);
          varsByName.putIfAbsent(
            envName,
            () => PluginCredentialVar(
              name: envName,
              label: label,
              description: desc,
              helpUrl: helpUrl,
              secret: _looksSecretVarName(envName, p['secret']),
              required: required,
            ),
          );
        }
        continue;
      }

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
              (p['setupUrl'] as String? ??
                      p['helpUrl'] as String? ??
                      p['url'] as String? ??
                      '')
                  .trim(),
          secret: _looksSecretVarName(name, p['secret']),
          required: p['optional'] != true && p['required'] != false,
        ),
      );
    }
  }

  // 5. Fallback for CLI-backed OAuth plugins (e.g. Google Workspace CLI tools)
  // even when auth.json is absent or omitted.
  if (oauthServers.isEmpty && cliLauncher != null) {
    final tokenStatus = await readCliPluginTokenStatus(
      homePath: effectiveHomePath,
      pluginDirName: cliLauncher.pluginDirName,
    );
    oauthServers.add(
      PluginOAuthServerInfo(
        serverKey: cliLauncher.toolName.isNotEmpty
            ? cliLauncher.toolName
            : pluginId,
        authorized: tokenStatus.authenticated,
        expiresAt: tokenStatus.expiry,
        hasRefreshToken: tokenStatus.hasRefreshToken,
        isCliAuth: true,
        cliLauncher: cliLauncher,
        accountEmail: tokenStatus.email,
      ),
    );
  } else if (oauthServers.isEmpty &&
      varsByName.isEmpty &&
      mobileCompatHint == PluginMobileCompat.oauth) {
    final dirName = pluginDir
        .replaceAll(RegExp(r'/+$'), '')
        .split('/')
        .where((s) => s.isNotEmpty)
        .lastOrNull ??
        pluginId;
    final tokenStatus = await readCliPluginTokenStatus(
      homePath: effectiveHomePath,
      pluginDirName: dirName,
    );
    oauthServers.add(
      PluginOAuthServerInfo(
        serverKey: pluginId,
        authorized: tokenStatus.authenticated,
        expiresAt: tokenStatus.expiry,
        hasRefreshToken: tokenStatus.hasRefreshToken,
        isCliAuth: true,
        accountEmail: tokenStatus.email,
      ),
    );
  }

  return PluginCredentialSpec(
    pluginId: pluginId,
    pluginDir: pluginDir,
    variables: varsByName.values.toList(),
    oauthServers: oauthServers,
    savedValues: savedValues,
  );
}

String _inferHomeFromConfigPath(String configPath) {
  final idx = configPath.indexOf('/.gemini/');
  if (idx <= 0) return '';
  return configPath.substring(0, idx);
}

bool _looksSecretVarName(String name, Object? explicitSecret) {
  if (explicitSecret is bool) return explicitSecret;
  final upper = name.toUpperCase();
  if (upper.endsWith('_URL') ||
      upper.endsWith('_HOST') ||
      upper.endsWith('_FQDN') ||
      upper.endsWith('FQDN') ||
      upper.endsWith('_ENVIRONMENT') ||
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
    final home = _inferHomeFromConfigPath(globalConfigJsonPath);
    final dirName = pluginDir
        .replaceAll(RegExp(r'/+$'), '')
        .split('/')
        .where((s) => s.isNotEmpty)
        .lastOrNull ??
        pluginId;
    final pluginDataDir = home.isNotEmpty
        ? '$home/.gemini/antigravity-cli/plugin_data/$dirName'
        : '$pluginDir/.data';

    final globalMcp = await _readJsonFileSafe(globalMcpConfigPath);
    final mcpServers = globalMcp['mcpServers'] is Map
        ? Map<String, Object?>.from(globalMcp['mcpServers'] as Map)
        : <String, Object?>{};
    var mutated = false;

    final expansionMap = <String, String>{
      ...cleaned,
      'PLUGIN_ROOT': pluginDir,
      'PLUGIN_DATA': pluginDataDir,
    };

    final seenKeys = <String>{};
    for (final rel in const ['mcp_config.json', '.mcp.json', 'mcp.json']) {
      final pluginMcpFile = File('$pluginDir/$rel');
      if (!await pluginMcpFile.exists()) continue;
      final pluginMcp = await _readJsonFileSafe(pluginMcpFile.path);
      final pluginServers = pluginMcp['mcpServers'];
      if (pluginServers is! Map || pluginServers.isEmpty) continue;

      for (final kv in pluginServers.entries) {
        final serverKey = kv.key.toString().trim();
        if (serverKey.isEmpty || !seenKeys.add(serverKey) || kv.value is! Map) {
          continue;
        }
        final namespacedKey = '${pluginId}_$serverKey';
        final expanded = expandPluginTemplateValue(kv.value, expansionMap);
        if (expanded is Map) {
          final serverMap = Map<String, Object?>.from(expanded);
          // Skip persisting a server whose URL/headers still contain unresolved
          // `${VAR}` placeholders (e.g. hybrid OAuth plugins awaiting further input).
          final expandedUrl =
              (serverMap['serverUrl'] as String? ??
                      serverMap['url'] as String? ??
                      serverMap['httpUrl'] as String? ??
                      '')
                  .trim();
          if (expandedUrl.contains(r'${')) continue;
          final rawOAuth = (kv.value as Map)['oauth'];
          final requiresOAuth =
              rawOAuth == true ||
              (rawOAuth is Map && rawOAuth['enabled'] != false);
          final headers = serverMap['headers'];
          final hasAuthHeader =
              headers is Map &&
              headers.keys.any(
                (k) => k.toString().toLowerCase() == 'authorization',
              );
          if (requiresOAuth && !hasAuthHeader) continue;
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
          mutated = true;
        }
      }
    }
    if (mutated) {
      globalMcp['mcpServers'] = mcpServers;
      await _writeJsonFileSafe(globalMcpConfigPath, globalMcp);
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
    this.activeInstalls = const {},
    this.syncedFromLive = false,
    this.lastSyncedAt,
    this.lastSyncError,
  });

  final List<MarketplacePluginEntry> catalog;
  final List<CliInstalledPlugin> cliInstalled;
  final bool syncingCatalog;
  final bool syncingInstalled;
  final Set<String> busyIds;
  final Map<String, PluginInstallProgress> activeInstalls;
  final bool syncedFromLive;
  final DateTime? lastSyncedAt;
  final String? lastSyncError;

  Map<String, CliInstalledPlugin> get cliInstalledById => {
    for (final p in cliInstalled) p.name.toLowerCase(): p,
  };

  PluginInstallProgress? installProgressFor(String pluginId) =>
      activeInstalls[pluginId.trim().toLowerCase()];

  PluginMarketplaceState copyWith({
    List<MarketplacePluginEntry>? catalog,
    List<CliInstalledPlugin>? cliInstalled,
    bool? syncingCatalog,
    bool? syncingInstalled,
    Set<String>? busyIds,
    Map<String, PluginInstallProgress>? activeInstalls,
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
    activeInstalls: activeInstalls ?? this.activeInstalls,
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
  static const _kCacheCatalog = 'agy.marketplaceCatalog.v2';
  static const _kCacheTimestampMs = 'agy.marketplaceCatalogTs.v2';
  static const _cacheTtl = Duration(hours: 24);
  static const _maxInstallLogs = 80;

  RuntimeChannel get _runtimeChannel => ref.read(runtimeChannelProvider);

  int _opSeq = 0;
  final Set<String> _cancelledOpIds = <String>{};
  StreamSubscription<RuntimePluginCmdLogEvent>? _cmdLogSub;

  @override
  PluginMarketplaceState build() {
    _cmdLogSub?.cancel();
    _cmdLogSub = ref
        .read(pluginCmdLogControllerProvider)
        .stream
        .listen(_onPluginCmdLog);
    ref.onDispose(() {
      unawaited(_cmdLogSub?.cancel());
      _cmdLogSub = null;
    });
    unawaited(_hydrateCacheThenRefresh());
    return const PluginMarketplaceState();
  }

  void _onPluginCmdLog(RuntimePluginCmdLogEvent event) {
    if (!ref.mounted) return;
    final clean = stripAnsiEscapes(event.line).trim();
    if (clean.isEmpty) return;
    final existingEntry = state.activeInstalls.entries
        .cast<MapEntry<String, PluginInstallProgress>?>()
        .firstWhere(
          (e) => e?.value.opId == event.opId,
          orElse: () => null,
        );
    if (existingEntry == null) return;
    final cur = existingEntry.value;
    final nextLogs = List<String>.from(cur.logs)..add(clean);
    if (nextLogs.length > _maxInstallLogs) {
      nextLogs.removeRange(0, nextLogs.length - _maxInstallLogs);
    }
    final inferredStage = _inferStageFromInstallLog(clean, cur);
    final nextMap = Map<String, PluginInstallProgress>.from(
      state.activeInstalls,
    );
    nextMap[existingEntry.key] = cur.copyWith(
      logs: nextLogs,
      stage: cur.cancelling ? cur.stage : (inferredStage ?? cur.stage),
    );
    state = state.copyWith(activeInstalls: nextMap);
  }

  String? _inferStageFromInstallLog(String line, PluginInstallProgress cur) {
    final lower = line.toLowerCase();
    if (lower.contains('cloning') ||
        lower.contains('downloading') ||
        lower.contains('fetching')) {
      return tr('正在下载插件仓库与资源…', 'Downloading plugin repo and resources…');
    }
    if (lower.contains('unpack') ||
        lower.contains('extract') ||
        lower.contains('installing')) {
      return tr('正在解压并写入插件目录…', 'Extracting and writing to the plugin directory…');
    }
    if (lower.contains('verif') || lower.contains('validat')) {
      return tr('正在校验插件清单与配置…', 'Verifying plugin manifest and config…');
    }
    return null;
  }

  void _setInstallProgress(String key, PluginInstallProgress progress) {
    if (!ref.mounted) return;
    final next = Map<String, PluginInstallProgress>.from(state.activeInstalls);
    next[key] = progress;
    state = state.copyWith(activeInstalls: next);
  }

  void _updateInstallProgress(
    String key, {
    String? stage,
    int? stepIndex,
    bool? cancelling,
    String? appendLog,
  }) {
    if (!ref.mounted) return;
    final cur = state.activeInstalls[key];
    if (cur == null) return;
    List<String>? nextLogs;
    if (appendLog != null && appendLog.trim().isNotEmpty) {
      nextLogs = List<String>.from(cur.logs)..add(appendLog.trim());
      if (nextLogs.length > _maxInstallLogs) {
        nextLogs.removeRange(0, nextLogs.length - _maxInstallLogs);
      }
    }
    final next = Map<String, PluginInstallProgress>.from(state.activeInstalls);
    next[key] = cur.copyWith(
      stage: stage,
      stepIndex: stepIndex,
      cancelling: cancelling,
      logs: nextLogs,
    );
    state = state.copyWith(activeInstalls: next);
  }

  void _clearInstallProgress(String key) {
    if (!ref.mounted) return;
    if (!state.activeInstalls.containsKey(key)) return;
    final next = Map<String, PluginInstallProgress>.from(state.activeInstalls)
      ..remove(key);
    state = state.copyWith(activeInstalls: next);
  }

  /// Requests immediate cancellation of an in-flight plugin installation by
  /// either its lowercase plugin key or its `opId`.
  Future<void> cancelPluginInstall(String pluginKeyOrOpId) async {
    final clean = pluginKeyOrOpId.trim().toLowerCase();
    if (clean.isEmpty) return;
    MapEntry<String, PluginInstallProgress>? target =
        state.activeInstalls.containsKey(clean)
            ? MapEntry(clean, state.activeInstalls[clean]!)
            : state.activeInstalls.entries
                  .cast<MapEntry<String, PluginInstallProgress>?>()
                  .firstWhere(
                    (e) => e?.value.opId.toLowerCase() == clean,
                    orElse: () => null,
                  );
    if (target == null) return;
    final opId = target.value.opId;
    _cancelledOpIds.add(opId);
    _updateInstallProgress(
      target.key,
      stage: tr('正在停止安装…', 'Stopping install…'),
      cancelling: true,
      appendLog: tr('正在停止安装进程…', 'Stopping install process…'),
    );
    await _runtimeChannel.cancelPluginCommand(opId: opId);
  }

  Future<void> _hydrateCacheThenRefresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString(_kCacheCatalog);
      final cachedTs = prefs.getInt(_kCacheTimestampMs);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final parsed = parseMarketplaceJson(cachedRaw);
        if (parsed.isNotEmpty && ref.mounted) {
          final merged = mergeCuratedBaselineIntoCatalog(parsed);
          state = state.copyWith(
            catalog: merged,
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

  /// Syncs the official Google Antigravity Marketplace catalog online from
  /// `https://antigravity.google/api/marketplace` (falling back to docs HTML)
  /// and merges updates onto the curated baseline.
  Future<bool> syncCatalog({bool force = false}) async {
    if (state.syncingCatalog) return false;
    state = state.copyWith(syncingCatalog: true, clearSyncError: true);
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      List<MarketplacePluginEntry>? merged;

      // Primary: official structured JSON feed used by antigravity.google
      try {
        final apiReq = await client.getUrl(Uri.parse(kOfficialMarketplaceApiUrl));
        apiReq.headers.set(HttpHeaders.acceptHeader, 'application/json');
        apiReq.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
        apiReq.headers.set(
          HttpHeaders.userAgentHeader,
          'AGY-Go/1.0 (Android; Antigravity CLI Client)',
        );
        final apiResp = await apiReq.close().timeout(const Duration(seconds: 12));
        if (apiResp.statusCode == 200) {
          final rawJson = await apiResp.transform(utf8.decoder).join();
          final parsed = parseOfficialMarketplaceApiJson(rawJson);
          if (parsed.isNotEmpty) merged = parsed;
        } else {
          await apiResp.drain<void>();
        }
      } catch (_) {}

      // Fallback: official Marketplace docs HTML
      if (merged == null) {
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
        merged = parseOfficialMarketplaceHtml(body);
      }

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
          lastSyncError: force ? tr('在线同步官方目录失败（已保留内置目录）：$e', 'Failed to sync the official catalog online (built-in catalog kept): $e') : null,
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
    String? displayName,
    PluginMobileCompat? mobileCompatHint,
  }) async {
    final target = normalizePluginInstallTarget(rawTarget);
    if (target.isEmpty) {
      return PluginActionResult(
        ok: false,
        message: tr('请输入有效的插件 ID、GitHub 链接或本地目录', 'Enter a valid plugin ID, GitHub link or local directory'),
      );
    }

    final busyKey = (knownId ?? _inferPluginIdFromTarget(target)).toLowerCase();
    final catalogEntry = state.catalog.cast<MarketplacePluginEntry?>().firstWhere(
      (e) => e?.id.toLowerCase() == busyKey,
      orElse: () => null,
    );
    final label = (displayName?.trim().isNotEmpty == true)
        ? displayName!.trim()
        : (catalogEntry?.displayName ?? (knownId ?? _inferPluginIdFromTarget(target)));
    final isOfficial =
        !target.startsWith('http://') &&
        !target.startsWith('https://') &&
        !target.startsWith('/') &&
        !target.startsWith('~') &&
        !target.startsWith('.');
    final isBundledGitHub = isBundledGitHubInstallTarget(
      target,
      knownId: knownId,
    );
    final settings = ref.read(settingsProvider);
    if (isOfficial &&
        !isBundledGitHub &&
        settings.authMode == LocalAuthMode.geminiApiKey) {
      return PluginActionResult(
        ok: false,
        message:
            tr('官方插件商店需要 Google 账号 OAuth 登录（当前为 API Key 模式，请先切换登录方式，或改用 GitHub 链接安装）', 'The official plugin store requires Google OAuth sign-in (currently in API key mode). Switch sign-in method first, or install from a GitHub link.'),
      );
    }

    final opId = 'install-${++_opSeq}-${DateTime.now().millisecondsSinceEpoch}';
    bool isCancelled([Map<String, Object?>? res]) =>
        _cancelledOpIds.contains(opId) || res?['cancelled'] == true;

    _setBusy(busyKey, true);
    _setInstallProgress(
      busyKey,
      PluginInstallProgress(
        opId: opId,
        pluginKey: busyKey,
        displayName: label,
        target: target,
        stage: tr('正在连接并调用 agy plugin install…', 'Connecting and running agy plugin install…'),
        startedAt: DateTime.now(),
        stepIndex: 1,
        totalSteps: 4,
        logs: ['开始安装 $label ($target)'],
      ),
    );
    try {
      var exitCode = -1;
      var stdout = '';
      var stderr = '';
      var combined = '';
      var installedViaBundledGitHub = false;

      if (!(isBundledGitHub &&
          settings.authMode == LocalAuthMode.geminiApiKey)) {
        _updateInstallProgress(
          busyKey,
          stage: tr('正在下载并安装插件包…', 'Downloading and installing plugin package…'),
          stepIndex: 2,
        );
        var res = await _runtimeChannel.runPluginCommand(
          ['install', target],
          timeoutSeconds: 180,
          opId: opId,
        );
        if (isCancelled(res)) {
          return PluginActionResult(
            ok: false,
            cancelled: true,
            message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
            pluginId: busyKey,
          );
        }
        if (res['unsupported'] == true && !isBundledGitHub) {
          return PluginActionResult(
            ok: false,
            message: tr('当前平台不支持调用本地 agy CLI 安装插件', 'This platform can\'t run the local agy CLI to install plugins'),
          );
        }
        if (res['unsupported'] != true) {
          exitCode = (res['exitCode'] as num?)?.toInt() ?? -1;
          stdout = stripAnsiEscapes(res['stdout'] as String? ?? '').trim();
          stderr = stripAnsiEscapes(res['stderr'] as String? ?? '').trim();
          combined = '$stdout\n$stderr'.trim();

          // If `id@antigravity-plugins-official` fails with an unknown-marketplace
          // or not-found error, retry once using the bare plugin ID (skipping
          // the redundant retry for `github`, which has a built-in fallback).
          if (exitCode != 0 &&
              !isBundledGitHub &&
              !isCancelled() &&
              target.endsWith('@$kOfficialMarketplace')) {
            final lowErr = combined.toLowerCase();
            if (lowErr.contains('not found') ||
                lowErr.contains('unknown marketplace') ||
                lowErr.contains('no marketplace') ||
                lowErr.contains('invalid marketplace')) {
              final bareId = target.split('@').first.trim();
              if (bareId.isNotEmpty) {
                _updateInstallProgress(
                  busyKey,
                  stage: tr('目录未命中，正在尝试短 ID 重试安装…', 'Not found in catalog, retrying with the short ID…'),
                  stepIndex: 2,
                  appendLog: '尝试使用短 ID 重试：agy plugin install $bareId',
                );
                final retryRes = await _runtimeChannel.runPluginCommand(
                  ['install', bareId],
                  timeoutSeconds: 180,
                  opId: opId,
                );
                if (isCancelled(retryRes)) {
                  return PluginActionResult(
                    ok: false,
                    cancelled: true,
                    message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
                    pluginId: busyKey,
                  );
                }
                final retryCode = (retryRes['exitCode'] as num?)?.toInt() ?? -1;
                if (retryCode == 0) {
                  res = retryRes;
                  exitCode = 0;
                  stdout = stripAnsiEscapes(retryRes['stdout'] as String? ?? '')
                      .trim();
                  stderr = stripAnsiEscapes(retryRes['stderr'] as String? ?? '')
                      .trim();
                  combined = '$stdout\n$stderr'.trim();
                }
              }
            }
          }
        }
      }

      if (isCancelled()) {
        return PluginActionResult(
          ok: false,
          cancelled: true,
          message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
          pluginId: busyKey,
        );
      }

      // Google's official `github` plugin currently ships only inside
      // Antigravity Desktop / Remote Agents and is not published in `agy`
      // CLI's `antigravity-plugins-official` marketplace. When upstream install
      // reports not-found (or in API Key mode), stage AGY Go's built-in
      // official-compatible GitHub plugin (GitHub Remote MCP + gh launcher)
      // and install it via `agy plugin install <local-dir>` (with direct
      // filesystem fallback).
      if (exitCode != 0 && isBundledGitHub) {
        final lowErr = combined.toLowerCase();
        final shouldFallback =
            settings.authMode == LocalAuthMode.geminiApiKey ||
            combined.isEmpty ||
            lowErr.contains('not found') ||
            lowErr.contains('unknown marketplace') ||
            lowErr.contains('no marketplace') ||
            lowErr.contains('invalid marketplace');
        if (shouldFallback) {
          final cfgBefore = ref.read(agyConfigProvider);
          final homePath = _resolveHomePath(cfgBefore).replaceAll(
            RegExp(r'/+$'),
            '',
          );
          if (homePath.isNotEmpty) {
            final stagingDir =
                '$homePath/.gemini/tmp/agy-go-bundled-plugins/$kBundledGitHubPluginId';
            _updateInstallProgress(
              busyKey,
              stage: tr('正在部署 AGY Go 内置 GitHub 插件…', 'Deploying the AGY Go built-in GitHub plugin…'),
              stepIndex: 2,
              appendLog: tr('正在释放内置 GitHub Remote MCP 插件清单…', 'Extracting the built-in GitHub Remote MCP plugin manifest…'),
            );
            try {
              await stageBundledGitHubPlugin(stagingDir);
              if (isCancelled()) {
                return PluginActionResult(
                  ok: false,
                  cancelled: true,
                  message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
                  pluginId: busyKey,
                );
              }
              final localRes = await _runtimeChannel.runPluginCommand(
                ['install', stagingDir],
                timeoutSeconds: 120,
                opId: opId,
              );
              if (isCancelled(localRes)) {
                return PluginActionResult(
                  ok: false,
                  cancelled: true,
                  message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
                  pluginId: busyKey,
                );
              }
              final localCode = localRes['unsupported'] == true
                  ? -1
                  : ((localRes['exitCode'] as num?)?.toInt() ?? -1);
              if (localCode == 0) {
                exitCode = 0;
                stdout = stripAnsiEscapes(localRes['stdout'] as String? ?? '')
                    .trim();
                stderr = stripAnsiEscapes(localRes['stderr'] as String? ?? '')
                    .trim();
                combined = '$stdout\n$stderr'.trim();
                installedViaBundledGitHub = true;
              } else {
                // Direct global plugin staging per official Antigravity docs
                // (`~/.gemini/config/plugins/github/`).
                await installBundledGitHubPluginDirect(
                  homePath: homePath,
                  globalConfigJsonPath: cfgBefore.globalConfigJsonPath,
                );
                exitCode = 0;
                stdout = 'Installed bundled GitHub plugin (Remote MCP + gh CLI)';
                stderr = '';
                combined = stdout;
                installedViaBundledGitHub = true;
              }
            } finally {
              try {
                final dir = Directory(stagingDir);
                if (await dir.exists()) {
                  await dir.delete(recursive: true);
                }
              } catch (_) {}
            }
          }
        }
      }

      if (isCancelled()) {
        return PluginActionResult(
          ok: false,
          cancelled: true,
          message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
          pluginId: busyKey,
        );
      }

      if (exitCode != 0) {
        return PluginActionResult(
          ok: false,
          message: _summarizeCliError(
            combined,
            fallback: tr('插件安装失败（退出码 $exitCode）', 'Plugin install failed (exit code $exitCode)'),
          ),
          stdout: stdout,
          stderr: stderr,
        );
      }

      _updateInstallProgress(
        busyKey,
        stage: tr('正在刷新已安装插件清单…', 'Refreshing the installed plugin list…'),
        stepIndex: 3,
      );
      await Future.wait([
        refreshInstalledFromCli(),
        ref.read(agyConfigProvider.notifier).refresh(),
      ]).timeout(const Duration(seconds: 15), onTimeout: () => const []);

      final lower = combined.toLowerCase();
      final cliNeedsCreds =
          lower.contains('disabled until its mcp') ||
          lower.contains('variables') ||
          lower.contains('configured');
      final resolvedId = installedViaBundledGitHub
          ? kBundledGitHubPluginId
          : (_inferPluginIdFromInstallOutput(stdout) ??
                (knownId ?? _inferPluginIdFromTarget(target)));

      // Inspect newly installed plugin files to detect OAuth or required vars
      // so OAuth / API-key plugins immediately prompt configuration after install.
      _updateInstallProgress(
        busyKey,
        stage: tr('正在校验插件凭据与 MCP 依赖…', 'Verifying plugin credentials and MCP dependencies…'),
        stepIndex: 4,
      );
      final catalogMatch = state.catalog.cast<MarketplacePluginEntry?>().firstWhere(
        (e) => e?.id.toLowerCase() == resolvedId.toLowerCase(),
        orElse: () => null,
      );
      final effectiveHint = mobileCompatHint ?? catalogMatch?.mobileCompat;
      final cfg = ref.read(agyConfigProvider);
      final local = cfg.plugins.cast<AgyPluginItem?>().firstWhere(
        (p) => p?.id.toLowerCase() == resolvedId.toLowerCase(),
        orElse: () => null,
      );
      final cli = state.cliInstalledById[resolvedId.toLowerCase()];
      final installedDir = local?.dirPath.isNotEmpty == true
          ? local!.dirPath
          : (cli?.path ?? '');
      var needsOAuth = effectiveHint == PluginMobileCompat.oauth;
      var needsCreds = cliNeedsCreds || needsOAuth;
      if (installedDir.isNotEmpty) {
        final spec = await inspectPluginCredentials(
          pluginId: resolvedId,
          pluginDir: installedDir,
          globalConfigJsonPath: cfg.globalConfigJsonPath,
          homePath: _resolveHomePath(cfg),
          mobileCompatHint: effectiveHint,
        );
        needsOAuth = spec.hasUnauthorizedOAuth;
        needsCreds = cliNeedsCreds || spec.needsSetup;
      }

      final message = installedViaBundledGitHub
          ? (needsCreds
                ? tr('已安装内置 GitHub 插件，请填写 GitHub Token 以启用远程 MCP 与 gh CLI', 'Built-in GitHub plugin installed. Enter a GitHub token to enable remote MCP and the gh CLI.')
                : tr('已安装内置 GitHub 插件（远程 MCP 与 gh CLI 已就绪）', 'Built-in GitHub plugin installed (remote MCP and gh CLI ready)'))
          : (needsOAuth
                ? tr('已安装「$resolvedId」，请完成 OAuth 授权登录以启用远程服务', 'Installed "$resolvedId". Complete OAuth sign-in to enable the remote service.')
                : (needsCreds
                      ? tr('已安装「$resolvedId」，需要填写凭据变量后才能启用', 'Installed "$resolvedId". Enter the credential variables to enable it.')
                      : tr('已安装插件「$resolvedId」', 'Installed plugin "$resolvedId"')));

      return PluginActionResult(
        ok: true,
        message: message,
        stdout: stdout,
        stderr: stderr,
        needsCredentialSetup: needsCreds,
        pluginId: resolvedId,
      );
    } catch (e) {
      if (isCancelled()) {
        return PluginActionResult(
          ok: false,
          cancelled: true,
          message: tr('已停止安装「$label」', 'Stopped installing "$label"'),
          pluginId: busyKey,
        );
      }
      return PluginActionResult(ok: false, message: tr('安装失败：$e', 'Install failed: $e'), stderr: '$e');
    } finally {
      _cancelledOpIds.remove(opId);
      _clearInstallProgress(busyKey);
      _setBusy(busyKey, false);
    }
  }

  Future<PluginActionResult> uninstallPlugin(
    String pluginId, {
    AgyPluginItem? localPlugin,
  }) async {
    final cleanId = pluginId.trim();
    if (cleanId.isEmpty) {
      return PluginActionResult(ok: false, message: tr('插件名称为空', 'Plugin name is empty'));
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
        if (cleanId.toLowerCase() == kBundledGitHubPluginId) {
          await _cleanupGitHubCredentials(ref.read(agyConfigProvider));
        }
        await refreshInstalledFromCli();
        return PluginActionResult(
          ok: true,
          message: tr('已移除本地插件「${localPlugin.name}」', 'Removed local plugin "${localPlugin.name}"'),
          pluginId: cleanId,
        );
      }

      if (exitCode != 0) {
        return PluginActionResult(
          ok: false,
          message: _summarizeCliError(
            '$stdout\n$stderr',
            fallback: tr('卸载插件失败（退出码 $exitCode）', 'Failed to uninstall plugin (exit code $exitCode)'),
          ),
          stdout: stdout,
          stderr: stderr,
        );
      }

      if (cleanId.toLowerCase() == kBundledGitHubPluginId) {
        await _cleanupGitHubCredentials(ref.read(agyConfigProvider));
      }

      await Future.wait([
        refreshInstalledFromCli(),
        ref.read(agyConfigProvider.notifier).refresh(),
      ]).timeout(const Duration(seconds: 15), onTimeout: () => const []);
      return PluginActionResult(
        ok: true,
        message: tr('已卸载插件「$cleanId」', 'Uninstalled plugin "$cleanId"'),
        stdout: stdout,
        pluginId: cleanId,
      );
    } catch (e) {
      return PluginActionResult(ok: false, message: tr('卸载失败：$e', 'Uninstall failed: $e'));
    } finally {
      _setBusy(cleanId.toLowerCase(), false);
    }
  }

  Future<void> _cleanupGitHubCredentials(AgyConfigState cfg) async {
    final homePath = _resolveHomePath(cfg);
    if (homePath.isNotEmpty) {
      await logoutCliPlugin(
        homePath: homePath,
        pluginDirName: kBundledGitHubPluginId,
      );
    }
    final mcpConfigPath = _resolveGlobalMcpConfigPath(cfg);
    if (mcpConfigPath.isNotEmpty) {
      await removePluginMcpAuthOverride(
        globalMcpConfigPath: mcpConfigPath,
        pluginId: kBundledGitHubPluginId,
        serverKey: kBundledGitHubPluginId,
        serverUrl: kGitHubRemoteMcpUrl,
      );
    }
  }

  Future<PluginActionResult> setPluginEnabled(
    String pluginId,
    bool enabled, {
    AgyPluginItem? localPlugin,
  }) async {
    final cleanId = pluginId.trim();
    if (cleanId.isEmpty) {
      return PluginActionResult(ok: false, message: tr('插件名称为空', 'Plugin name is empty'));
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
            fallback: enabled ? tr('启用插件失败', 'Failed to enable plugin') : tr('停用插件失败', 'Failed to disable plugin'),
          ),
          needsCredentialSetup: needsCreds,
          pluginId: cleanId,
        );
      }

      return PluginActionResult(
        ok: true,
        message: enabled ? tr('已启用插件「$cleanId」', 'Enabled plugin "$cleanId"') : tr('已停用插件「$cleanId」', 'Disabled plugin "$cleanId"'),
        pluginId: cleanId,
      );
    } catch (e) {
      if (localPlugin != null) {
        await ref
            .read(agyConfigProvider.notifier)
            .setPluginEnabled(localPlugin, enabled);
        return PluginActionResult(
          ok: true,
          message: enabled ? tr('已写入启用状态', 'Enabled state written') : tr('已写入停用状态', 'Disabled state written'),
          pluginId: cleanId,
        );
      }
      return PluginActionResult(ok: false, message: tr('切换失败：$e', 'Toggle failed: $e'));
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
    final mcpConfigPath = _resolveGlobalMcpConfigPath(cfg);
    await persistPluginCredentials(
      pluginId: pluginId,
      pluginDir: pluginDir,
      globalConfigJsonPath: cfg.globalConfigJsonPath,
      globalMcpConfigPath: mcpConfigPath,
      values: values,
      markEnabled: true,
    );
    if (pluginId.toLowerCase() == kBundledGitHubPluginId) {
      final homePath = _resolveHomePath(cfg);
      if (homePath.isNotEmpty) {
        final pat = (values[kGitHubPatVarName] ?? '').trim();
        final dirName = pluginDir
            .replaceAll(RegExp(r'/+$'), '')
            .split('/')
            .where((s) => s.isNotEmpty)
            .lastOrNull ??
            kBundledGitHubPluginId;
        if (pat.isNotEmpty) {
          await saveCliPluginAccessToken(
            homePath: homePath,
            pluginDirName: dirName,
            accessToken: pat,
          );
        } else {
          await logoutCliPlugin(homePath: homePath, pluginDirName: dirName);
        }
      }
    }
    await ref.read(agyConfigProvider.notifier).refresh();
    final toggleRes = await setPluginEnabled(
      pluginId,
      true,
      localPlugin: localPlugin,
    );
    return PluginActionResult(
      ok: true,
      message: toggleRes.ok
          ? tr('凭据已保存并启用「$pluginId」（下次会话生效）', 'Credentials saved and "$pluginId" enabled (takes effect next session)')
          : tr('凭据已写入配置与 MCP 覆盖（重连会话即可生效）', 'Credentials written to config and MCP overrides (reconnect the session to apply)'),
      pluginId: pluginId,
    );
  }

  /// Persists a freshly obtained OAuth 2.1 token for a plugin's remote MCP
  /// server into both `~/.gemini/antigravity-cli/mcp_oauth_tokens.json` and
  /// `~/.gemini/config/mcp_config.json`, then refreshes config & enables the plugin.
  Future<PluginActionResult> saveOAuthAuthorization({
    required String pluginId,
    required String serverKey,
    required String serverUrl,
    required McpOAuthTokenRecord tokenRecord,
    String transportType = 'http',
    AgyPluginItem? localPlugin,
  }) async {
    final cfg = ref.read(agyConfigProvider);
    final homePath = _resolveHomePath(cfg);
    final mcpConfigPath = _resolveGlobalMcpConfigPath(cfg);

    await saveMcpOAuthToken(homePath: homePath, record: tokenRecord);
    await persistPluginMcpAuthOverride(
      globalMcpConfigPath: mcpConfigPath,
      pluginId: pluginId,
      serverKey: serverKey,
      serverUrl: serverUrl,
      authorizationHeader: tokenRecord.authorizationHeader,
      transportType: transportType,
    );
    await ref.read(agyConfigProvider.notifier).refresh();
    await setPluginEnabled(pluginId, true, localPlugin: localPlugin);
    return PluginActionResult(
      ok: true,
      message: tr('已完成「$serverKey」OAuth 授权并挂载至 MCP（新开对话立即生效）', 'Finished OAuth for "$serverKey" and mounted it to MCP (effective in new chats)'),
      pluginId: pluginId,
    );
  }

  /// Saves a manually entered Bearer/API token for a remote MCP server as an
  /// authorized override in `~/.gemini/config/mcp_config.json`.
  Future<PluginActionResult> saveManualBearerToken({
    required String pluginId,
    required String serverKey,
    required String serverUrl,
    required String rawToken,
    String transportType = 'http',
    AgyPluginItem? localPlugin,
  }) async {
    final trimmed = rawToken.trim();
    if (trimmed.isEmpty) {
      return PluginActionResult(ok: false, message: tr('请输入有效的 API Token', 'Enter a valid API token'));
    }
    final authHeader = trimmed.toLowerCase().startsWith('bearer ')
        ? trimmed
        : 'Bearer $trimmed';
    final cfg = ref.read(agyConfigProvider);
    final mcpConfigPath = _resolveGlobalMcpConfigPath(cfg);
    await persistPluginMcpAuthOverride(
      globalMcpConfigPath: mcpConfigPath,
      pluginId: pluginId,
      serverKey: serverKey,
      serverUrl: serverUrl,
      authorizationHeader: authHeader,
      transportType: transportType,
    );
    await ref.read(agyConfigProvider.notifier).refresh();
    await setPluginEnabled(pluginId, true, localPlugin: localPlugin);
    return PluginActionResult(
      ok: true,
      message: tr('已保存「$serverKey」API Token 并挂载至 MCP（新开对话立即生效）', 'Saved API token for "$serverKey" and mounted it to MCP (effective in new chats)'),
      pluginId: pluginId,
    );
  }

  /// Revokes stored local OAuth / Bearer authorization for a plugin MCP server.
  Future<PluginActionResult> clearOAuthAuthorization({
    required String pluginId,
    required String serverKey,
    required String serverUrl,
  }) async {
    final cfg = ref.read(agyConfigProvider);
    final homePath = _resolveHomePath(cfg);
    final mcpConfigPath = _resolveGlobalMcpConfigPath(cfg);
    await removeMcpOAuthToken(homePath: homePath, serverUrl: serverUrl);
    await removePluginMcpAuthOverride(
      globalMcpConfigPath: mcpConfigPath,
      pluginId: pluginId,
      serverKey: serverKey,
      serverUrl: serverUrl,
    );
    await ref.read(agyConfigProvider.notifier).refresh();
    return PluginActionResult(
      ok: true,
      message: tr('已清除「$serverKey」的本地 OAuth 授权', 'Cleared local OAuth authorization for "$serverKey"'),
      pluginId: pluginId,
    );
  }

  /// Logs out a CLI-backed plugin (e.g. Google Workspace `gdrive`/`gmail`)
  /// by removing its local `token.json` credential file.
  Future<PluginActionResult> clearCliPluginAuthorization({
    required PluginCliLauncherInfo launcher,
  }) async {
    return clearPluginToken(
      pluginId: launcher.pluginId,
      pluginDirName: launcher.pluginDirName,
      displayName: launcher.toolName,
    );
  }

  /// Saves a Personal Access Token (e.g. GitHub PAT) into
  /// `~/.gemini/antigravity-cli/plugin_data/<pluginDirName>/token.json` so
  /// official CLI wrappers (`github/skills/github/scripts/gh`) read it natively.
  Future<PluginActionResult> saveCliPluginToken({
    required String pluginId,
    required String pluginDirName,
    required String rawToken,
    AgyPluginItem? localPlugin,
  }) async {
    final cfg = ref.read(agyConfigProvider);
    final homePath = _resolveHomePath(cfg);
    await saveCliPluginAccessToken(
      homePath: homePath,
      pluginDirName: pluginDirName,
      accessToken: rawToken,
    );
    await setPluginEnabled(pluginId, true, localPlugin: localPlugin);
    await ref.read(agyConfigProvider.notifier).refresh();
    return PluginActionResult(
      ok: true,
      message: tr('已保存「$pluginId」访问令牌至 plugin_data/$pluginDirName/token.json', 'Saved access token for "$pluginId" to plugin_data/$pluginDirName/token.json'),
      pluginId: pluginId,
    );
  }

  /// Removes local `token.json` credentials for a CLI-backed plugin across both
  /// `.gemini/antigravity` and `.gemini/antigravity-cli`.
  Future<PluginActionResult> clearPluginToken({
    required String pluginId,
    required String pluginDirName,
    String? displayName,
  }) async {
    final cfg = ref.read(agyConfigProvider);
    final homePath = _resolveHomePath(cfg);
    await logoutCliPlugin(
      homePath: homePath,
      pluginDirName: pluginDirName,
    );
    await ref.read(agyConfigProvider.notifier).refresh();
    return PluginActionResult(
      ok: true,
      message: tr('已清除「${displayName ?? pluginId}」的本地授权', 'Cleared local authorization for "${displayName ?? pluginId}"'),
      pluginId: pluginId,
    );
  }

  String _resolveGlobalMcpConfigPath(AgyConfigState cfg) {
    if (cfg.globalConfigJsonPath.isNotEmpty) {
      return cfg.globalConfigJsonPath.replaceFirst(
        RegExp(r'config\.json$'),
        'mcp_config.json',
      );
    }
    final home = _resolveHomePath(cfg);
    if (home.isEmpty) return '';
    return '$home/.gemini/config/mcp_config.json';
  }

  String _resolveHomePath(AgyConfigState cfg) {
    final runtimeHome = ref.read(localRuntimeProvider).status.homePath ?? '';
    if (runtimeHome.trim().isNotEmpty) return runtimeHome.trim();
    return _inferHomeFromConfigPath(cfg.globalConfigJsonPath);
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
