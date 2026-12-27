// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_strings.dart';
import '../../runtime/runtime_models.dart';
import '../../state/agy_config_state.dart';
import '../../state/hosts_state.dart';
import '../../state/live_activity_state.dart';
import '../../state/pet_state.dart';
import '../../state/phone_state.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../../state/system_state.dart';
import '../../state/voice_state.dart';
import '../../state/workspaces_state.dart';
import '../chat/permission_controls.dart';
import '../common/app_haptics.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/overview_card.dart';
import '../common/pressable.dart';
import '../common/search_capsule.dart';
import '../common/settings_widgets.dart';
import '../common/status_chip.dart';
import '../engine/engine_screen.dart';
import '../engine/runtime_mode_sheet.dart';
import '../features/agy_customizations_pages.dart';
import '../features/agy_extensions_pages.dart';
import '../pet/starling_pet.dart';
import '../phone/phone_control_screen.dart';
import '../remote/ssh_hosts_screen.dart';
import '../share/share_screen.dart';
import '../shell/brand_mark.dart';
import '../shell/page_frame.dart';
import '../system/keep_alive_screen.dart';
import '../theme/theme.dart';
import '../workspace/workspaces_ui.dart';
import 'settings_search_page.dart';
import 'slim_mode_page.dart';

/// One hue per group on the settings hub (exact DSH Go SettingsHues).
abstract final class SettingsHues {
  static const ai = 0;
  static const abilities = 4;
  static const appearance = 1;
  static const general = 5;
  static const hosts = 6;
  static const help = 7;
}

const _chatTextScales = <(double, String, String)>[
  (0.9, '小', 'S'),
  (1.0, '标准', 'M'),
  (1.1, '大', 'L'),
  (1.2, '特大', 'XL'),
];

String _maskKey(String key) {
  final t = key.trim();
  if (t.length <= 8) return '••••••••';
  return '${t.substring(0, 4)}••••${t.substring(t.length - 4)}';
}

(StatusTone, String) _engineBadge(RuntimeStatus status) => switch (status.phase) {
  RuntimePhase.running => (StatusTone.ok, tr('运行中', 'Running')),
  RuntimePhase.starting || RuntimePhase.installing => (StatusTone.busy, tr('准备中', 'Preparing')),
  RuntimePhase.error => (StatusTone.error, tr('异常', 'Error')),
  RuntimePhase.installed => (StatusTone.idle, tr('已停止', 'Stopped')),
  RuntimePhase.stopping => (StatusTone.idle, tr('停止中', 'Stopping')),
  RuntimePhase.notInstalled => (StatusTone.warn, tr('未安装', 'Not installed')),
};

/// Settings hub mirroring DSH Go's exact information architecture:
/// Search capsule + Overview card (Auth + live engine footer), then six hue-grouped sections.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final runtime = ref.watch(localRuntimeProvider);
    final phone = ref.watch(phoneControlProvider);
    final pet = ref.watch(petSettingsProvider);
    final hosts = ref.watch(hostsProvider);
    final sys = ref.watch(systemToolsProvider);
    final agyConfig = ref.watch(agyConfigProvider);
    final wsCount = ref.watch(
      workspacesProvider.select((w) => w.workspaces.length),
    );
    final colors = DshColors.of(context);
    final notifier = ref.read(settingsProvider.notifier);
    final s = ref.watch(appStringsProvider);

    final (engineTone, engineLabel) = _engineBadge(runtime.status);
    final phoneValue = !phone.enabled
        ? s.tr('已关闭', 'Off')
        : phone.backendReady
        ? s.tr('已开启', 'On')
        : s.tr('还差一步', 'Setup needed');
    final storageValue = settings.phoneStorage
        ? (runtime.storage.granted ? s.tr('已挂载', 'Mounted') : s.tr('需授权', 'Needs permission'))
        : s.tr('未开启', 'Off');
    final permSummary = settings.agentMode == AgyAgentMode.plan
        ? '${s.tr('计划模式', 'Plan')} · ${settings.toolPermission.label}'
        : settings.toolPermission.label;
    final activeAccentLabel = settings.wallpaperDynamicColor
        ? s.tr('壁纸取色', 'Wallpaper')
        : (settings.customAccentColor != null
              ? s.tr('自定义', 'Custom')
              : (s.isEn
                    ? AppAccent.fromId(settings.accent).labelEn
                    : AppAccent.fromId(settings.accent).label));

    return AppPage.list(
      title: s.settings,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: SearchCapsuleButton(
            hint: s.searchSettingsHint,
            onTap: () => _push(context, const SettingsSearchPage()),
          ),
        ),
        const SettingsOverview(),
        SettingsSection(
          title: s.sectionAiWorkspace,
          children: [
            SettingsTile(
              icon: AppIcons.providers,
              tint: SettingsHues.ai,
              title: s.authAndEngine,
              value: Text(
                settings.authMode == LocalAuthMode.geminiApiKey
                    ? 'Gemini API Key'
                    : s.tr('Google 账号', 'Google Account'),
              ),
              onTap: () => _push(context, const EngineScreen()),
            ),
            SettingsTile(
              icon: settings.toolPermission.isHighRisk
                  ? AppIcons.permissionRisky
                  : AppIcons.permissions,
              tint: settings.toolPermission.isHighRisk ? 3 : SettingsHues.ai,
              title: s.permissions,
              value: Text(
                permSummary,
                style: settings.toolPermission.isHighRisk
                    ? TextStyle(color: colors.danger)
                    : null,
              ),
              onTap: () => _push(context, const PermissionPage()),
            ),
            SettingsTile(
              icon: AppIcons.plugin,
              tint: SettingsHues.ai,
              title: s.mcpServers,
              value: Text('${agyConfig.mcpServers.length}'),
              onTap: () => _push(context, const McpServersPage()),
            ),
            SettingsTile(
              icon: AppIcons.skill,
              tint: SettingsHues.ai,
              title: s.skillsAndRules,
              value: Text('${agyConfig.skills.length}'),
              onTap: () => _push(context, const SkillsAndRulesPage()),
            ),
            SettingsTile(
              icon: AppIcons.subagents,
              tint: SettingsHues.ai,
              title: s.customAgents,
              value: Text('${agyConfig.customAgents.length}'),
              onTap: () => _push(context, const CustomAgentsPage()),
            ),
            SettingsTile(
              icon: AppIcons.workflow,
              tint: SettingsHues.ai,
              title: s.hooks,
              value: Text('${agyConfig.hooks.length}'),
              onTap: () => _push(context, const HooksPage()),
            ),
            SettingsTile(
              icon: AppIcons.artifacts,
              tint: SettingsHues.ai,
              title: s.plugins,
              value: Text('${agyConfig.plugins.length}'),
              onTap: () => _push(context, const PluginsPage()),
            ),
            SettingsTile(
              icon: AppIcons.configure,
              tint: SettingsHues.ai,
              title: s.engineParams,
              onTap: () => _push(context, const AgyEngineParamsPage()),
            ),
            SettingsTile(
              icon: AppIcons.workspace,
              tint: SettingsHues.ai,
              title: s.workspaceManagement,
              value: Text('$wsCount'),
              onTap: () => _push(context, const WorkspacesPage()),
            ),
            SettingsTile(
              icon: AppIcons.phoneStorage,
              tint: SettingsHues.ai,
              title: s.phoneStorageMount,
              value: Text(
                storageValue,
                style: settings.phoneStorage && !runtime.storage.granted
                    ? TextStyle(color: colors.warning)
                    : null,
              ),
              onTap: () => _push(context, const PhoneStoragePage()),
            ),
          ],
        ),
        SettingsSection(
          title: s.sectionAbilities,
          children: [
            SettingsTile(
              icon: AppIcons.phoneControl,
              tint: SettingsHues.abilities,
              title: s.tr('手机操控（MCP）', 'Phone Control (MCP)'),
              value: Text(
                phoneValue,
                style: phoneValue == s.tr('还差一步', 'Setup needed')
                    ? TextStyle(color: colors.warning)
                    : null,
              ),
              onTap: () => _push(context, const PhoneControlScreen()),
            ),
            SettingsTile(
              icon: AppIcons.voice,
              tint: SettingsHues.abilities,
              title: s.voiceAndTts,
              onTap: () => _push(context, const VoiceSettingsPage()),
            ),
            SettingsTile(
              icon: AppIcons.share,
              tint: SettingsHues.abilities,
              title: s.tr('分享与对话回放', 'Share & Replay'),
              onTap: () => _push(context, const ShareScreen()),
            ),
          ],
        ),
        SettingsSection(
          title: s.sectionAppearance,
          children: [
            SettingsTile(
              icon: AppIcons.theme,
              tint: SettingsHues.appearance,
              title: s.appearance,
              value: Text('${settings.glassStyle.label} · $activeAccentLabel'),
              onTap: () => _push(context, const AppearancePage()),
            ),
            SettingsSegmentTile<double>(
              icon: AppIcons.textSize,
              tint: SettingsHues.appearance,
              title: s.chatTextSize,
              segments: [
                for (final (scale, labelZh, labelEn) in _chatTextScales)
                  PillSegment(scale, s.tr(labelZh, labelEn)),
              ],
              selected: settings.chatTextScale,
              onChanged: (scale) => unawaited(notifier.setChatTextScale(scale)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.foldTurns,
              tint: SettingsHues.appearance,
              title: s.foldTurns,
              subtitle: s.tr('一轮回答结束后将过程收成单行摘要', 'Collapse reasoning & tools into a one-line summary'),
              value: settings.foldCompletedTurns,
              onChanged: (v) => unawaited(notifier.setFoldCompletedTurns(v)),
            ),
            SettingsTile(
              icon: AppIcons.pet,
              tint: SettingsHues.appearance,
              title: s.pet,
              value: Text(pet.showInApp ? s.tr('已显示', 'Shown') : s.tr('已隐藏', 'Hidden')),
              onTap: () => _push(context, const PetSettingsPage()),
            ),
          ],
        ),
        SettingsSection(
          title: s.sectionGeneral,
          children: [
            SettingsSegmentTile<String>(
              icon: AppIcons.translate,
              tint: SettingsHues.general,
              title: s.language,
              segments: [
                PillSegment('system', s.followSystem),
                const PillSegment('zh', '中文'),
                const PillSegment('en', 'English'),
              ],
              selected: settings.localeCode,
              onChanged: (code) => unawaited(notifier.setLocaleCode(code)),
            ),
            SettingsTile(
              icon: AppIcons.configure,
              tint: SettingsHues.general,
              title: s.slimMode,
              value: Text(
                settings.slimMode.hiddenCount == 0
                    ? s.tr('完整', 'Full')
                    : s.tr('隐藏 ${settings.slimMode.hiddenCount} 项', '${settings.slimMode.hiddenCount} hidden'),
              ),
              onTap: () => _push(context, const SlimModePage()),
            ),
            SettingsTile(
              icon: AppIcons.notifications,
              tint: SettingsHues.general,
              title: s.notifications,
              value: Text(
                settings.liveActivityEnabled ||
                        settings.notifyOnApproval ||
                        settings.notifyOnTurnComplete
                    ? s.tr('已开启', 'On')
                    : s.tr('已关闭', 'Off'),
              ),
              onTap: () => _push(context, const NotificationSettingsPage()),
            ),
            SettingsSwitchTile(
              icon: AppIcons.tip,
              tint: SettingsHues.general,
              title: s.keepScreenOn,
              subtitle: s.tr(
                '停留在 App 页面且模型思考/执行期间不自动熄屏，结束后恢复正常',
                'Keep the screen awake during active turns while app is open',
              ),
              value: settings.keepScreenOnWhileRunning,
              onChanged: (v) =>
                  unawaited(notifier.setKeepScreenOnWhileRunning(v)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.sidebar,
              tint: SettingsHues.general,
              title: s.quickPanelSwipe,
              subtitle: s.tr(
                '在对话页向左轻滑打开快捷导航与会话控制',
                'Swipe left in chat to open quick navigation & controls',
              ),
              value: settings.quickPanelSwipe,
              onChanged: (v) => unawaited(notifier.setQuickPanelSwipe(v)),
            ),
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: SettingsHues.general,
              title: s.tr('后台保活与更新', 'Keep-Alive & Updates'),
              value: Text(
                sys.device.ignoringBatteryOptimizations
                    ? s.tr('已放行', 'Allowed')
                    : s.tr('建议设置', 'Recommended'),
                style: !sys.device.ignoringBatteryOptimizations
                    ? TextStyle(color: colors.warning)
                    : null,
              ),
              onTap: () => _push(context, const KeepAliveScreen()),
            ),
            SettingsTile(
              icon: AppIcons.systemAccess,
              tint: SettingsHues.general,
              title: s.systemAccess,
              subtitle: s.tr('存储、无障碍、悬浮窗与省电策略', 'Storage, accessibility, overlay & battery'),
              onTap: () => _push(context, SystemAccessPage()),
            ),
          ],
        ),
        SettingsSection(
          title: tr('主机', 'Host'),
          children: [
            SettingsTile(
              icon: AppIcons.engine,
              tint: SettingsHues.hosts,
              title: tr('本机引擎', 'Local Engine'),
              value: StatusChip(tone: engineTone, label: engineLabel),
              onTap: () => _push(context, const EngineScreen()),
            ),
            SettingsTile(
              icon: AppIcons.terminal,
              tint: SettingsHues.hosts,
              title: s.tr('本机运行模式', 'Local Runtime Mode'),
              subtitle: settings.localRuntimeMode.description,
              value: Text(settings.localRuntimeMode.shortLabel),
              onTap: () => unawaited(showRuntimeModePickerSheet(context, ref)),
            ),
            SettingsTile(
              icon: AppIcons.remoteHosts,
              tint: SettingsHues.hosts,
              title: s.sshHosts,
              value: hosts.sshHosts.isEmpty
                  ? null
                  : Text(s.tr('${hosts.sshHosts.length} 台主机', '${hosts.sshHosts.length} hosts')),
              onTap: () => _push(context, const SshHostsScreen()),
            ),
          ],
        ),
        SettingsSection(
          title: s.sectionHelp,
          children: [
            SettingsTile(
              icon: AppIcons.diagnostics,
              tint: SettingsHues.help,
              title: s.tr('诊断与日志', 'Diagnostics & Logs'),
              onTap: () => _push(context, const DiagnosticsPage()),
            ),
            SettingsTile(
              icon: AppIcons.info,
              tint: SettingsHues.help,
              title: s.tr('关于 AGY Go', 'About AGY Go'),
              value: Text(
                'v${sys.device.versionName}',
                style: AppType.tabular(Theme.of(context).textTheme.bodyMedium!),
              ),
              onTap: () => _push(context, const AboutPage()),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Center(
            child: AgyBrandMark(size: 18, color: colors.textDisabled),
          ),
        ),
      ],
    );
  }
}

/// Top overview card mirroring DSH Go's SettingsOverview (Auth + Live Engine footer).
class SettingsOverview extends ConsumerWidget {
  const SettingsOverview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final runtime = ref.watch(localRuntimeProvider);
    final hosts = ref.watch(hostsProvider);
    final st = runtime.status;
    final (tone, label) = _engineBadge(st);

    final isKey = settings.authMode == LocalAuthMode.geminiApiKey;
    final title = isKey
        ? (settings.hasApiKey ? 'Gemini API Key' : context.tr('未配置 API Key', 'API Key Not Set'))
        : context.tr('Google 账号登录', 'Google Sign-In');
    final subtitle = isKey
        ? (settings.hasApiKey
              ? _maskKey(settings.apiKey)
              : context.tr('点击配置 Gemini API Key 或切回 OAuth', 'Tap to set Gemini API Key or switch back to OAuth'))
        : context.tr('通过官方 agy acp --login 在本机安全授权', 'Secure local sign-in via official agy acp --login');

    return OverviewCard(
      leading: OverviewGlyph(
        isKey ? AppIcons.apiKey : AppIcons.account,
        tint: isKey ? 4 : 0,
      ),
      title: Text(title),
      subtitle: Text(
        subtitle,
        style: isKey && settings.hasApiKey
            ? AppType.monoLabel(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ).copyWith(fontSize: 13)
            : null,
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const EngineScreen()),
      ),
      footer: OverviewFooter(
        tone: tone,
        text: [
          hosts.active.isLocal ? tr('本机引擎', 'Local Engine') : hosts.activeLabel(),
          label,
          if (st.installedVersion != null) 'agy ${st.installedVersion}',
        ].join(' · '),
      ),
      onFooterTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const EngineScreen()),
      ),
    );
  }
}

/// Phone storage & workspace mounting page mirroring DSH Go's PhoneStorage mounting flow.
class PhoneStoragePage extends ConsumerStatefulWidget {
  const PhoneStoragePage({super.key});

  @override
  ConsumerState<PhoneStoragePage> createState() => _PhoneStoragePageState();
}

class _PhoneStoragePageState extends ConsumerState<PhoneStoragePage> {
  late final AppLifecycleListener _lifecycle;
  bool _pendingEnable = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_handleResume()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(localRuntimeProvider.notifier).refreshStorage());
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _handleResume() async {
    await ref.read(localRuntimeProvider.notifier).refreshStorage();
    if (!mounted) return;
    final granted = ref.read(localRuntimeProvider).storage.granted ||
        ref.read(localRuntimeProvider).status.phoneStorageGranted;
    if (_pendingEnable && granted) {
      _pendingEnable = false;
      await ref.read(localRuntimeProvider.notifier).setPhoneStorage(true);
      if (mounted) {
        showBriefNotice(
          context,
          context.tr('已授权并开启手机存储挂载', 'Permission granted & phone storage mounted'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final runtime = ref.watch(localRuntimeProvider);
    final storage = runtime.storage;
    final st = runtime.status;
    final dsh = DshColors.of(context);

    final mountedNow = settings.phoneStorage && storage.granted;

    return AppPage.list(
      title: context.tr('手机存储挂载', 'Phone Storage Mount'),
      subtitle: Text(
        context.tr(
          '把手机共享存储挂载给本机 Antigravity CLI，参考 DSH Go 挂载机制',
          'Mount shared phone storage into the local Antigravity CLI',
        ),
      ),
      children: [
        OverviewCard(
          leading: OverviewGlyph(
            AppIcons.phoneStorage,
            tint: mountedNow ? 4 : 7,
          ),
          title: Text(
            mountedNow
                ? context.tr('手机存储已挂载', 'Phone Storage Mounted')
                : context.tr('手机存储未挂载', 'Phone Storage Not Mounted'),
          ),
          subtitle: Text(
            mountedNow
                ? context.tr(
                    'agy 可直接访问 /storage/emulated/0 与 ~/手机存储',
                    'agy can directly access /storage/emulated/0 and ~/手机存储',
                  )
                : storage.granted
                ? context.tr(
                    '已获系统文件权限，开启下方开关即可挂载',
                    'Storage permission granted — enable the switch below to mount',
                  )
                : context.tr(
                    '需先向系统申请读写手机文件的权限',
                    'System file access permission is required first',
                  ),
          ),
          footer: OverviewFooter(
            tone: mountedNow
                ? StatusTone.ok
                : storage.granted
                ? StatusTone.idle
                : StatusTone.warn,
            text: storage.granted
                ? context.tr('系统文件权限：已授权', 'System file permission: Granted')
                : context.tr('系统文件权限：未授权', 'System file permission: Not granted'),
          ),
        ),
        SettingsSection(
          title: context.tr('挂载开关', 'Mount Switch'),
          footer: Text(
            context.tr(
              '开启后本机原生 Bionic 与 PRoot Ubuntu 都会同步创建「~/手机存储」快捷入口，并在「工作区管理」中允许直接挂载手机存储。',
              'When enabled, a ~/手机存储 shortcut is created in the local runtime and phone folders can be mounted directly in Workspace Management.',
            ),
          ),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.fileAccess,
              tint: SettingsHues.ai,
              title: context.tr('允许 agy 访问手机文件', 'Allow agy to access phone files'),
              subtitle: context.tr(
                '挂载 /storage/emulated/0 与 ~/手机存储',
                'Mount /storage/emulated/0 and ~/手机存储',
              ),
              value: mountedNow,
              onChanged: (enabled) async {
                if (!enabled) {
                  _pendingEnable = false;
                  await ref
                      .read(localRuntimeProvider.notifier)
                      .setPhoneStorage(false);
                  if (context.mounted) {
                    showBriefNotice(
                      context,
                      context.tr('已关闭手机存储挂载', 'Phone storage mount disabled'),
                    );
                  }
                  return;
                }
                _pendingEnable = true;
                final ok = await ensurePhoneStorageMounted(context, ref);
                if (context.mounted && ok) {
                  _pendingEnable = false;
                  showBriefNotice(
                    context,
                    context.tr('已开启手机存储挂载', 'Phone storage mount enabled'),
                  );
                }
              },
            ),
            SettingsTile(
              icon: AppIcons.systemAccess,
              tint: SettingsHues.general,
              title: storage.granted
                  ? context.tr('重新检查存储权限', 'Re-check storage permission')
                  : context.tr('请求系统存储权限', 'Request storage permission'),
              value: Text(
                storage.granted
                    ? context.tr('已授权', 'Granted')
                    : context.tr('未授权', 'Not granted'),
                style: TextStyle(
                  color: storage.granted ? dsh.success : dsh.warning,
                ),
              ),
              onTap: () async {
                final res = await ref
                    .read(localRuntimeProvider.notifier)
                    .requestStorage();
                if (context.mounted) {
                  showBriefNotice(
                    context,
                    res.granted
                        ? context.tr('已获取手机存储权限', 'Phone storage permission granted')
                        : context.tr(
                            '权限未授予，可尝试下方的「所有文件访问」',
                            'Permission not granted — try "All Files Access" below',
                          ),
                  );
                }
              },
            ),
            SettingsTile(
              icon: AppIcons.openExternal,
              tint: SettingsHues.general,
              title: context.tr('Android 11+ 所有文件访问设置', 'Android 11+ All Files Access'),
              subtitle: context.tr(
                '若系统拦截非媒体文件，在此开启「所有文件访问权限」',
                'Enable "All files access" here if Android blocks non-media files',
              ),
              onTap: () => unawaited(
                ref.read(localRuntimeProvider.notifier).openAllFilesAccess(),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('挂载路径映射', 'Mount Path Mapping'),
          children: [
            InfoRow(
              label: context.tr('手机共享存储', 'Shared phone storage'),
              value: storage.hostPath,
              mono: true,
            ),
            InfoRow(
              label: context.tr('默认工作区', 'Default workspace'),
              value: st.workspacePath ?? '~/workspace',
              mono: true,
            ),
            InfoRow(
              label: context.tr('运行模式', 'Runtime mode'),
              value: switch (st.executionMode) {
                'appine' =>
                  'Appine Host-FUSE (${storage.hostPath} → ${storage.guestPath})',
                'proot' => 'PRoot (-b ${storage.hostPath}:${storage.guestPath})',
                _ => context.tr(
                  'Android 原生 Bionic (直通 + ~/手机存储)',
                  'Android Native Bionic (passthrough + ~/手机存储)',
                ),
              },
            ),
            SettingsTile(
              icon: AppIcons.workspace,
              tint: SettingsHues.ai,
              title: context.tr('管理已挂载的工作区目录', 'Manage mounted workspaces'),
              subtitle: context.tr(
                '选择任意子文件夹作为对话工作区',
                'Choose any subfolder as your chat workspace',
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Appearance settings mirroring DSH Go's AppearancePage with live Liquid Glass preview.
class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final brightness = Theme.of(context).brightness;

    return AppPage.list(
      title: context.tr('外观与液态玻璃', 'Appearance & Liquid Glass'),
      subtitle: Text(
        context.tr(
          '光学透镜折射、棱镜色散、OKLCH 主题色与动效',
          'Optical lens refraction, chromatic dispersion, OKLCH accents & motion',
        ),
      ),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: _LiquidGlassPreviewStage(),
        ),
        SettingsSection(
          title: context.tr('玻璃材质与光学（Liquid Glass）', 'Glass Material & Optics'),
          footer: Text(settings.glassStyle.description),
          children: [
            SettingsSegmentTile<GlassMaterialStyle>(
              icon: AppIcons.edgeGlow,
              tint: SettingsHues.appearance,
              title: context.tr('玻璃质感', 'Glass Style'),
              segments: [
                PillSegment(GlassMaterialStyle.liquid, context.tr('液态玻璃', 'Liquid')),
                PillSegment(GlassMaterialStyle.frosted, context.tr('柔雾磨砂', 'Frosted')),
                PillSegment(GlassMaterialStyle.solid, context.tr('纯色省电', 'Solid')),
              ],
              selected: settings.glassStyle,
              onChanged: (style) => unawaited(notifier.setGlassStyle(style)),
            ),
            if (settings.glassStyle != GlassMaterialStyle.solid)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          context.tr('玻璃通透度', 'Glass Transparency'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const Spacer(),
                        Text(
                          '${(settings.glassTransparency * 100).round()}% · ${settings.glassTransparency >= 0.78 ? context.tr('极透水晶', 'Crystal clear') : settings.glassTransparency <= 0.25 ? context.tr('浓雾遮盖', 'Heavy frost') : context.tr('均衡通透', 'Balanced')}',
                          style: AppType.monoLabel(
                            color: DshColors.of(context).textTertiary,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Text(
                          context.tr('浓雾', 'Dense'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: DshColors.of(context).textTertiary,
                              ),
                        ),
                        Expanded(
                          child: LiquidSlider(
                            key: const ValueKey('glass-transparency-slider'),
                            value: settings.glassTransparency,
                            min: 0.0,
                            max: 1.0,
                            divisions: 20,
                            onChanged: (v) => unawaited(
                              notifier.setGlassTransparency(v, persist: false),
                            ),
                            onChangeEnd: (v) => unawaited(
                              notifier.setGlassTransparency(v, persist: true),
                            ),
                          ),
                        ),
                        Text(
                          context.tr('极透', 'Clear'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: DshColors.of(context).textTertiary,
                              ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            if (settings.glassStyle == GlassMaterialStyle.liquid) ...[
              SettingsSwitchTile(
                icon: AppIcons.theme,
                tint: SettingsHues.appearance,
                title: context.tr('边缘棱镜色散', 'Edge Chromatic Dispersion'),
                subtitle: context.tr(
                  '在曲面玻璃边沿呈现柔和 7 段红蓝光谱色散（参考 AndroidLiquidGlass）',
                  'Subtle prismatic dispersion along curved glass edges',
                ),
                value: settings.liquidDispersion,
                onChanged: (v) => unawaited(notifier.setLiquidDispersion(v)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                child: Row(
                  children: [
                    Text(
                      context.tr('折射与高光强度', 'Refraction & Specular'),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LiquidSlider(
                        key: const ValueKey('liquid-intensity-slider'),
                        value: settings.liquidIntensity,
                        min: 0.4,
                        max: 1.6,
                        divisions: 12,
                        onChanged: (v) => unawaited(
                          notifier.setLiquidIntensity(v, persist: false),
                        ),
                        onChangeEnd: (v) => unawaited(
                          notifier.setLiquidIntensity(v, persist: true),
                        ),
                      ),
                    ),
                    Text(
                      '${(settings.liquidIntensity * 100).round()}%',
                      style: AppType.monoLabel(
                        color: DshColors.of(context).textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        SettingsSection(
          title: context.tr('浅色与深色', 'Light & Dark'),
          children: [
            SettingsSegmentTile<ThemeMode>(
              icon: AppIcons.theme,
              tint: SettingsHues.appearance,
              title: context.tr('界面主题', 'Theme'),
              segments: [
                PillSegment(ThemeMode.system, context.tr('跟随系统', 'System')),
                PillSegment(ThemeMode.light, context.tr('浅色', 'Light')),
                PillSegment(ThemeMode.dark, context.tr('深色', 'Dark')),
              ],
              selected: settings.themeMode,
              onChanged: (m) => unawaited(notifier.setThemeMode(m)),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('主题配色与动态取色', 'Accent & Dynamic Colors'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final preset in AppAccent.presets)
                    _AccentPill(
                      preset: preset,
                      color: preset.seedFor(brightness),
                      selected:
                          settings.customAccentColor == null &&
                          preset.id == settings.accent.name,
                      onTap: () => unawaited(
                        notifier.setAccent(AppAccentId.parse(preset.id)),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('自定义色盘', 'Custom Palette'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: DshColors.of(context).textTertiary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final (labelZh, labelEn, color) in const <(String, String, Color)>[
                        ('玫瑰红', 'Rose', Color(0xFFD6336C)),
                        ('翡翠绿', 'Emerald', Color(0xFF1E8E6E)),
                        ('樱花粉', 'Sakura', Color(0xFFC25E8A)),
                        ('电光蓝', 'Electric', Color(0xFF2563EB)),
                        ('日落橙', 'Sunset', Color(0xFFD96B27)),
                        ('紫罗兰', 'Violet', Color(0xFF7C3AED)),
                        ('赤陶红', 'Terracotta', Color(0xFFB4533C)),
                        ('青柠绿', 'Lime', Color(0xFF5C8A2F)),
                      ])
                        _CustomColorDot(
                          label: context.tr(labelZh, labelEn),
                          color: color,
                          selected:
                              !settings.wallpaperDynamicColor &&
                              settings.customAccentColor == color.toARGB32(),
                          onTap: () => unawaited(
                            notifier.setCustomAccentColor(color.toARGB32()),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('全局背景壁纸', 'Global Wallpaper'),
          footer: Text(
            context.tr(
              '无壁纸模式下主页自动启用棱镜流光背景；设置自定义图片后会在主页、设置及全部子页面全局生效，液态玻璃会实时折射并柔化壁纸色彩。',
              'Without a wallpaper, the home screen uses Prism Aurora; a custom wallpaper applies across all pages with real-time glass refraction.',
            ),
          ),
          children: [
            SettingsTile(
              icon: AppIcons.image,
              tint: SettingsHues.appearance,
              title: settings.wallpaperPath != null
                  ? context.tr('更换背景壁纸', 'Change Wallpaper')
                  : context.tr('选择背景壁纸', 'Choose Wallpaper'),
              subtitle: settings.wallpaperPath != null
                  ? settings.wallpaperPath!.split('/').last
                  : context.tr(
                      '当前为无壁纸模式（主页已启用棱镜流光）；点此选择图片',
                      'No wallpaper set (Prism Aurora active) — tap to pick an image',
                    ),
              onTap: () async {
                final picked = await ref
                    .read(systemToolsProvider.notifier)
                    .pickImage();
                if (picked != null && picked.path.isNotEmpty) {
                  await notifier.setWallpaperPath(picked.path);
                  if (context.mounted) {
                    showBriefNotice(
                      context,
                      context.tr('已应用全局背景壁纸', 'Global wallpaper applied'),
                    );
                  }
                }
              },
            ),
            SettingsSwitchTile(
              icon: AppIcons.color,
              tint: SettingsHues.appearance,
              title: context.tr('随壁纸动态取色', 'Dynamic Wallpaper Color'),
              subtitle: settings.wallpaperPath != null
                  ? context.tr(
                      '自动从当前壁纸提取主色并生成浅/深色主题色盘',
                      'Extract dominant colors from wallpaper for light/dark accents',
                    )
                  : context.tr(
                      '选择壁纸后自动提取主色并应用主题色盘',
                      'Choose a wallpaper to extract dynamic accent colors',
                    ),
              value: settings.wallpaperDynamicColor,
              onChanged: (v) async {
                final applied = await notifier.setWallpaperDynamicColor(v);
                if (context.mounted && v && applied) {
                  showBriefNotice(
                    context,
                    context.tr('已从壁纸提取动态主题色', 'Dynamic accent extracted from wallpaper'),
                  );
                }
              },
            ),
            if (settings.wallpaperPath != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(
                  children: [
                    Text(
                      context.tr('壁纸透明度', 'Wallpaper Opacity'),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: LiquidSlider(
                        value: settings.wallpaperOpacity,
                        min: 0.08,
                        max: 0.55,
                        divisions: 24,
                        onChanged: (v) => unawaited(
                          notifier.setWallpaperOpacity(v, persist: false),
                        ),
                        onChangeEnd: (v) => unawaited(
                          notifier.setWallpaperOpacity(v, persist: true),
                        ),
                      ),
                    ),
                    Text(
                      '${(settings.wallpaperOpacity * 100).round()}%',
                      style: AppType.monoLabel(
                        color: DshColors.of(context).textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              SettingsTile(
                icon: AppIcons.delete,
                tint: 3,
                title: context.tr('清除壁纸', 'Clear Wallpaper'),
                onTap: () async {
                  await notifier.setWallpaperPath(null);
                  if (context.mounted) {
                    showBriefNotice(
                      context,
                      context.tr('已恢复默认背景', 'Restored default background'),
                    );
                  }
                },
              ),
            ],
          ],
        ),
        SettingsSection(
          title: context.tr('桌面应用图标', 'App Launcher Icon'),
          footer: Text(
            context.tr(
              '每套图标均独立配对前景与背景，支持 Android 13+ 单色主题；切换后系统桌面可能需要 1–3 秒刷新缓存，不会清除任何数据。',
              'Each icon supports Android 13+ themed icons. Your launcher may take 1–3s to refresh without clearing any data.',
            ),
          ),
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth < 260 ? 2 : 3;
                  const gap = 10.0;
                  final tileWidth =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  final activeId = normalizeLauncherIconId(
                    settings.launcherIcon,
                  );
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final spec in _kLauncherIconSpecs)
                        SizedBox(
                          width: tileWidth,
                          child: _LauncherIconTile(
                            spec: spec,
                            selected: activeId == spec.id,
                            onTap: () async {
                              await notifier.setLauncherIcon(spec.id);
                              final ok = await ref
                                  .read(systemToolsProvider.notifier)
                                  .setLauncherIcon(spec.id);
                              if (context.mounted) {
                                showBriefNotice(
                                  context,
                                  ok
                                      ? context.tr(
                                          '已切换桌面图标为「${spec.label}」',
                                          'Switched launcher icon to "${spec.label}"',
                                        )
                                      : context.tr(
                                          '已保存图标偏好「${spec.label}」',
                                          'Saved icon preference "${spec.label}"',
                                        ),
                                );
                              }
                            },
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('视觉与性能', 'Visuals & Performance'),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.systemIsland,
              tint: SettingsHues.appearance,
              title: context.tr('隐藏顶部状态栏', 'Hide Status Bar'),
              subtitle: context.tr(
                '沉浸隐藏顶部系统状态栏，从屏幕顶部下滑可临时呼出',
                'Immersive fullscreen mode; swipe down from top to peek',
              ),
              value: settings.hideStatusBar,
              onChanged: (v) => unawaited(notifier.setHideStatusBar(v)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.running,
              tint: SettingsHues.appearance,
              title: context.tr('流式灵动动效', 'Fluid Motion'),
              subtitle: context.tr(
                '抽屉视差、按压弹簧与页面跟随手势',
                'Drawer parallax, spring press physics & swipe-follow gestures',
              ),
              value: settings.fluidMotion,
              onChanged: (v) => unawaited(notifier.setFluidMotion(v)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.edgeGlow,
              tint: SettingsHues.appearance,
              title: context.tr('精简玻璃特效（高帧率）', 'Reduced Glass (Higher FPS)'),
              subtitle: context.tr(
                '跳过实时模糊与折射着色器，保留玻璃质感高光与描边以显著提升帧率',
                'Skips live blur & refraction shaders while keeping glass sheen and edges for smoother FPS',
              ),
              value: settings.reducedGlass,
              onChanged: (v) => unawaited(notifier.setReducedGlass(v)),
            ),
            Builder(
              builder: (context) {
                final detectedTier = ref.watch(
                  systemToolsProvider.select((s) => s.device.hapticMotorTier),
                );
                final detectedLabel = switch (detectedTier) {
                  HapticMotorTier.linear => context.tr('线性马达', 'Linear motor'),
                  HapticMotorTier.rotor => context.tr('转子马达', 'Rotor motor'),
                  HapticMotorTier.none => context.tr('无振动硬件', 'No vibrator'),
                };
                return SettingsSegmentTile<HapticPreference>(
                  icon: AppIcons.configure,
                  tint: SettingsHues.appearance,
                  title: context.tr('马达分级触感', 'Haptic Feedback'),
                  subtitle: context.tr(
                    '当前识别：$detectedLabel · ${settings.hapticPreference.description}',
                    'Detected: $detectedLabel · ${settings.hapticPreference.description}',
                  ),
                  segments: [
                    PillSegment(HapticPreference.auto, context.tr('自动', 'Auto')),
                    PillSegment(HapticPreference.linear, context.tr('线性', 'Linear')),
                    PillSegment(HapticPreference.rotor, context.tr('转子', 'Rotor')),
                    PillSegment(HapticPreference.off, context.tr('关闭', 'Off')),
                  ],
                  selected: settings.hapticPreference,
                  onChanged: (pref) =>
                      unawaited(notifier.setHapticPreference(pref)),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

/// Interactive Liquid Glass showcase card: drag the floating glass capsule to
/// experience live GPU lens refraction, prismatic dispersion, and Fresnel rims.
class _LiquidGlassPreviewStage extends StatefulWidget {
  const _LiquidGlassPreviewStage();

  @override
  State<_LiquidGlassPreviewStage> createState() =>
      _LiquidGlassPreviewStageState();
}

class _LiquidGlassPreviewStageState extends State<_LiquidGlassPreviewStage> {
  final ValueNotifier<Offset> _offset = ValueNotifier<Offset>(Offset.zero);

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final surfaces = DshSurfaces.of(context);
    final wallpaper = AppWallpaperScope.maybeOf(context);
    final wallpaperPath = wallpaper?.path;
    final hasWallpaper = wallpaperPath != null && wallpaperPath.isNotEmpty;
    final dark = theme.brightness == Brightness.dark;
    final accent = surfaces.accent;

    return RepaintBoundary(
      child: ClipRSuperellipse(
        borderRadius: AppShape.radiusXl,
        child: SizedBox(
          key: const ValueKey('liquid-glass-preview'),
          height: 168,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxDx = (constraints.maxWidth * 0.24).clamp(24.0, 96.0);
              const maxDy = 34.0;
              return Stack(
                fit: StackFit.expand,
                children: [
                  // Rich optical backdrop isolated in its own RepaintBoundary so
                  // dragging the preview capsule never re-rasterizes the pattern.
                  RepaintBoundary(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: dark
                                  ? [
                                      accent.containerDark,
                                      surfaces.backdropTop,
                                      accent.hazeDark,
                                    ]
                                  : [
                                      accent.glow,
                                      surfaces.backdropTop,
                                      accent.haze,
                                    ],
                            ),
                          ),
                        ),
                        if (hasWallpaper)
                          Image.file(
                            File(wallpaperPath),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            cacheWidth: (constraints.maxWidth *
                                    MediaQuery.devicePixelRatioOf(context))
                                .round()
                                .clamp(240, 1280),
                            opacity: AlwaysStoppedAnimation(
                              (wallpaper!.opacity * 1.15).clamp(0.18, 0.65),
                            ),
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          )
                        else
                          PrismAuroraLayer(
                            brightness: theme.brightness,
                            mode: PrismAuroraMode.welcome,
                            reachOverride: 0.72,
                            animate: false,
                          ),
                        CustomPaint(
                          painter: _PreviewPatternPainter(
                            primary: accent.seedFor(theme.brightness),
                            secondary: dark ? accent.hazeDark : accent.haze,
                            ink: scheme.onSurface,
                            dark: dark,
                          ),
                        ),
                      ],
                    ),
                  ),
                // Draggable floating Liquid Glass lens capsule + companion droplet.
                ValueListenableBuilder<Offset>(
                  valueListenable: _offset,
                  builder: (context, delta, _) {
                    return Center(
                      child: Transform.translate(
                        offset: delta,
                        child: GestureDetector(
                          onPanUpdate: (d) {
                            final next = _offset.value + d.delta;
                            _offset.value = Offset(
                              next.dx.clamp(-maxDx, maxDx),
                              next.dy.clamp(-maxDy, maxDy),
                            );
                          },
                          onDoubleTap: () => _offset.value = Offset.zero,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GlassSurface(
                                tier: GlassTier.chrome,
                                stadium: true,
                                repaint: _offset,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        AppIcons.edgeGlow,
                                        size: 18,
                                        color: scheme.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            context.tr(
                                              '${surfaces.glassStyle.label} · 通透 ${(surfaces.glassTransparency * 100).round()}%',
                                              '${surfaces.glassStyle.label} · ${(surfaces.glassTransparency * 100).round()}% clear',
                                            ),
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                          Text(
                                            context.tr('拖动胶囊体验实时透镜折射', 'Drag pill to test live lens refraction'),
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: DshColors.of(
                                                    context,
                                                  ).textTertiary,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SizedBox.square(
                                dimension: 48,
                                child: GlassSurface(
                                  tier: GlassTier.chrome,
                                  circle: true,
                                  repaint: _offset,
                                  onTap: () => _offset.value = Offset.zero,
                                  child: Center(
                                    child: Icon(
                                      AppIcons.providers,
                                      size: 20,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
      ),
    );
  }
}

class _PreviewPatternPainter extends CustomPainter {
  const _PreviewPatternPainter({
    required this.primary,
    required this.secondary,
    required this.ink,
    required this.dark,
  });

  final Color primary;
  final Color secondary;
  final Color ink;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    // Soft luminous color spheres behind the glass.
    void orb(Offset center, double radius, Color color) {
      final bounds = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
          ).createShader(bounds),
      );
    }

    orb(
      Offset(size.width * 0.20, size.height * 0.28),
      size.height * 0.52,
      primary.withValues(alpha: dark ? 0.55 : 0.50),
    );
    orb(
      Offset(size.width * 0.80, size.height * 0.72),
      size.height * 0.56,
      Color.lerp(secondary, const Color(0xFF8B6BFF), 0.55)!
          .withValues(alpha: dark ? 0.48 : 0.45),
    );
    orb(
      Offset(size.width * 0.58, size.height * 0.22),
      size.height * 0.36,
      const Color(0xFF39C6B4).withValues(alpha: dark ? 0.38 : 0.35),
    );

    // Crisp geometric grid lines so edge lens bending is dramatically visible.
    final gridPaint = Paint()
      ..color = ink.withValues(alpha: dark ? 0.14 : 0.10)
      ..strokeWidth = 1.0;
    const step = 22.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Subtle background editorial typography that curves through the lens bevel.
    final tp = TextPainter(
      text: TextSpan(
        text: 'AGY · LIQUID GLASS · REFRACTION',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          letterSpacing: 2.2,
          color: ink.withValues(alpha: dark ? 0.22 : 0.16),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    for (final y in [22.0, 74.0, 126.0]) {
      tp.paint(canvas, Offset((size.width - tp.width) / 2, y));
    }
    tp.dispose();
  }

  @override
  bool shouldRepaint(_PreviewPatternPainter old) =>
      old.primary != primary ||
      old.secondary != secondary ||
      old.ink != ink ||
      old.dark != dark;
}

class _AccentPill extends StatelessWidget {
  const _AccentPill({
    required this.preset,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final AppAccent preset;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = AppShape.outlined(
      selected ? color : scheme.outlineVariant,
      radius: 14,
      width: selected ? 1.5 : 0.75,
    );
    return Pressable(
      child: Material(
        color: selected ? color.withValues(alpha: 0.14) : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: selected
                      ? Icon(
                          AppIcons.done,
                          size: 10,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? preset.onSeedDark
                              : preset.onSeed,
                        )
                      : null,
                ),
                const SizedBox(width: 7),
                Text(
                  preset.label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomColorDot extends StatelessWidget {
  const _CustomColorDot({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = AppShape.outlined(
      selected ? color : scheme.outlineVariant,
      radius: 12,
      width: selected ? 1.5 : 0.75,
    );
    return Pressable(
      child: Material(
        color: selected ? color.withValues(alpha: 0.14) : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: selected
                      ? const Icon(AppIcons.done, size: 10, color: Colors.white)
                      : null,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LauncherIconSpec {
  const _LauncherIconSpec({
    required this.id,
    required this.labelZh,
    required this.labelEn,
    required this.subtitle,
  });

  final String id;
  final String labelZh;
  final String labelEn;
  final String subtitle;

  String get label => tr(labelZh, labelEn);
}

const _kLauncherIconSpecs = <_LauncherIconSpec>[
  _LauncherIconSpec(
    id: 'default',
    labelZh: '经典雾蓝',
    labelEn: 'Classic Mist',
    subtitle: 'Original Mist',
  ),
  _LauncherIconSpec(
    id: 'mallow',
    labelZh: '柔光糖霜',
    labelEn: 'Agymallow',
    subtitle: 'Agymallow',
  ),
  _LauncherIconSpec(
    id: 'gradient_dark',
    labelZh: '幻彩黑',
    labelEn: 'Gradient Dark',
    subtitle: 'Gradient Dark',
  ),
  _LauncherIconSpec(
    id: 'gradient_light',
    labelZh: '幻彩白',
    labelEn: 'Gradient Light',
    subtitle: 'Gradient Light',
  ),
  _LauncherIconSpec(
    id: 'zenith_dark',
    labelZh: '极简纯黑',
    labelEn: 'Zenith Dark',
    subtitle: 'Zenith Dark',
  ),
  _LauncherIconSpec(
    id: 'zenith_light',
    labelZh: '极简纯白',
    labelEn: 'Zenith Light',
    subtitle: 'Zenith Light',
  ),
];

class _LauncherIconTile extends StatelessWidget {
  const _LauncherIconTile({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final _LauncherIconSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = AppShape.outlined(
      selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.7),
      radius: 16,
      width: selected ? 1.6 : 0.75,
    );
    return Pressable(
      child: Material(
        key: ValueKey('launcher-icon-${spec.id}'),
        color: selected
            ? scheme.primary.withValues(alpha: 0.09)
            : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: scheme.outlineVariant.withValues(
                              alpha: 0.45,
                            ),
                            width: 0.6,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.14),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12.5),
                          child: CustomPaint(
                            painter: _LauncherIconArtworkPainter(spec.id),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      spec.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      spec.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      AppIcons.selected,
                      size: 11,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Paints an exact miniature preview of each Android adaptive launcher icon
/// inside the 72x72 visible safe viewport (out of the 108x108 adaptive canvas).
class _LauncherIconArtworkPainter extends CustomPainter {
  const _LauncherIconArtworkPainter(this.iconId);

  final String iconId;

  static final Path _prismPath = Path()
    ..moveTo(54.000, 30.440)
    ..quadraticBezierTo(58.960, 44.080, 73.220, 72.600)
    ..quadraticBezierTo(60.200, 62.680, 54.000, 62.680)
    ..quadraticBezierTo(47.800, 62.680, 34.780, 72.600)
    ..quadraticBezierTo(49.040, 44.080, 54.000, 30.440)
    ..close();

  static final Rect _arcRect = Rect.fromCenter(
    center: const Offset(54, 54),
    width: 28.520 * 2,
    height: 13.640 * 2,
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 72.0, size.height / 72.0);
    canvas.translate(-18.0, -18.0);

    const fullRect = Rect.fromLTWH(0, 0, 108, 108);
    _paintBackground(canvas, fullRect);

    // Balanced 0.90 adaptive safe-zone scale matching the Android assets.
    canvas.save();
    canvas.translate(54, 54);
    canvas.scale(0.90, 0.90);
    canvas.translate(-54, -54);

    _paintForeground(canvas);

    canvas.restore();
    canvas.restore();
  }

  void _paintBackground(Canvas canvas, Rect rect) {
    switch (iconId) {
      case 'mallow':
        canvas.drawRect(
          rect,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFFF7C7C0),
                Color(0xFFE5BFE8),
                Color(0xFFB6E5DC),
              ],
            ).createShader(rect),
        );
        void drawBlob(Offset center, double radius, Color color, double alpha) {
          canvas.drawRect(
            rect,
            Paint()
              ..shader = RadialGradient(
                center: Alignment(
                  center.dx * 2 - 1,
                  center.dy * 2 - 1,
                ),
                radius: radius,
                colors: [
                  color.withValues(alpha: alpha),
                  color.withValues(alpha: 0),
                ],
              ).createShader(rect),
          );
        }
        drawBlob(const Offset(0.22, 0.22), 0.56, const Color(0xFFFFE6B8), 0.88);
        drawBlob(const Offset(0.82, 0.24), 0.56, const Color(0xFFD7A7F9), 0.82);
        drawBlob(const Offset(0.72, 0.86), 0.58, const Color(0xFF9DE4D4), 0.85);
      case 'gradient_dark':
        canvas.drawRect(rect, Paint()..color = const Color(0xFF050507));
      case 'gradient_light':
        canvas.drawRect(rect, Paint()..color = const Color(0xFFFFFFFF));
      case 'zenith_dark':
        canvas.drawRect(rect, Paint()..color = const Color(0xFF000000));
      case 'zenith_light':
        canvas.drawRect(rect, Paint()..color = const Color(0xFFFFFFFF));
      default:
        canvas.drawRect(
          rect,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFE8F0FE), Color(0xFFF7F8FD)],
            ).createShader(rect),
        );
    }
  }

  void _drawMarkGeometry(
    Canvas canvas, {
    required Paint arcPaint,
    required Paint prismPaint,
    required Paint sparkPaint,
  }) {
    canvas.save();
    canvas.translate(54, 54);
    canvas.rotate(-math.pi / 7);
    canvas.translate(-54, -54);
    canvas.drawArc(_arcRect, 0.15, math.pi * 1.48, false, arcPaint);
    canvas.restore();

    canvas.drawPath(_prismPath, prismPaint);
    canvas.drawCircle(const Offset(71.36, 38.50), 4.96, sparkPaint);
  }

  void _drawMarkShadow(
    Canvas canvas, {
    required Offset offset,
    required double blurSigma,
    required Color color,
  }) {
    final filter = MaskFilter.blur(BlurStyle.normal, blurSigma);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    _drawMarkGeometry(
      canvas,
      arcPaint: Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.27
        ..strokeCap = StrokeCap.round
        ..maskFilter = filter,
      prismPaint: Paint()
        ..color = color
        ..maskFilter = filter,
      sparkPaint: Paint()
        ..color = color
        ..maskFilter = filter,
    );
    canvas.restore();
  }

  void _paintForeground(Canvas canvas) {
    const fgBounds = Rect.fromLTRB(34.78, 30.44, 73.22, 72.60);
    switch (iconId) {
      case 'mallow':
        _drawMarkShadow(
          canvas,
          offset: const Offset(0, 2.4),
          blurSigma: 2.5,
          color: const Color(0xFF75496F).withValues(alpha: 0.46),
        );
        _drawMarkGeometry(
          canvas,
          arcPaint: Paint()
            ..color = const Color(0xFFFFFDF9).withValues(alpha: 0.86)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.27
            ..strokeCap = StrokeCap.round,
          prismPaint: Paint()..color = const Color(0xFFFFFDF9),
          sparkPaint: Paint()..color = const Color(0xFFFFFFFF),
        );
      case 'gradient_dark':
        _drawMarkShadow(
          canvas,
          offset: Offset.zero,
          blurSigma: 3.0,
          color: const Color(0xFF7C8BFF).withValues(alpha: 0.52),
        );
        final shader = const LinearGradient(
          begin: Alignment(0.7, -0.8),
          end: Alignment(-0.7, 0.8),
          colors: [
            Color(0xFF539BFF),
            Color(0xFF7B86FF),
            Color(0xFFB09EFF),
          ],
        ).createShader(fgBounds);
        _drawMarkGeometry(
          canvas,
          arcPaint: Paint()
            ..shader = shader
            ..color = Colors.white.withValues(alpha: 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.27
            ..strokeCap = StrokeCap.round,
          prismPaint: Paint()..shader = shader,
          sparkPaint: Paint()..color = const Color(0xFF6AA8FF),
        );
      case 'gradient_light':
        _drawMarkShadow(
          canvas,
          offset: const Offset(0, 1.8),
          blurSigma: 1.8,
          color: const Color(0xFF4A5BE2).withValues(alpha: 0.26),
        );
        final shader = const LinearGradient(
          begin: Alignment(0.7, -0.8),
          end: Alignment(-0.7, 0.8),
          colors: [
            Color(0xFF3F87FF),
            Color(0xFF6E78FF),
            Color(0xFFA18CFF),
          ],
        ).createShader(fgBounds);
        _drawMarkGeometry(
          canvas,
          arcPaint: Paint()
            ..shader = shader
            ..color = Colors.white.withValues(alpha: 0.58)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.27
            ..strokeCap = StrokeCap.round,
          prismPaint: Paint()..shader = shader,
          sparkPaint: Paint()..color = const Color(0xFF4689FF),
        );
      case 'zenith_dark':
        _drawMarkGeometry(
          canvas,
          arcPaint: Paint()
            ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.58)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.27
            ..strokeCap = StrokeCap.round,
          prismPaint: Paint()..color = const Color(0xFFFFFFFF),
          sparkPaint: Paint()..color = const Color(0xFFFFFFFF),
        );
      case 'zenith_light':
        _drawMarkGeometry(
          canvas,
          arcPaint: Paint()
            ..color = const Color(0xFF000000).withValues(alpha: 0.52)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.27
            ..strokeCap = StrokeCap.round,
          prismPaint: Paint()..color = const Color(0xFF000000),
          sparkPaint: Paint()..color = const Color(0xFF000000),
        );
      default:
        final shader = const LinearGradient(
          begin: Alignment(-0.6, -0.8),
          end: Alignment(0.6, 0.8),
          colors: [Color(0xFF3B5EC2), Color(0xFF5368C4)],
        ).createShader(fgBounds);
        _drawMarkGeometry(
          canvas,
          arcPaint: Paint()
            ..color = const Color(0xFF4B67B4).withValues(alpha: 0.46)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.27
            ..strokeCap = StrokeCap.round,
          prismPaint: Paint()..shader = shader,
          sparkPaint: Paint()..color = const Color(0xFF4665C2),
        );
    }
  }

  @override
  bool shouldRepaint(_LauncherIconArtworkPainter old) => old.iconId != iconId;
}

class PermissionPage extends ConsumerWidget {
  const PermissionPage({super.key});

  IconData _permIcon(AgyToolPermission perm) => switch (perm) {
    AgyToolPermission.strict => AppIcons.safeMode,
    AgyToolPermission.requestReview => AppIcons.permissions,
    AgyToolPermission.proceedInSandbox => AppIcons.verified,
    AgyToolPermission.alwaysProceed => AppIcons.permissionRisky,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final dsh = DshColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isPlan = settings.agentMode == AgyAgentMode.plan;

    return AppPage.list(
      title: tr('权限层级', 'Permission level'),
      subtitle: Text(context.tr('遵循 Antigravity 官方四级权限预设，同步写入 ~/.gemini/antigravity-cli/settings.json', 'Follows the 4 official Antigravity presets, synced to ~/.gemini/antigravity-cli/settings.json')),
      children: [
        SettingsSection(
          title: tr('Antigravity 官方权限预设', 'Antigravity official permission presets'),
          footer: Text(context.tr('「完全放行」会在启动本机 agy 时附加 --dangerously-skip-permissions 并跳过常规工具审批；手机操控的银行/支付安全闸门仍独立强制生效。', '"Full Allow" passes --dangerously-skip-permissions to local agy and skips normal tool prompts; banking/payment SafetyGate remains enforced.')),
          children: [
            for (final perm in AgyToolPermission.values)
              ListPageRow(
                icon: _permIcon(perm),
                iconColor: perm.isHighRisk
                    ? dsh.danger
                    : (perm == settings.toolPermission ? scheme.primary : null),
                title: perm.label,
                subtitle: perm.description,
                subtitleMaxLines: 2,
                danger: perm.isHighRisk && perm == settings.toolPermission,
                trailing: Icon(
                  perm == settings.toolPermission
                      ? AppIcons.radioOn
                      : AppIcons.radioOff,
                  size: 20,
                  color: perm == settings.toolPermission
                      ? (perm.isHighRisk ? dsh.danger : scheme.primary)
                      : dsh.textTertiary,
                ),
                chevron: false,
                onTap: () async {
                  if (perm.isHighRisk && settings.toolPermission != perm) {
                    final confirmed = await confirmHighRiskAction(
                      context,
                      title: context.tr('将「完全放行」设为默认？', 'Set "Full Allow" as default?'),
                      body:
                          context.tr('开启后每次启动本机 Antigravity CLI 与新建对话都将跳过命令、改文件、联网和 MCP 的逐次确认。仅建议在受控工作区内启用。', 'Local agy and new chats will skip confirmation for commands, file edits, network, and MCP. Only recommended in trusted workspaces.'),
                      confirmLabel: context.tr('确认开启', 'Enable'),
                    );
                    if (!confirmed) return;
                  }
                  await notifier.setToolPermission(perm);
                },
              ),
          ],
        ),
        SettingsSection(
          title: context.tr('工作流与细粒度规则', 'Workflow & Fine-Grained Rules'),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.planMode,
              tint: SettingsHues.ai,
              title: context.tr('默认开启计划模式（/plan）', 'Start in Plan Mode (/plan)'),
              subtitle: context.tr('只读调研并先输出实施方案，经你同意后再修改代码', 'Read-only analysis & plan before editing code'),
              value: isPlan,
              onChanged: (v) => unawaited(
                notifier.setAgentMode(
                  v ? AgyAgentMode.plan : AgyAgentMode.standard,
                ),
              ),
            ),
            SettingsSegmentTile<AgyQueuedMessageBehavior>(
              icon: AppIcons.queued,
              tint: SettingsHues.ai,
              title: context.tr('生成中再发消息', 'Send While Generating'),
              segments: [
                PillSegment(AgyQueuedMessageBehavior.queue, context.tr('排队等本轮完', 'Queue')),
                PillSegment(AgyQueuedMessageBehavior.steer, context.tr('立即中断发送', 'Interrupt & send')),
              ],
              selected: settings.queuedBehavior,
              onChanged: (v) => unawaited(notifier.setQueuedBehavior(v)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.folderOpen,
              tint: SettingsHues.ai,
              title: context.tr('允许访问工作区外目录', 'Allow Access Outside Workspace'),
              subtitle: context.tr('对应 settings.json 的 allowNonWorkspaceAccess', 'Maps to allowNonWorkspaceAccess in settings.json'),
              value: settings.allowNonWorkspaceAccess,
              onChanged: (v) => unawaited(notifier.setAllowNonWorkspaceAccess(v)),
            ),
            SettingsTile(
              icon: AppIcons.configure,
              tint: SettingsHues.ai,
              title: tr('高级规则（allow / ask / deny）', 'Advanced rules (allow / ask / deny)'),
              subtitle: context.tr('按命令、文件路径、域名与 MCP 工具精细控制 settings.json', 'Fine-grained command, path, domain & MCP rules in settings.json'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AgyEngineParamsPage(),
                ),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('手机操控安全闸门', 'Phone Control SafetyGate'),
          children: [
            SettingsTile(
              icon: AppIcons.phoneControl,
              tint: SettingsHues.abilities,
              title: context.tr('手机操控 SafetyGate 三档规则', 'Phone Control SafetyGate Modes'),
              subtitle: context.tr('银行/支付/密码应用强制拦截设置', 'Banking, payment & password protection rules'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PhoneControlScreen(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Notification & Android 16+ Live Activity (capsule / island) settings, mirroring DSH Go.
class NotificationSettingsPage extends ConsumerStatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  ConsumerState<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState
    extends ConsumerState<NotificationSettingsPage> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(liveActivityStatusProvider);
        unawaited(
          ref
              .read(liveActivityChannelProvider)
              .push(ref.read(liveActivityPushProvider)),
        );
      },
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _openLiveSettings() async {
    final opened = await ref
        .read(liveActivityChannelProvider)
        .openLiveSettings();
    if (mounted && !opened) {
      showBriefNotice(context, context.tr('无法直接打开系统页面，请在系统设置中手动开启实时活动', 'Cannot open system page — enable Live Updates manually in Settings'));
    }
  }

  Future<void> _openNotificationSettings() async {
    final opened = await ref
        .read(liveActivityChannelProvider)
        .openNotificationSettings();
    if (mounted && !opened) {
      showBriefNotice(context, context.tr('无法打开系统通知设置', 'Cannot open system notification settings'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final liveAsync = ref.watch(liveActivityStatusProvider);
    final live = liveAsync.value;
    final dsh = DshColors.of(context);
    final theme = Theme.of(context);

    // Avoid flashing "不支持" before the system answers or on non-Android test hosts.
    final liveSupported = live == null || live.unknown || live.supported;
    final liveBlocked =
        settings.liveActivityEnabled &&
        live != null &&
        !live.unknown &&
        live.needsPromotionPermission;
    final systemNotifOff =
        live != null && !live.unknown && live.blockedBySystemNotifications;

    return AppPage.list(
      title: context.tr('通知与胶囊提醒', 'Notifications & Live Capsule'),
      subtitle: Text(context.tr('实时活动胶囊、灵动岛 / 流体云进度展示，以及后台完成与审批提醒', 'Live Activity capsule, progress updates & background alerts')),
      children: [
        if (systemNotifOff)
          _NotificationBanner(
            icon: AppIcons.notificationsOff,
            title: context.tr('系统通知已被关闭', 'Notifications Are Disabled'),
            text: context.tr('请先在系统设置中允许 AGY Go 发送通知，否则后台提醒与状态栏胶囊均无法显示。', 'Allow notifications for AGY Go in system settings to receive alerts and live capsules.'),
            actionLabel: context.tr('前往开启', 'Open Settings'),
            onAction: () => unawaited(_openNotificationSettings()),
          ),
        if (liveBlocked)
          _NotificationBanner(
            icon: AppIcons.notificationsOff,
            title: context.tr('系统没有允许实时活动', 'Live Updates Not Allowed'),
            text: context.tr('请在系统设置里为 AGY Go 打开「实时活动」（部分机型叫「在流体云中显示」或「超级岛通知」）。', 'Enable "Live Updates" (or Fluid Cloud / HyperIsland) for AGY Go in system settings.'),
            actionLabel: context.tr('前往开启', 'Open Settings'),
            onAction: () => unawaited(_openLiveSettings()),
          ),
        SettingsSection(
          title: context.tr('实时活动（胶囊通知）', 'Live Updates (Capsule)'),
          footer: Text(context.tr('Android 16 实时活动（Live Updates）：小米 HyperOS 3.1+（超级岛）、OPPO / 一加 ColorOS 16（流体云）、荣耀 MagicOS 10（灵动胶囊）和 Pixel 会自动放进状态栏胶囊或灵动岛；vivo 原子岛和三星 Now Bar 目前仅对厂商合作应用开放。', 'Android 16 Live Updates appear as status bar capsules on Pixel, HyperOS 3.1+, ColorOS 16, and MagicOS 10.')),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.providers,
              tint: SettingsHues.ai,
              title: context.tr('显示实时活动', 'Show Live Updates'),
              subtitle: liveSupported
                  ? context.tr(
                      '干活、等你确认、操作手机时，显示在状态栏胶囊和锁屏上；支持的手机会自动进入灵动岛',
                      'Shows running tasks, approvals & phone control on status bar / lock screen',
                    )
                  : context.tr(
                      '这台手机的系统还不支持 Android 16 实时活动（当前 API ${live.sdk}）',
                      'Android 16 Live Updates not supported on API ${live.sdk}',
                    ),
              value: settings.liveActivityEnabled && liveSupported,
              onChanged: liveSupported
                  ? (v) => unawaited(notifier.setLiveActivityEnabled(v))
                  : null,
            ),
            if (live != null && !live.unknown)
              SettingsTile(
                icon: live.allowed
                    ? AppIcons.done
                    : live.supported
                    ? AppIcons.warning
                    : AppIcons.info,
                tint: live.allowed ? 4 : SettingsHues.general,
                title: context.tr('系统胶囊状态', 'Live Capsule Status'),
                value: Text(
                  live.allowed
                      ? (live.xiaomiFocus
                            ? context.tr('已就绪（HyperOS 焦点）', 'Ready (HyperOS)')
                            : context.tr('已就绪（Live Updates）', 'Ready (Live Updates)'))
                      : live.supported
                      ? context.tr('待系统开启', 'Needs permission')
                      : context.tr('暂不支持', 'Unsupported'),
                  style: TextStyle(
                    color: live.allowed
                        ? dsh.success
                        : live.supported
                        ? dsh.warning
                        : dsh.textTertiary,
                  ),
                ),
                onTap: live.supported
                    ? () => unawaited(_openLiveSettings())
                    : null,
              ),
          ],
        ),
        SettingsSection(
          title: context.tr('后台通知事件', 'Background Events'),
          footer: Text(context.tr('仅在 AGY Go 退到后台或锁屏时推送常规系统提醒；前台聊天时不会打扰。', 'Normal notifications are only sent when AGY Go is in the background or locked.')),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.approval,
              tint: 3,
              title: context.tr('等待审批确认时高优提醒', 'Urgent Approval Alerts'),
              subtitle: context.tr('工具执行或命令需要你点击允许时发出高优先级通知', 'High-priority alert when a tool or command needs approval'),
              value: settings.notifyOnApproval,
              onChanged: (v) => unawaited(notifier.setNotifyOnApproval(v)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.notificationsOn,
              tint: SettingsHues.general,
              title: context.tr('长任务回复完成提醒', 'Turn Complete Alerts'),
              subtitle: context.tr('一轮生成结束后推送完成通知', 'Notify when a long response finishes'),
              value: settings.notifyOnTurnComplete,
              onChanged: (v) => unawaited(notifier.setNotifyOnTurnComplete(v)),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('系统设置与调试', 'System Settings & Test'),
          footer: Text(
            context.tr('锁屏隐藏敏感内容时，系统只显示脱敏摘要（如「AGY Go 正在干活」），不会暴露对话标题与内容。', 'When lock screen redaction is on, only a generic summary is shown without chat titles or text.'),
            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
          ),
          children: [
            SettingsTile(
              icon: AppIcons.configure,
              tint: SettingsHues.general,
              title: context.tr('打开系统实时活动设置', 'Open Live Updates Settings'),
              subtitle: context.tr('在系统设置中放行「实时活动 / 流体云 / 超级岛」开关', 'Allow Live Updates / Fluid Cloud / HyperIsland'),
              onTap: () => unawaited(_openLiveSettings()),
            ),
            SettingsTile(
              icon: AppIcons.notifications,
              tint: SettingsHues.general,
              title: context.tr('打开系统通知设置', 'Open Notification Settings'),
              subtitle: context.tr('管理通知渠道、横幅和锁屏显示方式', 'Manage channels, banners & lock screen display'),
              onTap: () => unawaited(_openNotificationSettings()),
            ),
            SettingsTile(
              icon: AppIcons.providers,
              tint: SettingsHues.ai,
              title: context.tr('发送测试胶囊通知（10 秒）', 'Send Test Live Capsule (10s)'),
              subtitle: context.tr('立即在状态栏胶囊 / 灵动岛预览实时活动效果', 'Preview a Live Update capsule right now'),
              onTap: () async {
                final accentColor =
                    AppAccent.fromId(settings.accent).seed.toARGB32();
                final ok = await ref
                    .read(liveActivityChannelProvider)
                    .preview(accentColor: accentColor);
                if (!context.mounted) return;
                if (ok) {
                  showBriefNotice(context, context.tr('已发送 10 秒实时活动胶囊，可下拉或切回桌面查看', 'Sent 10s test live capsule'));
                } else {
                  showBriefNotice(
                    context,
                    live?.supported == true
                        ? context.tr('系统尚未允许实时活动，请先点击上方「前往开启」', 'Live Updates not permitted yet — tap Open Settings above')
                        : context.tr('当前系统不支持实时活动胶囊（需 Android 16+ 或 HyperOS 焦点权限）', 'Live capsules require Android 16+ or HyperOS'),
                  );
                }
              },
            ),
            SettingsTile(
              icon: AppIcons.notificationsOn,
              tint: SettingsHues.general,
              title: context.tr('发送测试普通通知', 'Send Test Notification'),
              subtitle: context.tr('检查常规通知栏提醒与权限是否正常放行', 'Verify standard notification delivery'),
              onTap: () async {
                await ref.read(systemToolsProvider.notifier).notifyTurnEvent(
                  title: context.tr('AGY Go 通知测试', 'AGY Go Test Notification'),
                  body: context.tr('当后台任务完成或等待审批时，你将收到类似提醒。', 'You will receive alerts like this when tasks finish or need approval.'),
                  urgent: false,
                );
                if (context.mounted) showBriefNotice(context, context.tr('已发送测试通知', 'Test notification sent'));
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _NotificationBanner extends StatelessWidget {
  const _NotificationBanner({
    required this.icon,
    required this.title,
    required this.text,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String text;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        style: DshSurfaces.of(context).card.copyWith(
          hairline: dsh.warning.withValues(alpha: 0.45),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: 18, color: dsh.warning),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    text,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: dsh.textTertiary,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: dsh.warning,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                      ),
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(AppIcons.forward, size: 15),
                      onPressed: onAction,
                      label: Text(actionLabel),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class VoiceSettingsPage extends ConsumerWidget {
  const VoiceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(voiceProvider);
    return AppPage.list(
      title: context.tr('语音与朗读', 'Voice & Read Aloud'),
      subtitle: Text(context.tr('调用 Android 系统语音识别听写与系统 TTS 朗读', 'Uses Android speech recognition and TTS')),
      children: [
        SettingsSection(
          title: context.tr('语音测试', 'Voice Test'),
          children: [
            SettingsTile(
              icon: AppIcons.readAloud,
              tint: SettingsHues.abilities,
              title: voice.isSpeaking ? context.tr('停止测试朗读', 'Stop Test Speech') : context.tr('试听语音朗读', 'Test Read Aloud'),
              subtitle: context.tr('验证 Android 系统 TTS 引擎是否就绪', 'Check if Android TTS engine is ready'),
              onTap: () {
                final ctrl = ref.read(voiceProvider.notifier);
                if (voice.isSpeaking) {
                  ctrl.stopSpeaking();
                } else {
                  ctrl.speak(context.tr('你好，AGY Go 语音朗读已准备就绪。', 'Hello, AGY Go read aloud is ready.'));
                }
              },
            ),
            SettingsTile(
              icon: AppIcons.voice,
              tint: SettingsHues.abilities,
              title: voice.isListening ? context.tr('停止语音听写', 'Stop Dictation') : context.tr('测试语音听写', 'Test Dictation'),
              subtitle: voice.error ?? context.tr('在聊天输入框右侧直接点击麦克风即可听写', 'Tap the mic icon in chat input to dictate'),
              onTap: () => ref.read(voiceProvider.notifier).toggleListening(),
            ),
          ],
        ),
      ],
    );
  }
}

/// Unified system permissions overview mirroring DSH Go's SystemAccessPage.
class SystemAccessPage extends ConsumerStatefulWidget {
  SystemAccessPage({super.key});

  @override
  ConsumerState<SystemAccessPage> createState() => _SystemAccessPageState();
}

class _SystemAccessPageState extends ConsumerState<SystemAccessPage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  void _refresh() {
    unawaited(ref.read(localRuntimeProvider.notifier).refreshStorage());
    unawaited(ref.read(phoneControlProvider.notifier).refresh());
    unawaited(ref.read(petSettingsProvider.notifier).refreshPermission());
    unawaited(ref.read(systemToolsProvider.notifier).refreshDeviceInfo());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final storage = ref.watch(localRuntimeProvider.select((r) => r.storage));
    final phone = ref.watch(phoneControlProvider);
    final pet = ref.watch(petSettingsProvider);
    final dev = ref.watch(systemToolsProvider.select((s) => s.device));
    final dsh = DshColors.of(context);

    Widget badge(bool ok, {String? on, String? off}) => Text(
      ok
          ? (on ?? context.tr('已开启', 'On'))
          : (off ?? context.tr('未开启', 'Off')),
      style: TextStyle(color: ok ? dsh.success : dsh.warning),
    );

    return AppPage.list(
      title: context.tr('系统权限', 'System Permissions'),
      subtitle: Text(
        context.tr(
          '各项本机功能所需的 Android 系统授权状态',
          'Android system permission status for on-device features',
        ),
      ),
      children: [
        SettingsSection(
          title: context.tr('读写手机文件', 'Phone Files'),
          children: [
            SettingsTile(
              icon: AppIcons.fileAccess,
              tint: SettingsHues.ai,
              title: context.tr('允许访问手机存储', 'Phone Storage Access'),
              subtitle: context.tr(
                '将 /storage/emulated/0 挂载给工作区',
                'Mount /storage/emulated/0 into workspaces',
              ),
              value: badge(
                storage.granted,
                on: context.tr('已授权', 'Granted'),
                off: context.tr('未授权', 'Not granted'),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PhoneStoragePage(),
                ),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('手机操控与桌宠', 'Phone Control & Pet'),
          children: [
            SettingsTile(
              icon: AppIcons.accessibility,
              tint: SettingsHues.abilities,
              title: context.tr('无障碍服务', 'Accessibility Service'),
              subtitle: context.tr(
                '供 MCP 手机操控读屏与手势执行使用',
                'Used by MCP phone control to read screens & perform gestures',
              ),
              value: badge(phone.accessibilityConnected),
              onTap: () => ref
                  .read(phoneControlProvider.notifier)
                  .openAccessibilitySettings(),
            ),
            SettingsTile(
              icon: AppIcons.overlayPermission,
              tint: SettingsHues.appearance,
              title: context.tr('显示在其他应用上层', 'Display Over Other Apps'),
              subtitle: context.tr(
                '供极其喵桌面悬浮球使用',
                'Used by the Starling Pet floating overlay ball',
              ),
              value: badge(pet.canDrawOverlays),
              onTap: () => ref
                  .read(petSettingsProvider.notifier)
                  .requestOverlayPermission(),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('后台持续运行', 'Background Execution'),
          children: [
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: SettingsHues.general,
              title: context.tr('忽略电池优化', 'Ignore Battery Optimization'),
              subtitle: context.tr(
                '避免切到后台时系统中断本机 agy 进程',
                'Prevents Android from killing the local agy process in background',
              ),
              value: badge(
                dev.ignoringBatteryOptimizations,
                on: context.tr('已放行', 'Allowed'),
                off: context.tr('受限制', 'Restricted'),
              ),
              onTap: () => ref
                  .read(systemToolsProvider.notifier)
                  .requestIgnoreBatteryOptimization(),
            ),
          ],
        ),
      ],
    );
  }
}

class DiagnosticsPage extends ConsumerWidget {
  const DiagnosticsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(localRuntimeProvider);
    final dsh = DshColors.of(context);
    final logs = runtime.logs.join('\n');

    return AppPage.list(
      title: context.tr('诊断与日志', 'Diagnostics & Logs'),
      subtitle: Text(context.tr('所有引擎输出均已自动脱敏凭据与密钥', 'All engine output automatically redacts tokens & keys')),
      actions: [
        GlassIconButton(
          icon: AppIcons.copy,
          tooltip: context.tr('复制日志', 'Copy logs'),
          onPressed: logs.isEmpty
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: logs));
                  showBriefNotice(context, context.tr('已复制脱敏日志', 'Copied redacted logs'));
                },
        ),
      ],
      children: [
        SettingsSection(
          title: context.tr('本机运行摘要', 'Local Runtime Summary'),
          children: [
            InfoRow(label: context.tr('阶段', 'Phase'), value: runtime.status.phase.name, mono: true),
            InfoRow(label: context.tr('架构', 'ABI'), value: runtime.status.abi, mono: true),
            InfoRow(
              label: tr('模式', 'Mode'),
              value: runtime.status.executionMode,
              mono: true,
            ),
            InfoRow(
              label: context.tr('agy 版本', 'agy version'),
              value: runtime.status.installedVersion ?? context.tr('未安装', 'Not installed'),
              mono: true,
            ),
            InfoRow(
              label: context.tr('存储权限', 'Storage access'),
              value: runtime.storage.granted ? 'granted' : 'denied',
              mono: true,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: dsh.codeWellBg,
              shape: AppShape.outlined(dsh.codeWellBorder, radius: 16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: logs.isEmpty
                  ? Text(
                      context.tr('暂无日志输出。启动或安装本机引擎后将在此实时显示。', 'No logs yet. Output will appear here when the local engine runs.'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: dsh.textTertiary,
                      ),
                    )
                  : SelectableText(
                      logs,
                      style: AppType.monoSmall(
                        color: dsh.codeWellFg,
                      ).copyWith(fontSize: 11.5),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sys = ref.watch(systemToolsProvider);
    final dev = sys.device;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    return AppPage.list(
      title: context.tr('关于 AGY Go', 'About AGY Go'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            children: [
              AgyBrandMark(size: 54, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text('AGY Go', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                'v${dev.versionName} (build ${dev.versionCode})',
                style: AppType.tabular(
                  theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                context.tr('面向 Google Antigravity CLI 的手机本机 & SSH 远程原生客户端。直连官方二进制与官方 ACP 协议，零反代、零转发。', 'Native Android on-device & SSH client for Google Antigravity CLI (agy). Connects directly via official ACP with zero proxy.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: dsh.textTertiary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        SettingsSection(
          title: context.tr('开源与致谢', 'Open Source & Credits'),
          children: [
            InfoRow(label: context.tr('开源协议', 'License'), value: 'GNU AGPL-3.0'),
            InfoRow(label: context.tr('Linux 用户态运行时', 'Linux Runtime'), value: 'Appine (AGPL-3.0-or-later)'),
            InfoRow(label: context.tr('UI 与工作区参考', 'UI Reference'), value: 'DSH Go (AGPL-3.0)'),
            InfoRow(label: context.tr('图标与等宽字体', 'Icons & Font'), value: 'Phosphor (MIT) · JetBrains Mono'),
            SettingsTile(
              icon: AppIcons.openLink,
              tint: SettingsHues.help,
              title: context.tr('GitHub 仓库', 'GitHub Repository'),
              subtitle: 'Kailian5922/agy-go',
              onTap: () => unawaited(
                launchUrl(
                  Uri.parse('https://github.com/Kailian5922/agy-go'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
            ),
            SettingsTile(
              icon: AppIcons.checkUpdate,
              tint: SettingsHues.help,
              title: context.tr('检查应用更新', 'Check for Updates'),
              subtitle: context.tr('查询最新版本并在应用内下载安装', 'Check latest release and install in-app'),
              onTap: () => unawaited(showUpdateSheet(context, ref)),
            ),
          ],
        ),
      ],
    );
  }
}

/// In-app update sheet checking GitHub latest release & invoking Android APK installer.
Future<void> showUpdateSheet(BuildContext context, WidgetRef ref) {
  unawaited(ref.read(systemToolsProvider.notifier).checkAppUpdate());
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => const _UpdateSheetBody(),
  );
}

class _UpdateSheetBody extends ConsumerWidget {
  const _UpdateSheetBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sys = ref.watch(systemToolsProvider);
    final rel = sys.latestRelease;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(context.tr('检查应用更新', 'Check for Updates')),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.tr(
                      '当前版本：v${sys.device.versionName} (build ${sys.device.versionCode})',
                      'Current version: v${sys.device.versionName} (build ${sys.device.versionCode})',
                    ),
                    style: AppType.monoLabel(color: dsh.textTertiary),
                  ),
                  const SizedBox(height: 12),
                  if (sys.checkingUpdate)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(child: CircularProgressIndicator.adaptive()),
                    )
                  else ...[
                    if (sys.updateError != null) ...[
                      Text(
                        rel != null
                            ? context.tr('操作失败：${sys.updateError}', 'Action failed: ${sys.updateError}')
                            : context.tr('检查失败：${sys.updateError}', 'Check failed: ${sys.updateError}'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: dsh.danger,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (rel != null) ...[
                      Text(
                        rel.isNewer
                            ? context.tr('发现新版本 ${rel.tagName}', 'Update available: ${rel.tagName}')
                            : context.tr('当前已是最新版本', 'You are up to date'),
                        style: theme.textTheme.titleMedium,
                      ),
                      if (rel.releaseNotes.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          rel.releaseNotes,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: dsh.textTertiary,
                            height: 1.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (rel.isNewer && rel.apkUrl != null)
                        FilledButton.icon(
                          icon: sys.installingUpdate
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(AppIcons.download, size: 18),
                          label: Text(
                            sys.installingUpdate ? context.tr('下载安装中…', 'Downloading…') : context.tr('下载并安装更新', 'Download & Install'),
                          ),
                          onPressed: sys.installingUpdate
                              ? null
                              : () => unawaited(
                                  ref
                                      .read(systemToolsProvider.notifier)
                                      .downloadAndInstallUpdate(),
                                ),
                        )
                      else
                        OutlinedButton.icon(
                          icon: const Icon(AppIcons.refresh, size: 17),
                          label: Text(context.tr('重新检查', 'Check Again')),
                          onPressed: () => unawaited(
                            ref
                                .read(systemToolsProvider.notifier)
                                .checkAppUpdate(),
                          ),
                        ),
                    ] else if (sys.updateError != null)
                      OutlinedButton.icon(
                        icon: const Icon(AppIcons.refresh, size: 17),
                        label: Text(context.tr('重新检查', 'Check Again')),
                        onPressed: () => unawaited(
                          ref
                              .read(systemToolsProvider.notifier)
                              .checkAppUpdate(),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
