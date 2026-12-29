import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/settings_state.dart';

/// Bilingual (zh-CN / en) localization table driven by `settingsProvider.localeCode`
/// (`'zh'`, `'en'`, or `'system'`).
class AppStrings {
  const AppStrings({required this.isEn});

  final bool isEn;

  /// Active locale snapshot kept in sync with `settingsProvider.localeCode` so
  /// non-widget state/model/formatter code can localize via top-level [tr].
  static AppStrings _current = const AppStrings(isEn: false);
  static AppStrings get current => _current;

  /// Test hook: overrides the platform locale used for `'system'` resolution.
  static Locale? debugPlatformLocale;

  /// Resolves whether English is active for [code] (`'en'`, `'zh'`, or `'system'`).
  static bool resolveIsEn(String code, {Locale? platformLocale}) {
    final normalized = code.trim().toLowerCase();
    if (normalized == 'en') return true;
    if (normalized == 'zh') return false;
    final loc =
        platformLocale ??
        debugPlatformLocale ??
        PlatformDispatcher.instance.locale;
    return loc.languageCode.toLowerCase() != 'zh';
  }

  static Locale resolveLocale(String code, {Locale? platformLocale}) =>
      resolveIsEn(code, platformLocale: platformLocale)
          ? const Locale('en')
          : const Locale('zh', 'CN');

  static AppStrings fromLocaleCode(String code, {Locale? platformLocale}) =>
      AppStrings(isEn: resolveIsEn(code, platformLocale: platformLocale));

  /// Updates the global [current] snapshot.
  static AppStrings syncLocaleCode(String code, {Locale? platformLocale}) {
    _current = fromLocaleCode(code, platformLocale: platformLocale);
    return _current;
  }

  /// Directly sets [current] (for unit tests).
  static void setCurrentForTest(AppStrings strings) {
    _current = strings;
  }

  static AppStrings of(BuildContext context) {
    final scoped = context
        .dependOnInheritedWidgetOfExactType<AppStringsScope>();
    if (scoped != null) return scoped.strings;
    return _current;
  }

  /// Shorthand inline bilingual selector.
  String tr(String zh, String en) => isEn ? en : zh;

  // Navigation & Top-level titles
  String get settings => tr('设置', 'Settings');
  String get searchSettingsHint =>
      tr('搜索设置、审批、MCP、壁纸…', 'Search settings, approvals, MCP, wallpaper…');
  String get allFeatures => tr('全部功能', 'All Features');
  String get allFeaturesSubtitle => tr(
    '所有 Antigravity 引擎、审批、扩展、工作区与辅助能力',
    'All Antigravity engine, approval, extension, workspace & utility tools',
  );
  String get localEngine => tr('本机引擎', 'Local Engine');
  String get workspaces => tr('工作区', 'Workspaces');
  String get files => tr('文件浏览', 'Files');
  String get sshHosts => tr('SSH 远程主机', 'SSH Hosts');
  String get terminal => tr('远程终端', 'Terminal');
  String get schedules => tr('定时任务', 'Schedules');
  String get activityHeatmap => tr('来过的日子', 'Activity Heatmap');
  String get phoneControl => tr('手机操控', 'Phone Control');
  String get pet => tr('极其喵', 'Starling Pet');
  String get shareReplay => tr('分享与回放', 'Share & Replay');
  String get keepAlive => tr('保活与更新', 'Keep-Alive & Updates');
  String get searchSettings => tr('搜索设置', 'Search Settings');
  String get slimMode => tr('精简模式', 'Slim Mode');
  String get appearance => tr('外观、液态玻璃与壁纸', 'Appearance, Liquid Glass & Wallpaper');
  String get language => tr('界面语言', 'Language');
  String get followSystem => tr('跟随系统', 'System');
  String get theme => tr('界面主题', 'Theme');
  String get themeLight => tr('浅色', 'Light');
  String get themeDark => tr('深色', 'Dark');
  String get sectionAiWorkspace => tr('AI 与工作区', 'AI & Workspace');
  String get sectionAbilities => tr('能力', 'Capabilities');
  String get sectionAppearance => tr('外观', 'Appearance');
  String get sectionGeneral => tr('通用', 'General');
  String get sectionHosts => tr('主机', 'Hosts');
  String get sectionHelp => tr('帮助与关于', 'Help & About');
  String get dynamicWallpaperColor => tr('随壁纸动态取色', 'Dynamic Wallpaper Color');
  String get customAccentColors => tr('自定义主题色', 'Custom Accent Colors');
  String get launcherIcon => tr('桌面应用图标', 'App Launcher Icon');
  String get newChat => tr('新对话', 'New Chat');
  String get currentChat => tr('当前对话', 'Current Chat');
  String get permissions => tr('权限层级', 'Permissions');
  String get notifications => tr('通知与胶囊提醒', 'Notifications & Live Capsule');
  String get systemAccess => tr('系统权限', 'System Permissions');
  String get chatTextSize => tr('聊天字号', 'Chat Text Size');
  String get foldTurns => tr('完成后折叠思考与工具步骤', 'Collapse Thinking & Tools When Done');
  String get keepScreenOn => tr('模型运行时保持屏幕常亮', 'Keep Screen On While Running');
  String get quickPanelSwipe => tr('右侧左滑快捷面板', 'Swipe-Left Quick Panel');
  String get voiceAndTts => tr('语音与朗读', 'Voice & Read Aloud');
  String get phoneStorageMount => tr('手机存储挂载', 'Phone Storage Mount');
  String get mcpServers => tr('MCP 服务管理', 'MCP Servers');
  String get skillsAndRules => tr('Skills 与记忆规则', 'Skills & Rules');
  String get customAgents => tr('自定义 Agents', 'Custom Agents');
  String get hooks => tr('生命周期 Hooks', 'Lifecycle Hooks');
  String get plugins => tr('Plugins 插件管理', 'Plugins');
  String get engineParams => tr('引擎参数与规则 (settings.json)', 'Engine Settings (settings.json)');
  String get authAndEngine => tr('认证与本机引擎', 'Auth & Local Engine');
  String get workspaceManagement => tr('工作区管理', 'Workspace Management');
}

/// InheritedWidget installed by [AgyGoApp] so every widget calling
/// `context.tr(...)` or `AppStrings.of(context)` rebuilds live when the user
/// switches language in Settings.
class AppStringsScope extends InheritedWidget {
  const AppStringsScope({
    super.key,
    required this.strings,
    required super.child,
  });

  final AppStrings strings;

  @override
  bool updateShouldNotify(AppStringsScope oldWidget) =>
      strings.isEn != oldWidget.strings.isEn;
}

/// Top-level bilingual helper for state/model/formatter/non-widget code.
String tr(String zh, String en) => AppStrings.current.isEn ? en : zh;

/// Whether English is currently active globally.
bool get isEnLocale => AppStrings.current.isEn;

/// Reactive widget helper that registers an [AppStringsScope] dependency on
/// [context] so widgets rebuild immediately on language switch.
extension AppStringsContext on BuildContext {
  AppStrings get l10n => AppStrings.of(this);
  bool get isEn => AppStrings.of(this).isEn;
  String tr(String zh, String en) => AppStrings.of(this).tr(zh, en);
}

final appStringsProvider = Provider<AppStrings>((ref) {
  final code = ref.watch(settingsProvider.select((s) => s.localeCode));
  return AppStrings.syncLocaleCode(code);
});
