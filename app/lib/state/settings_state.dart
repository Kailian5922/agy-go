import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';
import '../ui/common/app_haptics.dart';
import '../ui/theme/wallpaper_palette.dart';

const _localeSystemChannel = MethodChannel('agy/system');

/// Accent palette identifiers matching DSH Go's six OKLCH presets.
enum AppAccentId {
  mist,
  daiqing,
  dusk,
  turquoise,
  amber,
  graphite;

  static AppAccentId parse(String? raw) => switch (raw) {
    'mist' || 'nebula' => AppAccentId.mist,
    'daiqing' || 'aurora' => AppAccentId.daiqing,
    'dusk' || 'rose' => AppAccentId.dusk,
    'turquoise' || 'emerald' => AppAccentId.turquoise,
    'amber' => AppAccentId.amber,
    'graphite' || 'slate' => AppAccentId.graphite,
    _ => AppAccentId.mist,
  };
}

/// Canonicalizes persisted or legacy launcher icon IDs onto the active 6-icon
/// Metrolist-inspired catalog.
String normalizeLauncherIconId(String? raw) {
  final id = (raw ?? '').trim().toLowerCase();
  return switch (id) {
    'default' => 'default',
    'mallow' || 'pet' => 'mallow',
    'gradient_dark' || 'aurora' => 'gradient_dark',
    'gradient_light' => 'gradient_light',
    'zenith_dark' || 'obsidian' => 'zenith_dark',
    'zenith_light' => 'zenith_light',
    _ => 'default',
  };
}

/// Visual glass material mode across floating chrome, sheets, cards, and pills.
enum GlassMaterialStyle {
  /// Optical Liquid Glass (Kyant0/AndroidLiquidGlass-inspired lens refraction,
  /// 7-band chromatic dispersion, directional Fresnel specular rim & vibrancy).
  liquid,

  /// Classic DSH Go Mist Glass (frosted Gaussian backdrop blur + top rim).
  frosted,

  /// Reduced transparency solid surfaces (lowest GPU cost / highest contrast).
  solid;

  String get wireValue => name;

  String get label => switch (this) {
    GlassMaterialStyle.liquid => tr('液态玻璃', 'Liquid Glass'),
    GlassMaterialStyle.frosted => tr('柔雾磨砂', 'Frosted Mist'),
    GlassMaterialStyle.solid => tr('纯色省电', 'Solid Power-Saver'),
  };

  String get description => switch (this) {
    GlassMaterialStyle.liquid => tr('边缘透镜折射、棱镜色散与双轴菲涅尔镜面高光（Impeller GPU 加速）', 'Edge lens refraction, chromatic dispersion & biaxial Fresnel rim speculars (Impeller GPU)'),
    GlassMaterialStyle.frosted => tr('经典雾面高斯模糊与柔和顶光描边', 'Classic Gaussian frosted blur with a soft top specular edge'),
    GlassMaterialStyle.solid => tr('关闭实时透明模糊，使用高对比度实色面，最低功耗', 'Disables real-time blur for high-contrast solid surfaces and lowest power use'),
  };

  static GlassMaterialStyle parse(String? raw, {bool fallbackBlur = true}) =>
      switch (raw?.trim().toLowerCase()) {
        'liquid' => GlassMaterialStyle.liquid,
        'frosted' || 'mist' => GlassMaterialStyle.frosted,
        'solid' || 'off' || 'none' => GlassMaterialStyle.solid,
        _ => fallbackBlur ? GlassMaterialStyle.liquid : GlassMaterialStyle.solid,
      };
}

enum LocalAuthMode {
  oauth,
  geminiApiKey;

  String get wireValue =>
      this == LocalAuthMode.geminiApiKey ? 'gemini_api_key' : 'oauth';

  static LocalAuthMode parse(String? raw) =>
      raw == 'gemini_api_key' ? LocalAuthMode.geminiApiKey : LocalAuthMode.oauth;
}

/// On-device Android execution mode: Appine Debian 13 (default), Native Bionic, or PRoot Ubuntu.
enum LocalRuntimeMode {
  appine,
  nativeBionic,
  proot;

  String get wireValue => switch (this) {
    LocalRuntimeMode.appine => 'appine',
    LocalRuntimeMode.nativeBionic => 'native_bionic',
    LocalRuntimeMode.proot => 'proot',
  };

  String get label => switch (this) {
    LocalRuntimeMode.appine => 'Appine Debian',
    LocalRuntimeMode.nativeBionic => tr('原生运行', 'Native Bionic'),
    LocalRuntimeMode.proot => 'PRoot Ubuntu',
  };

  String get shortLabel => switch (this) {
    LocalRuntimeMode.appine => 'Appine',
    LocalRuntimeMode.nativeBionic => tr('原生 Bionic', 'Native'),
    LocalRuntimeMode.proot => 'PRoot Ubuntu',
  };

  String get description => switch (this) {
    LocalRuntimeMode.appine => tr('Debian 13 (trixie) + 应用内用户态内核，免 Root 无 ptrace 开销，自带 GNU bash/apt 与宿主机直通挂载', 'Debian 13 (trixie) + in-app user-mode kernel; rootless, zero ptrace overhead, GNU bash/apt & direct host mounts'),
    LocalRuntimeMode.nativeBionic => tr('Android 原生 Bionic 直跑官方 agy，体积最轻、路径直通', 'Runs official agy natively on Android Bionic — smallest footprint & direct paths'),
    LocalRuntimeMode.proot => tr('Ubuntu 24.04 PRoot 容器（经典兜底方案），完整 GNU bash 与 apt，可随时一键切回', 'Ubuntu 24.04 PRoot container (classic fallback) with full GNU bash & apt'),
  };

  bool get isLinuxContainer =>
      this == LocalRuntimeMode.appine || this == LocalRuntimeMode.proot;

  static LocalRuntimeMode parse(String? raw) =>
      switch (raw?.trim().toLowerCase()) {
        'appine' => LocalRuntimeMode.appine,
        'proot' => LocalRuntimeMode.proot,
        'native_bionic' || 'native' => LocalRuntimeMode.nativeBionic,
        _ => LocalRuntimeMode.appine,
      };
}

/// Official Antigravity CLI (`agy`) execution modes (`agentMode` in settings.json).
enum AgyAgentMode {
  standard,
  acceptEdits,
  auto,
  plan;

  String get wireValue => switch (this) {
    AgyAgentMode.standard => '',
    AgyAgentMode.acceptEdits => 'accept-edits',
    AgyAgentMode.auto => 'auto',
    AgyAgentMode.plan => 'plan',
  };

  /// Candidate ACP `session/set_mode` IDs tried against live `availableModes`.
  List<String> get acpModeAliases => switch (this) {
    AgyAgentMode.standard => const ['default', 'code', 'ask', 'standard'],
    AgyAgentMode.acceptEdits => const ['accept-edits', 'accept_edits', 'auto_edit', 'auto-edit'],
    AgyAgentMode.auto => const ['auto', 'autonomous'],
    AgyAgentMode.plan => const ['plan', 'architect'],
  };

  String get label => switch (this) {
    AgyAgentMode.standard => tr('标准审查', 'Standard Review'),
    AgyAgentMode.acceptEdits => tr('自动改写', 'Accept Edits'),
    AgyAgentMode.auto => tr('智能自动', 'Auto'),
    AgyAgentMode.plan => tr('计划模式', 'Plan Mode'),
  };

  String get description => switch (this) {
    AgyAgentMode.standard => tr('修改文件展示 Diff 确认，执行终端命令前询问', 'Shows a diff before edits and asks before running shell commands'),
    AgyAgentMode.acceptEdits => tr('自动批准工作区内文件修改，终端命令仍需确认', 'Auto-approves workspace file edits; shell commands still ask'),
    AgyAgentMode.auto => tr('自动批准安全修改与可逆命令，高风险动作仍需确认', 'Auto-approves safe edits & reversible commands; high-risk actions still ask'),
    AgyAgentMode.plan => tr('只读调研并先输出实施方案，经你同意后再动代码', 'Researches read-only and proposes a plan before touching code'),
  };

  static AgyAgentMode parse(String? raw) => switch (raw?.trim().toLowerCase()) {
    'accept-edits' || 'accept_edits' || 'auto_edit' || 'acceptedits' =>
      AgyAgentMode.acceptEdits,
    'auto' => AgyAgentMode.auto,
    'plan' => AgyAgentMode.plan,
    _ => AgyAgentMode.standard,
  };
}

/// Official Antigravity CLI (`agy`) global tool permission presets (`toolPermission` in settings.json).
enum AgyToolPermission {
  strict,
  requestReview,
  proceedInSandbox,
  alwaysProceed;

  String get wireValue => switch (this) {
    AgyToolPermission.strict => 'strict',
    AgyToolPermission.requestReview => 'request-review',
    AgyToolPermission.proceedInSandbox => 'proceed-in-sandbox',
    AgyToolPermission.alwaysProceed => 'always-proceed',
  };

  String get label => switch (this) {
    AgyToolPermission.strict => tr('严格确认', 'Strict'),
    AgyToolPermission.requestReview => tr('询问确认', 'Request Review'),
    AgyToolPermission.proceedInSandbox => tr('沙箱放行', 'Proceed in Sandbox'),
    AgyToolPermission.alwaysProceed => tr('完全放行', 'Always Proceed'),
  };

  String get description => switch (this) {
    AgyToolPermission.strict => tr('包括读取文件在内的每次工具调用与命令均逐次确认', 'Prompts on every tool call and command, including file reads'),
    AgyToolPermission.requestReview => tr('修改文件、运行命令、联网和 MCP 前询问确认（官方默认）', 'Asks before editing files, running commands, network access & MCP (default)'),
    AgyToolPermission.proceedInSandbox => tr('隔离沙箱内命令自动运行，沙箱外操作继续确认', 'Runs sandboxed commands automatically; asks for actions outside the sandbox'),
    AgyToolPermission.alwaysProceed => tr('跳过全部工具与命令确认（高风险，等同 --dangerously-skip-permissions）', 'Skips all tool and command confirmations (high risk, like --dangerously-skip-permissions)'),
  };

  bool get isHighRisk => this == AgyToolPermission.alwaysProceed;

  static AgyToolPermission parse(String? raw) => switch (raw?.trim().toLowerCase()) {
    'strict' => AgyToolPermission.strict,
    'proceed-in-sandbox' || 'proceedinsandbox' =>
      AgyToolPermission.proceedInSandbox,
    'always-proceed' || 'alwaysproceed' || 'danger-full-access' || 'yolo' =>
      AgyToolPermission.alwaysProceed,
    _ => AgyToolPermission.requestReview,
  };
}

enum AgyArtifactReviewPolicy {
  asksForReview,
  alwaysProceed;

  String get wireValue =>
      this == AgyArtifactReviewPolicy.alwaysProceed ? 'always-proceed' : 'asks-for-review';

  String get label => this == AgyArtifactReviewPolicy.alwaysProceed
      ? tr('自动继续', 'Always Proceed')
      : tr('等待审核', 'Ask for Review');

  static AgyArtifactReviewPolicy parse(String? raw) =>
      raw == 'always-proceed'
          ? AgyArtifactReviewPolicy.alwaysProceed
          : AgyArtifactReviewPolicy.asksForReview;
}

enum AgyQueuedMessageBehavior {
  queue,
  steer;

  String get wireValue =>
      this == AgyQueuedMessageBehavior.steer ? 'send-immediately' : 'queue';

  String get label => this == AgyQueuedMessageBehavior.steer
      ? tr('立即插话引导', 'Steer Immediately')
      : tr('排队等待本轮结束', 'Queue After Turn');

  static AgyQueuedMessageBehavior parse(String? raw) =>
      raw == 'send-immediately' || raw == 'steer'
          ? AgyQueuedMessageBehavior.steer
          : AgyQueuedMessageBehavior.queue;
}

/// Controls visibility of optional modules in Slim Mode ("精简模式").
@immutable
class SlimModeConfig {
  const SlimModeConfig({
    this.showPhoneControl = true,
    this.showPet = true,
    this.showSsh = true,
    this.showSchedules = true,
    this.showTerminal = true,
    this.showHeatmap = true,
  });

  static const minimal = SlimModeConfig(
    showPhoneControl: false,
    showPet: false,
    showSsh: false,
    showSchedules: false,
    showTerminal: false,
    showHeatmap: false,
  );

  final bool showPhoneControl;
  final bool showPet;
  final bool showSsh;
  final bool showSchedules;
  final bool showTerminal;
  final bool showHeatmap;

  int get hiddenCount => [
    showPhoneControl,
    showPet,
    showSsh,
    showSchedules,
    showTerminal,
    showHeatmap,
  ].where((v) => !v).length;

  SlimModeConfig copyWith({
    bool? showPhoneControl,
    bool? showPet,
    bool? showSsh,
    bool? showSchedules,
    bool? showTerminal,
    bool? showHeatmap,
  }) => SlimModeConfig(
    showPhoneControl: showPhoneControl ?? this.showPhoneControl,
    showPet: showPet ?? this.showPet,
    showSsh: showSsh ?? this.showSsh,
    showSchedules: showSchedules ?? this.showSchedules,
    showTerminal: showTerminal ?? this.showTerminal,
    showHeatmap: showHeatmap ?? this.showHeatmap,
  );

  Map<String, Object?> toJson() => {
    'showPhoneControl': showPhoneControl,
    'showPet': showPet,
    'showSsh': showSsh,
    'showSchedules': showSchedules,
    'showTerminal': showTerminal,
    'showHeatmap': showHeatmap,
  };

  factory SlimModeConfig.fromJson(Map<String, Object?> map) => SlimModeConfig(
    showPhoneControl: map['showPhoneControl'] as bool? ?? true,
    showPet: map['showPet'] as bool? ?? true,
    showSsh: map['showSsh'] as bool? ?? true,
    showSchedules: map['showSchedules'] as bool? ?? true,
    showTerminal: map['showTerminal'] as bool? ?? true,
    showHeatmap: map['showHeatmap'] as bool? ?? true,
  );

  @override
  bool operator ==(Object other) =>
      other is SlimModeConfig &&
      other.showPhoneControl == showPhoneControl &&
      other.showPet == showPet &&
      other.showSsh == showSsh &&
      other.showSchedules == showSchedules &&
      other.showTerminal == showTerminal &&
      other.showHeatmap == showHeatmap;

  @override
  int get hashCode => Object.hash(
    showPhoneControl,
    showPet,
    showSsh,
    showSchedules,
    showTerminal,
    showHeatmap,
  );
}

/// Sanitizes a custom or plugin Main Agent name passed to `agy acp --agent <name>`.
/// Returns `''` for the official default agent or any unsafe/malformed input.
String normalizeMainAgentName(String? raw) {
  final cleaned = (raw ?? '').replaceAll(RegExp(r'[\x00\r\n]+'), '').trim();
  if (cleaned.isEmpty ||
      cleaned.toLowerCase() == 'default' ||
      cleaned.startsWith('-')) {
    return '';
  }
  if (!RegExp(r'^[A-Za-z0-9._:@/-]{1,128}$').hasMatch(cleaned)) {
    return '';
  }
  return cleaned;
}

class AppSettings {
  const AppSettings({
    this.loaded = false,
    this.themeMode = ThemeMode.system,
    this.accent = AppAccentId.mist,
    this.customAccentColor,
    this.wallpaperDynamicColor = false,
    this.launcherIcon = 'default',
    this.slimMode = const SlimModeConfig(),
    this.glassStyle = GlassMaterialStyle.liquid,
    this.glassTransparency = 1.0,
    this.liquidDispersion = false,
    this.reducedGlass = false,
    this.liquidIntensity = 0.7,
    this.fluidMotion = true,
    this.hapticPreference = HapticPreference.auto,
    this.hideStatusBar = true,
    this.chatTextScale = 1.0,
    this.foldCompletedTurns = false,
    this.localeCode = 'system',
    this.authMode = LocalAuthMode.oauth,
    this.apiKey = '',
    this.customBaseUrl = '',
    this.autoStartLocalEngine = true,
    this.localRuntimeMode = LocalRuntimeMode.appine,
    this.runtimeModeChosen = false,
    this.phoneStorage = false,
    this.agentMode = AgyAgentMode.standard,
    this.activeMainAgent = '',
    this.toolPermission = AgyToolPermission.requestReview,
    this.artifactReviewPolicy = AgyArtifactReviewPolicy.asksForReview,
    this.allowNonWorkspaceAccess = false,
    this.queuedBehavior = AgyQueuedMessageBehavior.queue,
    this.notifyOnTurnComplete = true,
    this.notifyOnApproval = true,
    this.liveActivityEnabled = true,
    this.keepScreenOnWhileRunning = true,
    this.keepCpuAwakeWhileEngineRunning = false,
    this.silentAudioAntiFreeze = false,
    this.autoShizukuKeepAlive = false,
    this.wallpaperPath,
    this.wallpaperOpacity = 0.22,
    this.quickPanelSwipe = true,
    this.preferredModelId,
    this.preferredThoughtLevel,
  });

  final bool loaded;
  final ThemeMode themeMode;
  final AppAccentId accent;
  final int? customAccentColor;
  final bool wallpaperDynamicColor;
  final String launcherIcon;
  final SlimModeConfig slimMode;
  final GlassMaterialStyle glassStyle;
  final double glassTransparency; // 0.0 (milky frosted) .. 1.0 (crystal clear)
  final bool liquidDispersion;
  final bool reducedGlass;
  final double liquidIntensity;
  final bool fluidMotion;
  final HapticPreference hapticPreference;
  final bool hideStatusBar;
  final double chatTextScale;
  final bool foldCompletedTurns;
  final String localeCode; // 'system' | 'zh' | 'en'
  final LocalAuthMode authMode;
  final String apiKey;
  final String customBaseUrl;
  final bool autoStartLocalEngine;
  final LocalRuntimeMode localRuntimeMode;
  final bool runtimeModeChosen;
  final bool phoneStorage;
  final AgyAgentMode agentMode;
  final String activeMainAgent;
  final AgyToolPermission toolPermission;
  final AgyArtifactReviewPolicy artifactReviewPolicy;
  final bool allowNonWorkspaceAccess;
  final AgyQueuedMessageBehavior queuedBehavior;
  final bool notifyOnTurnComplete;
  final bool notifyOnApproval;
  final bool liveActivityEnabled;
  final bool keepScreenOnWhileRunning;
  final bool keepCpuAwakeWhileEngineRunning;
  final bool silentAudioAntiFreeze;
  final bool autoShizukuKeepAlive;
  final String? wallpaperPath;
  final double wallpaperOpacity;
  final bool quickPanelSwipe;
  final String? preferredModelId;
  final String? preferredThoughtLevel;

  /// Legacy convenience getter kept in sync with [glassStyle].
  bool get glassBlur => glassStyle != GlassMaterialStyle.solid;

  /// Legacy convenience getter kept in sync with [toolPermission].
  bool get autoApproveCommands =>
      toolPermission == AgyToolPermission.alwaysProceed;

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  Locale? get locale => switch (localeCode) {
    'zh' => const Locale('zh', 'CN'),
    'en' => const Locale('en'),
    _ => null,
  };

  AppSettings copyWith({
    bool? loaded,
    ThemeMode? themeMode,
    AppAccentId? accent,
    int? Function()? customAccentColor,
    bool? wallpaperDynamicColor,
    String? launcherIcon,
    SlimModeConfig? slimMode,
    GlassMaterialStyle? glassStyle,
    bool? glassBlur,
    double? glassTransparency,
    bool? liquidDispersion,
    bool? reducedGlass,
    double? liquidIntensity,
    bool? fluidMotion,
    HapticPreference? hapticPreference,
    bool? hideStatusBar,
    double? chatTextScale,
    bool? foldCompletedTurns,
    String? localeCode,
    LocalAuthMode? authMode,
    String? apiKey,
    String? customBaseUrl,
    bool? autoStartLocalEngine,
    LocalRuntimeMode? localRuntimeMode,
    bool? runtimeModeChosen,
    bool? phoneStorage,
    AgyAgentMode? agentMode,
    String? activeMainAgent,
    AgyToolPermission? toolPermission,
    AgyArtifactReviewPolicy? artifactReviewPolicy,
    bool? allowNonWorkspaceAccess,
    AgyQueuedMessageBehavior? queuedBehavior,
    bool? notifyOnTurnComplete,
    bool? notifyOnApproval,
    bool? liveActivityEnabled,
    bool? keepScreenOnWhileRunning,
    bool? keepCpuAwakeWhileEngineRunning,
    bool? silentAudioAntiFreeze,
    bool? autoShizukuKeepAlive,
    String? Function()? wallpaperPath,
    double? wallpaperOpacity,
    bool? quickPanelSwipe,
    String? Function()? preferredModelId,
    String? Function()? preferredThoughtLevel,
  }) => AppSettings(
    loaded: loaded ?? this.loaded,
    themeMode: themeMode ?? this.themeMode,
    accent: accent ?? this.accent,
    customAccentColor: customAccentColor == null
        ? this.customAccentColor
        : customAccentColor(),
    wallpaperDynamicColor: wallpaperDynamicColor ?? this.wallpaperDynamicColor,
    launcherIcon: launcherIcon ?? this.launcherIcon,
    slimMode: slimMode ?? this.slimMode,
    glassStyle: glassStyle ??
        (glassBlur == null
            ? this.glassStyle
            : (glassBlur
                  ? (this.glassStyle == GlassMaterialStyle.solid
                        ? GlassMaterialStyle.liquid
                        : this.glassStyle)
                  : GlassMaterialStyle.solid)),
    glassTransparency: glassTransparency ?? this.glassTransparency,
    liquidDispersion: liquidDispersion ?? this.liquidDispersion,
    reducedGlass: reducedGlass ?? this.reducedGlass,
    liquidIntensity: liquidIntensity ?? this.liquidIntensity,
    fluidMotion: fluidMotion ?? this.fluidMotion,
    hapticPreference: hapticPreference ?? this.hapticPreference,
    hideStatusBar: hideStatusBar ?? this.hideStatusBar,
    chatTextScale: chatTextScale ?? this.chatTextScale,
    foldCompletedTurns: foldCompletedTurns ?? this.foldCompletedTurns,
    localeCode: localeCode ?? this.localeCode,
    authMode: authMode ?? this.authMode,
    apiKey: apiKey ?? this.apiKey,
    customBaseUrl: customBaseUrl ?? this.customBaseUrl,
    autoStartLocalEngine: autoStartLocalEngine ?? this.autoStartLocalEngine,
    localRuntimeMode: localRuntimeMode ?? this.localRuntimeMode,
    runtimeModeChosen: runtimeModeChosen ?? this.runtimeModeChosen,
    phoneStorage: phoneStorage ?? this.phoneStorage,
    agentMode: agentMode ?? this.agentMode,
    activeMainAgent: activeMainAgent ?? this.activeMainAgent,
    toolPermission: toolPermission ?? this.toolPermission,
    artifactReviewPolicy: artifactReviewPolicy ?? this.artifactReviewPolicy,
    allowNonWorkspaceAccess:
        allowNonWorkspaceAccess ?? this.allowNonWorkspaceAccess,
    queuedBehavior: queuedBehavior ?? this.queuedBehavior,
    notifyOnTurnComplete: notifyOnTurnComplete ?? this.notifyOnTurnComplete,
    notifyOnApproval: notifyOnApproval ?? this.notifyOnApproval,
    liveActivityEnabled: liveActivityEnabled ?? this.liveActivityEnabled,
    keepScreenOnWhileRunning:
        keepScreenOnWhileRunning ?? this.keepScreenOnWhileRunning,
    keepCpuAwakeWhileEngineRunning:
        keepCpuAwakeWhileEngineRunning ?? this.keepCpuAwakeWhileEngineRunning,
    silentAudioAntiFreeze: silentAudioAntiFreeze ?? this.silentAudioAntiFreeze,
    autoShizukuKeepAlive: autoShizukuKeepAlive ?? this.autoShizukuKeepAlive,
    wallpaperPath: wallpaperPath == null ? this.wallpaperPath : wallpaperPath(),
    wallpaperOpacity: wallpaperOpacity ?? this.wallpaperOpacity,
    quickPanelSwipe: quickPanelSwipe ?? this.quickPanelSwipe,
    preferredModelId: preferredModelId == null
        ? this.preferredModelId
        : preferredModelId(),
    preferredThoughtLevel: preferredThoughtLevel == null
        ? this.preferredThoughtLevel
        : preferredThoughtLevel(),
  );
}

final secureStorageProvider = Provider<FlutterSecureStorage>(
  (ref) => const FlutterSecureStorage(),
);

class SettingsController extends Notifier<AppSettings> {
  static const _kThemeMode = 'agy.themeMode';
  static const _kAccent = 'agy.accent';
  static const _kCustomAccent = 'agy.customAccentColor';
  static const _kWallpaperDynamicColor = 'agy.wallpaperDynamicColor';
  static const _kLauncherIcon = 'agy.launcherIcon';
  static const _kSlimMode = 'agy.slimMode';
  static const _kGlassBlur = 'agy.glassBlur';
  static const _kGlassStyle = 'agy.glassStyle';
  static const _kGlassTransparency = 'agy.glassTransparency';
  static const _kLiquidDispersion = 'agy.liquidDispersion';
  static const _kReducedGlass = 'agy.reducedGlass';
  static const _kLiquidIntensity = 'agy.liquidIntensity';
  static const _kFluidMotion = 'agy.fluidMotion';
  static const _kHapticPreference = 'agy.hapticPreference';
  static const _kHideStatusBar = 'agy.hideStatusBar';
  static const _kChatTextScale = 'agy.chatTextScale';
  static const _kFoldTurns = 'agy.foldCompletedTurns';
  static const _kLocaleCode = 'agy.localeCode';
  static const _kAuthMode = 'agy.authMode';
  static const _kBaseUrl = 'agy.customBaseUrl';
  static const _kAutoStart = 'agy.autoStartLocal';
  static const _kLocalRuntimeMode = 'agy.localRuntimeMode';
  static const _kRuntimeModeChosen = 'agy.runtimeModeChosen';
  static const _kPhoneStorage = 'agy.phoneStorage';
  static const _kAutoApproveLegacy = 'agy.autoApproveCommands';
  static const _kAgentMode = 'agy.agentMode';
  static const _kActiveMainAgent = 'agy.activeMainAgent';
  static const _kToolPermission = 'agy.toolPermission';
  static const _kArtifactReview = 'agy.artifactReviewPolicy';
  static const _kAllowNonWs = 'agy.allowNonWorkspaceAccess';
  static const _kQueuedBehavior = 'agy.queuedBehavior';
  static const _kNotifyComplete = 'agy.notifyOnTurnComplete';
  static const _kNotifyApproval = 'agy.notifyOnApproval';
  static const _kLiveActivity = 'agy.liveActivityEnabled';
  static const _kKeepScreenOn = 'agy.keepScreenOnWhileRunning';
  static const _kKeepCpuAwake = 'agy.keepCpuAwakeWhileEngineRunning';
  static const _kSilentAudioAntiFreeze = 'agy.silentAudioAntiFreeze';
  static const _kAutoShizukuKeepAlive = 'agy.autoShizukuKeepAlive';
  static const _kWallpaperPath = 'agy.wallpaperPath';
  static const _kWallpaperOpacity = 'agy.wallpaperOpacity';
  static const _kQuickPanelSwipe = 'agy.quickPanelSwipe';
  static const _kPreferredModel = 'agy.preferredModelId';
  static const _kPreferredThought = 'agy.preferredThoughtLevel';
  static const _kApiKey = 'agy.secret.geminiApiKey';

  @override
  AppSettings build() {
    unawaited(_load());
    return const AppSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var apiKey = '';
      try {
        apiKey = await ref.read(secureStorageProvider).read(key: _kApiKey) ?? '';
      } catch (_) {}

      final themeIdx = prefs.getInt(_kThemeMode);
      final themeMode = themeIdx != null &&
              themeIdx >= 0 &&
              themeIdx < ThemeMode.values.length
          ? ThemeMode.values[themeIdx]
          : ThemeMode.system;

      final savedToolPerm = prefs.getString(_kToolPermission);
      final legacyAutoApprove = prefs.getBool(_kAutoApproveLegacy) ?? false;
      final toolPermission = savedToolPerm != null
          ? AgyToolPermission.parse(savedToolPerm)
          : (legacyAutoApprove
                ? AgyToolPermission.alwaysProceed
                : AgyToolPermission.requestReview);

      final legacyGlassBlur = prefs.getBool(_kGlassBlur) ?? true;
      final glassStyle = GlassMaterialStyle.parse(
        prefs.getString(_kGlassStyle),
        fallbackBlur: legacyGlassBlur,
      );

      var slimMode = const SlimModeConfig();
      final rawSlim = prefs.getString(_kSlimMode);
      if (rawSlim != null && rawSlim.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawSlim);
          if (decoded is Map) {
            slimMode = SlimModeConfig.fromJson(
              decoded.map((k, v) => MapEntry(k.toString(), v)),
            );
          }
        } catch (_) {}
      }

      final hapticPreference = HapticPreference.parse(
        prefs.getString(_kHapticPreference),
      );
      AppHaptics.configure(preference: hapticPreference);

      if (!ref.mounted) return;
      final loadedLocaleCode = prefs.getString(_kLocaleCode) ?? 'system';
      AppStrings.syncLocaleCode(loadedLocaleCode);
      try {
        unawaited(
          _localeSystemChannel
              .invokeMethod<bool>('setLocaleCode', {'code': loadedLocaleCode})
              .catchError((_) => false),
        );
      } catch (_) {}
      state = AppSettings(
        loaded: true,
        themeMode: themeMode,
        accent: AppAccentId.parse(prefs.getString(_kAccent)),
        customAccentColor: prefs.getInt(_kCustomAccent),
        wallpaperDynamicColor: prefs.getBool(_kWallpaperDynamicColor) ?? false,
        launcherIcon: normalizeLauncherIconId(prefs.getString(_kLauncherIcon)),
        slimMode: slimMode,
        glassStyle: glassStyle,
        glassTransparency: (prefs.getDouble(_kGlassTransparency) ?? 1.0).clamp(
          0.0,
          1.0,
        ),
        liquidDispersion: prefs.getBool(_kLiquidDispersion) ?? false,
        reducedGlass: prefs.getBool(_kReducedGlass) ?? false,
        liquidIntensity: (prefs.getDouble(_kLiquidIntensity) ?? 0.7).clamp(
          0.4,
          1.6,
        ),
        fluidMotion: prefs.getBool(_kFluidMotion) ?? true,
        hapticPreference: hapticPreference,
        hideStatusBar: prefs.getBool(_kHideStatusBar) ?? true,
        chatTextScale: (prefs.getDouble(_kChatTextScale) ?? 1.0).clamp(0.85, 1.3),
        foldCompletedTurns: prefs.getBool(_kFoldTurns) ?? false,
        localeCode: loadedLocaleCode,
        authMode: LocalAuthMode.parse(prefs.getString(_kAuthMode)),
        apiKey: apiKey,
        customBaseUrl: prefs.getString(_kBaseUrl) ?? '',
        autoStartLocalEngine: prefs.getBool(_kAutoStart) ?? true,
        localRuntimeMode: LocalRuntimeMode.parse(
          prefs.getString(_kLocalRuntimeMode),
        ),
        runtimeModeChosen: prefs.getBool(_kRuntimeModeChosen) ?? false,
        phoneStorage: prefs.getBool(_kPhoneStorage) ?? false,
        agentMode: AgyAgentMode.parse(prefs.getString(_kAgentMode)),
        activeMainAgent: normalizeMainAgentName(
          prefs.getString(_kActiveMainAgent),
        ),
        toolPermission: toolPermission,
        artifactReviewPolicy: AgyArtifactReviewPolicy.parse(
          prefs.getString(_kArtifactReview),
        ),
        allowNonWorkspaceAccess: prefs.getBool(_kAllowNonWs) ?? false,
        queuedBehavior: AgyQueuedMessageBehavior.parse(
          prefs.getString(_kQueuedBehavior),
        ),
        notifyOnTurnComplete: prefs.getBool(_kNotifyComplete) ?? true,
        notifyOnApproval: prefs.getBool(_kNotifyApproval) ?? true,
        liveActivityEnabled: prefs.getBool(_kLiveActivity) ?? true,
        keepScreenOnWhileRunning: prefs.getBool(_kKeepScreenOn) ?? true,
        keepCpuAwakeWhileEngineRunning: prefs.getBool(_kKeepCpuAwake) ?? false,
        silentAudioAntiFreeze: prefs.getBool(_kSilentAudioAntiFreeze) ?? false,
        autoShizukuKeepAlive: prefs.getBool(_kAutoShizukuKeepAlive) ?? false,
        wallpaperPath: prefs.getString(_kWallpaperPath),
        wallpaperOpacity: (prefs.getDouble(_kWallpaperOpacity) ?? 0.22).clamp(
          0.08,
          0.55,
        ),
        quickPanelSwipe: prefs.getBool(_kQuickPanelSwipe) ?? true,
        preferredModelId: prefs.getString(_kPreferredModel),
        preferredThoughtLevel: prefs.getString(_kPreferredThought),
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> setLocaleCode(String code) async {
    AppStrings.syncLocaleCode(code);
    state = state.copyWith(localeCode: code);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLocaleCode, code);
    unawaited(
      _localeSystemChannel
          .invokeMethod<bool>('setLocaleCode', {'code': code})
          .catchError((_) => false),
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kThemeMode, mode.index);
  }

  Future<void> setAccent(AppAccentId accent) async {
    state = state.copyWith(
      accent: accent,
      customAccentColor: () => null,
      wallpaperDynamicColor: false,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAccent, accent.name);
    await prefs.remove(_kCustomAccent);
    await prefs.setBool(_kWallpaperDynamicColor, false);
  }

  Future<void> setCustomAccentColor(
    int? argb, {
    bool fromWallpaper = false,
  }) async {
    state = state.copyWith(
      customAccentColor: () => argb,
      wallpaperDynamicColor: fromWallpaper,
    );
    final prefs = await SharedPreferences.getInstance();
    if (argb == null) {
      await prefs.remove(_kCustomAccent);
    } else {
      await prefs.setInt(_kCustomAccent, argb);
    }
    await prefs.setBool(_kWallpaperDynamicColor, fromWallpaper);
  }

  Future<bool> setWallpaperDynamicColor(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!enabled) {
      state = state.copyWith(
        wallpaperDynamicColor: false,
        customAccentColor: () => null,
      );
      await prefs.setBool(_kWallpaperDynamicColor, false);
      await prefs.remove(_kCustomAccent);
      return true;
    }
    final path = state.wallpaperPath;
    if (path == null || path.isEmpty) {
      state = state.copyWith(wallpaperDynamicColor: true);
      await prefs.setBool(_kWallpaperDynamicColor, true);
      return false;
    }
    final extracted = await extractDominantColorFromFile(path);
    if (!ref.mounted) return false;
    if (extracted != null) {
      final argb = extracted.toARGB32();
      state = state.copyWith(
        wallpaperDynamicColor: true,
        customAccentColor: () => argb,
      );
      await prefs.setBool(_kWallpaperDynamicColor, true);
      await prefs.setInt(_kCustomAccent, argb);
      return true;
    }
    state = state.copyWith(wallpaperDynamicColor: true);
    await prefs.setBool(_kWallpaperDynamicColor, true);
    return false;
  }

  Future<void> setLauncherIcon(String iconId) async {
    final normalized = normalizeLauncherIconId(iconId);
    state = state.copyWith(launcherIcon: normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLauncherIcon, normalized);
  }

  Future<void> setSlimMode(SlimModeConfig config) async {
    state = state.copyWith(slimMode: config);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSlimMode, jsonEncode(config.toJson()));
  }

  Future<void> setGlassStyle(GlassMaterialStyle style) async {
    state = state.copyWith(glassStyle: style);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kGlassStyle, style.wireValue);
    await prefs.setBool(_kGlassBlur, style != GlassMaterialStyle.solid);
  }

  Future<void> setGlassBlur(bool enabled) async {
    final nextStyle = enabled
        ? (state.glassStyle == GlassMaterialStyle.solid
              ? GlassMaterialStyle.liquid
              : state.glassStyle)
        : GlassMaterialStyle.solid;
    await setGlassStyle(nextStyle);
  }

  Future<void> setGlassTransparency(
    double transparency, {
    bool persist = true,
  }) async {
    final clamped = transparency.clamp(0.0, 1.0);
    if ((state.glassTransparency - clamped).abs() > 1e-6) {
      state = state.copyWith(glassTransparency: clamped);
    }
    if (!persist) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kGlassTransparency, clamped);
  }

  Future<void> setLiquidDispersion(bool enabled) async {
    state = state.copyWith(liquidDispersion: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLiquidDispersion, enabled);
  }

  Future<void> setReducedGlass(bool enabled) async {
    state = state.copyWith(reducedGlass: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kReducedGlass, enabled);
  }

  Future<void> setLiquidIntensity(
    double intensity, {
    bool persist = true,
  }) async {
    final clamped = intensity.clamp(0.4, 1.6);
    if ((state.liquidIntensity - clamped).abs() > 1e-6) {
      state = state.copyWith(liquidIntensity: clamped);
    }
    if (!persist) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kLiquidIntensity, clamped);
  }

  Future<void> setFluidMotion(bool enabled) async {
    state = state.copyWith(fluidMotion: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFluidMotion, enabled);
  }

  Future<void> setHapticPreference(HapticPreference preference) async {
    state = state.copyWith(hapticPreference: preference);
    AppHaptics.configure(preference: preference);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHapticPreference, preference.wireValue);
  }

  Future<void> setHideStatusBar(bool enabled) async {
    state = state.copyWith(hideStatusBar: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHideStatusBar, enabled);
  }

  Future<void> setChatTextScale(double scale) async {
    final clamped = scale.clamp(0.85, 1.3);
    state = state.copyWith(chatTextScale: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kChatTextScale, clamped);
  }

  Future<void> setFoldCompletedTurns(bool enabled) async {
    state = state.copyWith(foldCompletedTurns: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFoldTurns, enabled);
  }

  Future<void> setAutoStartLocalEngine(bool enabled) async {
    state = state.copyWith(autoStartLocalEngine: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoStart, enabled);
  }

  Future<void> setLocalRuntimeMode(
    LocalRuntimeMode mode, {
    bool markChosen = true,
  }) async {
    state = state.copyWith(
      localRuntimeMode: mode,
      runtimeModeChosen: markChosen ? true : state.runtimeModeChosen,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLocalRuntimeMode, mode.wireValue);
    if (markChosen) {
      await prefs.setBool(_kRuntimeModeChosen, true);
    }
  }

  Future<void> markRuntimeModeChosen() async {
    if (state.runtimeModeChosen) return;
    state = state.copyWith(runtimeModeChosen: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kRuntimeModeChosen, true);
  }

  Future<void> setPhoneStorage(bool enabled) async {
    state = state.copyWith(phoneStorage: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPhoneStorage, enabled);
  }

  Future<void> setAgentMode(AgyAgentMode mode) async {
    state = state.copyWith(agentMode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAgentMode, mode.wireValue);
  }

  Future<void> setActiveMainAgent(String agentName) async {
    final clean = normalizeMainAgentName(agentName);
    state = state.copyWith(activeMainAgent: clean);
    final prefs = await SharedPreferences.getInstance();
    if (clean.isEmpty) {
      await prefs.remove(_kActiveMainAgent);
    } else {
      await prefs.setString(_kActiveMainAgent, clean);
    }
  }

  Future<void> setToolPermission(AgyToolPermission permission) async {
    state = state.copyWith(toolPermission: permission);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kToolPermission, permission.wireValue);
    await prefs.setBool(
      _kAutoApproveLegacy,
      permission == AgyToolPermission.alwaysProceed,
    );
  }

  Future<void> setAutoApproveCommands(bool enabled) => setToolPermission(
    enabled ? AgyToolPermission.alwaysProceed : AgyToolPermission.requestReview,
  );

  Future<void> setArtifactReviewPolicy(AgyArtifactReviewPolicy policy) async {
    state = state.copyWith(artifactReviewPolicy: policy);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kArtifactReview, policy.wireValue);
  }

  Future<void> setAllowNonWorkspaceAccess(bool enabled) async {
    state = state.copyWith(allowNonWorkspaceAccess: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAllowNonWs, enabled);
  }

  Future<void> setQueuedBehavior(AgyQueuedMessageBehavior behavior) async {
    state = state.copyWith(queuedBehavior: behavior);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kQueuedBehavior, behavior.wireValue);
  }

  Future<void> setNotifyOnTurnComplete(bool enabled) async {
    state = state.copyWith(notifyOnTurnComplete: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNotifyComplete, enabled);
  }

  Future<void> setNotifyOnApproval(bool enabled) async {
    state = state.copyWith(notifyOnApproval: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNotifyApproval, enabled);
  }

  Future<void> setLiveActivityEnabled(bool enabled) async {
    state = state.copyWith(liveActivityEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLiveActivity, enabled);
  }

  Future<void> setKeepScreenOnWhileRunning(bool enabled) async {
    state = state.copyWith(keepScreenOnWhileRunning: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kKeepScreenOn, enabled);
  }

  Future<void> setKeepCpuAwakeWhileEngineRunning(bool enabled) async {
    state = state.copyWith(keepCpuAwakeWhileEngineRunning: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kKeepCpuAwake, enabled);
  }

  Future<void> setSilentAudioAntiFreeze(bool enabled) async {
    state = state.copyWith(silentAudioAntiFreeze: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSilentAudioAntiFreeze, enabled);
  }

  Future<void> setAutoShizukuKeepAlive(bool enabled) async {
    state = state.copyWith(autoShizukuKeepAlive: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoShizukuKeepAlive, enabled);
  }

  Future<void> setWallpaperPath(String? path) async {
    final clean = (path == null || path.isEmpty) ? null : path;
    state = state.copyWith(wallpaperPath: () => clean);
    final prefs = await SharedPreferences.getInstance();
    if (clean == null) {
      await prefs.remove(_kWallpaperPath);
      if (state.wallpaperDynamicColor) {
        state = state.copyWith(customAccentColor: () => null);
        await prefs.remove(_kCustomAccent);
      }
    } else {
      await prefs.setString(_kWallpaperPath, clean);
      if (state.wallpaperDynamicColor) {
        final extracted = await extractDominantColorFromFile(clean);
        if (ref.mounted && extracted != null) {
          final argb = extracted.toARGB32();
          state = state.copyWith(customAccentColor: () => argb);
          await prefs.setInt(_kCustomAccent, argb);
        }
      }
    }
  }

  Future<void> setWallpaperOpacity(
    double opacity, {
    bool persist = true,
  }) async {
    final clamped = opacity.clamp(0.08, 0.55);
    state = state.copyWith(wallpaperOpacity: clamped);
    if (!persist) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kWallpaperOpacity, clamped);
  }

  Future<void> setQuickPanelSwipe(bool enabled) async {
    state = state.copyWith(quickPanelSwipe: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kQuickPanelSwipe, enabled);
  }

  Future<void> setPreferredModelId(String? modelId) async {
    final clean = modelId?.trim();
    final value = (clean == null || clean.isEmpty) ? null : clean;
    state = state.copyWith(preferredModelId: () => value);
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(_kPreferredModel);
    } else {
      await prefs.setString(_kPreferredModel, value);
    }
  }

  Future<void> setPreferredThoughtLevel(String? level) async {
    final clean = level?.trim();
    final value = (clean == null || clean.isEmpty) ? null : clean;
    state = state.copyWith(preferredThoughtLevel: () => value);
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(_kPreferredThought);
    } else {
      await prefs.setString(_kPreferredThought, value);
    }
  }

  Future<void> setAuthConfig({
    required LocalAuthMode mode,
    String? apiKey,
    String? customBaseUrl,
  }) async {
    final nextKey = apiKey ?? state.apiKey;
    final nextBase = customBaseUrl ?? state.customBaseUrl;
    state = state.copyWith(
      authMode: mode,
      apiKey: nextKey,
      customBaseUrl: nextBase,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAuthMode, mode.wireValue);
    await prefs.setString(_kBaseUrl, nextBase);
    try {
      if (nextKey.trim().isEmpty) {
        await ref.read(secureStorageProvider).delete(key: _kApiKey);
      } else {
        await ref.read(secureStorageProvider).write(
          key: _kApiKey,
          value: nextKey.trim(),
        );
      }
    } catch (_) {}
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);
