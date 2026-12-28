// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import '../../l10n/app_strings.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../runtime/runtime_models.dart';
import '../../state/agy_config_state.dart';
import '../../state/chat_state.dart';
import '../../state/plugin_preflight.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/overview_card.dart';
import '../common/settings_widgets.dart';
import '../common/status_dot.dart';
import '../features/plugin_runtime_deps_sheet.dart';
import '../settings/settings_screen.dart' show PhoneStoragePage;
import '../shell/page_frame.dart';
import '../system/keep_alive_screen.dart';
import '../theme/theme.dart';
import 'runtime_mode_sheet.dart';

/// Manages the on-device Android Antigravity CLI runtime, installation, auth,
/// storage mounting link, and live redacted logs in DSH Go's Mist Glass design.
class EngineScreen extends ConsumerStatefulWidget {
  const EngineScreen({super.key});

  @override
  ConsumerState<EngineScreen> createState() => _EngineScreenState();
}

class _EngineScreenState extends ConsumerState<EngineScreen> {
  final _apiKeyCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();
  final _oauthCodeCtrl = TextEditingController();
  LocalAuthMode _draftAuthMode = LocalAuthMode.oauth;
  bool _initialized = false;
  bool _repairing = false;

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _baseUrlCtrl.dispose();
    _oauthCodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmRepairExtensions() async {
    if (_repairing) return;
    bool clearPlugins = true;
    bool clearMcp = false;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(context.tr('安全清理损坏插件 / MCP', 'Clean Broken Plugins / MCP')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                context.tr('如果安装某个插件或 MCP 后导致引擎启动卡死/超时，可单独备份并重置扩展配置，不会清除 Google 登录态、聊天记录、工作区文件或容器环境。', 'If a plugin or MCP causes startup hangs, this backs up and resets extension configs without wiping Google sign-in, chats, workspaces, or container files.'),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: clearPlugins,
                onChanged: (v) =>
                    setDialogState(() => clearPlugins = v ?? true),
                title: Text(context.tr('清理已安装插件配置（推荐）', 'Reset installed plugins (Recommended)')),
                subtitle: Text(context.tr('备份并重置 plugins 目录与 config.json 插件项', 'Backs up and resets plugins dir & config.json entries')),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: clearMcp,
                onChanged: (v) => setDialogState(() => clearMcp = v ?? false),
                title: Text(context.tr('同时重置自定义 MCP 配置', 'Also reset custom MCP config')),
                subtitle: Text(context.tr('备份并清空 mcp_config.json', 'Backs up and clears mcp_config.json')),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: (!clearPlugins && !clearMcp)
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(context.tr('备份并清理', 'Backup & Clean')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _repairing = true);
    try {
      final res = await ref
          .read(localRuntimeProvider.notifier)
          .repairExtensionsConfig(
            clearPlugins: clearPlugins,
            clearMcp: clearMcp,
          );
      unawaited(ref.read(agyConfigProvider.notifier).refresh());
      if (!mounted) return;
      final cleared = (res['clearedItems'] as List?)?.length ?? 0;
      showBriefNotice(
        context,
        cleared > 0
            ? context.tr('已备份并清理 $cleared 项扩展配置（备份存放在 ~/backups/）', 'Backed up & cleaned $cleared extension config(s) (saved in ~/backups/)')
            : context.tr('未发现需要清理的扩展配置', 'No extension configs found to clean'),
      );
    } catch (e) {
      if (mounted) showBriefNotice(context, context.tr('清理失败：$e', 'Cleanup failed: $e'));
    } finally {
      if (mounted) setState(() => _repairing = false);
    }
  }

  Future<void> _toggleMaintenanceMode(bool enable) async {
    if (enable) {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(context.tr('开启根目录维护模式？', 'Enable Root Maintenance Mode?')),
          content: const Text(
            context.tr('开启后将立即停止本机引擎并锁定启动入口，同时通过 Android 系统文件框架（DocumentsProvider）临时向 MT 管理器 / Material Files 等外部文件管理器开放完整配置与容器目录（files/），用于抢修坏掉的配置或文件。\n\n抢修完成后请务必关闭开关以收回外部访问授权。', 'This stops & locks the local engine and temporarily exposes files/ via Android DocumentsProvider for external file managers.\n\nDisable this switch immediately when done.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('停机并开启', 'Stop & Enable')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await ref.read(localRuntimeProvider.notifier).setMaintenanceMode(enable);
      if (!mounted) return;
      showBriefNotice(
        context,
        enable
            ? context.tr('已开启维护模式，可在外部文件管理器中抢修 AGY Go 目录', 'Maintenance mode enabled — files/ is exposed to external managers')
            : context.tr('已关闭维护模式并收回外部授权', 'Maintenance mode disabled and access revoked'),
      );
    } catch (e) {
      if (mounted) showBriefNotice(context, context.tr('切换维护模式失败：$e', 'Failed to toggle maintenance mode: $e'));
    }
  }

  void _syncFromSettings(AppSettings settings) {
    if (_initialized || !settings.loaded) return;
    _initialized = true;
    _draftAuthMode = settings.authMode;
    _apiKeyCtrl.text = settings.apiKey;
    _baseUrlCtrl.text = settings.customBaseUrl;
  }

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(localRuntimeProvider);
    final toolchain = ref.watch(runtimeToolchainProvider);
    final settings = ref.watch(settingsProvider);
    final authRequired = ref.watch(chatProvider.select((c) => c.authRequired));
    _syncFromSettings(settings);

    final st = runtime.status;
    final isGoogleSignedIn =
        st.oauthLoggedIn ||
        (st.isRunning &&
            !authRequired &&
            settings.authMode == LocalAuthMode.oauth);
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    final tone = switch (st.phase) {
      RuntimePhase.running => StatusTone.ok,
      RuntimePhase.installing || RuntimePhase.starting => StatusTone.busy,
      RuntimePhase.error => StatusTone.error,
      RuntimePhase.notInstalled => StatusTone.warn,
      _ => st.maintenanceModeEnabled ? StatusTone.warn : StatusTone.idle,
    };

    final phaseText = st.maintenanceModeEnabled
        ? context.tr('维护模式已开启（引擎已锁定停机）', 'Maintenance mode active (engine locked)')
        : switch (st.phase) {
            RuntimePhase.notInstalled => context.tr('未安装官方 agy', 'Official agy not installed'),
            RuntimePhase.installing => context.tr('正在安装本机引擎…', 'Installing local engine…'),
            RuntimePhase.installed => context.tr('已安装（未运行）', 'Installed (stopped)'),
            RuntimePhase.starting => context.tr('正在启动本机引擎…', 'Starting local engine…'),
            RuntimePhase.running => context.tr('运行中 (127.0.0.1:${st.port ?? '-'})', 'Running (127.0.0.1:${st.port ?? '-'})'),
            RuntimePhase.stopping => tr('正在停止…', 'Stopping…'),
            RuntimePhase.error => st.error ?? context.tr('引擎启动异常', 'Engine error'),
          };

    Widget singleLineLabel(String text) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, maxLines: 1, softWrap: false),
    );
    final compactOutlined = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );
    final compactFilled = FilledButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );

    return AppPage.list(
      title: tr('本机引擎', 'Local Engine'),
      subtitle: Text(context.tr('直接在本机运行官方 Google Antigravity CLI（免 Root）', 'Run official Google Antigravity CLI on-device (rootless)')),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('检查 agy 更新', 'Check agy updates'),
          onPressed: runtime.checkingUpdate
              ? null
              : () => ref.read(localRuntimeProvider.notifier).checkUpdate(),
        ),
      ],
      children: [
        OverviewCard(
          leading: OverviewGlyph(
            AppIcons.engine,
            tint: st.phase == RuntimePhase.running ? 4 : 0,
          ),
          title: const Text('Antigravity CLI'),
          subtitle: Text(
            phaseText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: st.phase == RuntimePhase.error
                ? TextStyle(color: dsh.danger)
                : null,
          ),
          footer: OverviewFooter(
            tone: tone,
            text: [
              st.abi,
              st.executionModeDisplayLabel,
              if (st.installedVersion != null) 'v${st.installedVersion}',
            ].join(' · '),
          ),
        ),

        if (st.phase == RuntimePhase.installing && runtime.progress != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  value: runtime.progress!.fraction.clamp(0.0, 1.0),
                  borderRadius: BorderRadius.circular(999),
                ),
                const SizedBox(height: 6),
                Text(
                  runtime.progress!.detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: dsh.textTertiary,
                  ),
                ),
              ],
            ),
          ),

        // Equal-width action capsules matching DSH Go's EngineActions
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: st.phase == RuntimePhase.running
                    ? OutlinedButton.icon(
                        style: compactOutlined,
                        onPressed: () =>
                            ref.read(localRuntimeProvider.notifier).stop(),
                        icon: const Icon(AppIcons.stop, size: 16),
                        label: singleLineLabel(context.tr('停止', 'Stop')),
                      )
                    : FilledButton.icon(
                        style: compactFilled,
                        onPressed: (st.phase.isBusy || st.maintenanceModeEnabled)
                            ? null
                            : () {
                                if (st.installedVersion == null) {
                                  ref
                                      .read(localRuntimeProvider.notifier)
                                      .installOrUpdate();
                                } else {
                                  ref
                                      .read(localRuntimeProvider.notifier)
                                      .start();
                                }
                              },
                        icon: Icon(
                          st.installedVersion == null
                              ? AppIcons.download
                              : AppIcons.play,
                          size: 16,
                        ),
                        label: singleLineLabel(
                          st.maintenanceModeEnabled
                              ? context.tr('维护锁定', 'Locked')
                              : st.installedVersion == null
                              ? switch (settings.localRuntimeMode) {
                                  LocalRuntimeMode.appine => context.tr('安装 Appine', 'Install Appine'),
                                  LocalRuntimeMode.proot => context.tr('安装 PRoot', 'Install PRoot'),
                                  LocalRuntimeMode.nativeBionic => context.tr('安装 agy', 'Install agy'),
                                }
                              : context.tr('启动', 'Start'),
                        ),
                      ),
              ),
              Expanded(
                child: FilledButton.tonalIcon(
                  style: compactFilled,
                  onPressed: st.phase.isBusy
                      ? null
                      : () => ref
                            .read(localRuntimeProvider.notifier)
                            .installOrUpdate(),
                  icon: const Icon(AppIcons.download, size: 16),
                  label: singleLineLabel(
                    st.installedVersion == null
                        ? context.tr('下载安装', 'Install')
                        : runtime.updateCheck?.updateAvailable == true
                        ? context.tr('升级 agy', 'Update agy')
                        : context.tr('更新 CLI', 'Update CLI'),
                  ),
                ),
              ),
              if (st.installedVersion != null)
                Expanded(
                  child: OutlinedButton.icon(
                    style: compactOutlined,
                    onPressed: st.phase.isBusy
                        ? null
                        : () => ref
                              .read(localRuntimeProvider.notifier)
                              .reset(keepHome: true),
                    icon: const Icon(AppIcons.restart, size: 16),
                    label: singleLineLabel(tr('重置', 'Reset')),
                  ),
                ),
            ],
          ),
        ),

        if (st.phase == RuntimePhase.error &&
            settings.localRuntimeMode == LocalRuntimeMode.appine &&
            st.prootSupported)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: OutlinedButton.icon(
              style: compactOutlined,
              onPressed: () => unawaited(
                ref.read(localRuntimeProvider.notifier).switchRuntimeMode(
                      LocalRuntimeMode.proot,
                      autoInstall: !st.prootInstalled,
                      autoStartIfInstalled: true,
                    ),
              ),
              icon: const Icon(AppIcons.terminal, size: 16),
              label: singleLineLabel(
                st.prootInstalled
                    ? context.tr('Appine 异常？一键切回 PRoot Ubuntu 兜底', 'Appine issue? Switch to PRoot Ubuntu fallback')
                    : context.tr('Appine 异常？切回 PRoot Ubuntu 并安装兜底', 'Appine issue? Switch & install PRoot Ubuntu fallback'),
              ),
            ),
          ),

        SettingsSection(
          title: context.tr('启动与挂载', 'Startup & Storage'),
          children: [
            SettingsSegmentTile<LocalRuntimeMode>(
              icon: AppIcons.terminal,
              tint: 5,
              title: context.tr('运行模式', 'Runtime Mode'),
              segments: [
                PillSegment(LocalRuntimeMode.appine, 'Appine Debian'),
                PillSegment(LocalRuntimeMode.nativeBionic, tr('原生运行', 'Native')),
                PillSegment(LocalRuntimeMode.proot, 'PRoot Ubuntu'),
              ],
              selected: settings.localRuntimeMode,
              onChanged: (mode) => unawaited(
                ref.read(localRuntimeProvider.notifier).switchRuntimeMode(
                      mode,
                      autoInstall: false,
                      autoStartIfInstalled: true,
                    ),
              ),
            ),
            SettingsTile(
              icon: AppIcons.engine,
              tint: 0,
              title: context.tr('运行环境对比与切换', 'Compare & Switch Runtimes'),
              subtitle: switch (settings.localRuntimeMode) {
                LocalRuntimeMode.appine => st.appineInstalled
                    ? context.tr('Debian 13 (trixie) 用户态内核已就绪，遇兼容问题可一键切回 PRoot', 'Debian 13 (trixie) ready — tap to compare or switch to PRoot')
                    : context.tr('点击对比或一键安装 Appine Debian 13（免 Root、零 ptrace 开销）', 'Tap to compare or install Appine Debian 13 (rootless)'),
                LocalRuntimeMode.proot => st.prootInstalled
                    ? context.tr('Ubuntu 24.04 + GNU bash / apt 兜底容器已就绪', 'Ubuntu 24.04 fallback container ready')
                    : context.tr('点击对比或一键下载 PRoot Ubuntu 24.04 兜底容器', 'Tap to compare or download PRoot Ubuntu 24.04'),
                LocalRuntimeMode.nativeBionic =>
                  context.tr('原生 Android Bionic 直跑（最轻体积），可随时切换 Appine / PRoot', 'Native Android Bionic (smallest size) — switch anytime'),
              },
              value: Text(settings.localRuntimeMode.shortLabel),
              onTap: () => unawaited(showRuntimeModePickerSheet(context, ref)),
            ),
            SettingsTile(
              key: const ValueKey('engine-plugin-runtime-deps-tile'),
              icon: AppIcons.plugin,
              tint: 2,
              title: context.tr('插件基础运行库', 'Plugin Runtime Dependencies'),
              subtitle:
                  settings.localRuntimeMode == LocalRuntimeMode.appine ||
                      settings.localRuntimeMode == LocalRuntimeMode.proot
                  ? context.tr('curl / git / jq / python3 / node（解锁脚本与本地 stdio MCP 插件）', 'curl / git / jq / python3 / node (scripts & stdio MCP)')
                  : context.tr('当前为原生 Bionic，切换至 Appine Debian 13 后可一键安装运行库', 'Native Bionic active — switch to Appine Debian 13 to install runtimes'),
              value: Text(
                toolchain.probing && !toolchain.probed
                    ? context.tr('检测中', 'Checking')
                    : (toolchain.hasFullBundle
                          ? context.tr('已齐备', 'Ready')
                          : context.tr('${toolchain.installedCoreCount}/5 已装', '${toolchain.installedCoreCount}/5 installed')),
              ),
              onTap: () => unawaited(showPluginRuntimeDepsSheet(context, ref)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.running,
              tint: 0,
              title: context.tr('打开 App 时自动启动本机引擎', 'Auto-start local engine on launch'),
              value: settings.autoStartLocalEngine,
              onChanged: (v) => unawaited(
                ref.read(settingsProvider.notifier).setAutoStartLocalEngine(v),
              ),
            ),
            SettingsTile(
              icon: AppIcons.phoneStorage,
              tint: 4,
              title: context.tr('手机存储挂载', 'Phone Storage Mount'),
              value: Text(
                settings.phoneStorage && runtime.storage.granted ? context.tr('已挂载', 'Mounted') : context.tr('未挂载', 'Not mounted'),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PhoneStoragePage(),
                ),
              ),
            ),
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: 5,
              title: context.tr('后台保活引导', 'Keep-Alive Setup'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const KeepAliveScreen(),
                ),
              ),
            ),
          ],
        ),

        // Authentication section
        SettingsSection(
          title: context.tr('账号与认证', 'Account & Auth'),
          children: [
            SettingsSegmentTile<LocalAuthMode>(
              icon: AppIcons.apiKey,
              tint: 0,
              title: context.tr('认证方式', 'Auth Method'),
              segments: [
                PillSegment(LocalAuthMode.oauth, context.tr('Google 账号', 'Google Account')),
                const PillSegment(LocalAuthMode.geminiApiKey, 'API Key'),
              ],
              selected: _draftAuthMode,
              onChanged: (mode) => setState(() => _draftAuthMode = mode),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              child: _draftAuthMode == LocalAuthMode.oauth
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            StatusDot(
                              tone: isGoogleSignedIn
                                  ? StatusTone.ok
                                  : StatusTone.warn,
                              size: 7,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isGoogleSignedIn
                                    ? context.tr('已登录 Google 账号', 'Signed in with Google')
                                    : context.tr('尚未登录 Google 账号', 'Not signed in'),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: isGoogleSignedIn
                                      ? dsh.success
                                      : dsh.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isGoogleSignedIn
                              ? context.tr('本机已保存 Google OAuth 凭据，可直接对话与启用官方网页版（Remote Control）；如需切换账号可点击下方重新授权。', 'Google OAuth credentials saved locally. Tap below to re-authorize or switch accounts.')
                              : context.tr('调用官方 `agy acp --login` 在系统浏览器完成 Google 账号授权，凭据仅存于本机应用私有目录。', 'Runs `agy acp --login` in your browser; credentials stay in private app storage.'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: dsh.textTertiary,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (isGoogleSignedIn)
                          FilledButton.tonalIcon(
                            onPressed: st.installedVersion == null
                                ? null
                                : () async {
                                    await ref
                                        .read(settingsProvider.notifier)
                                        .setAuthConfig(
                                          mode: LocalAuthMode.oauth,
                                          apiKey: _apiKeyCtrl.text,
                                          customBaseUrl: _baseUrlCtrl.text,
                                        );
                                    await ref
                                        .read(localRuntimeProvider.notifier)
                                        .startOAuthLogin();
                                  },
                            icon: const Icon(AppIcons.openLink, size: 17),
                            label: Text(context.tr('重新授权 / 切换账号', 'Re-auth / Switch Account')),
                          )
                        else
                          FilledButton.icon(
                            onPressed: st.installedVersion == null
                                ? null
                                : () async {
                                    await ref
                                        .read(settingsProvider.notifier)
                                        .setAuthConfig(
                                          mode: LocalAuthMode.oauth,
                                          apiKey: _apiKeyCtrl.text,
                                          customBaseUrl: _baseUrlCtrl.text,
                                        );
                                    await ref
                                        .read(localRuntimeProvider.notifier)
                                        .startOAuthLogin();
                                  },
                            icon: const Icon(AppIcons.openLink, size: 17),
                            label: Text(context.tr('开始 Google 登录', 'Sign in with Google')),
                          ),
                        if (runtime.pendingOAuthUrl != null) ...[
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed: () => launchUrl(
                              Uri.parse(runtime.pendingOAuthUrl!),
                              mode: LaunchMode.externalApplication,
                            ),
                            icon: const Icon(AppIcons.openExternal, size: 17),
                            label: Text(context.tr('在浏览器打开登录页', 'Open Sign-In in Browser')),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _oauthCodeCtrl,
                            decoration: const InputDecoration(
                              labelText: context.tr('粘贴浏览器显示的授权码', 'Paste code from browser'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          FilledButton(
                            onPressed: () async {
                              final code = _oauthCodeCtrl.text.trim();
                              if (code.isEmpty) return;
                              await ref
                                  .read(localRuntimeProvider.notifier)
                                  .submitOAuthCode(code);
                              if (!context.mounted) return;
                              _oauthCodeCtrl.clear();
                              showBriefNotice(context, context.tr('已提交授权码', 'Authorization code submitted'));
                            },
                            child: Text(context.tr('提交授权码', 'Submit Code')),
                          ),
                        ],
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _apiKeyCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'GEMINI_API_KEY',
                            hintText: 'AIza...',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _baseUrlCtrl,
                          decoration: const InputDecoration(
                            labelText: context.tr('自定义端点（可选）', 'Custom Endpoint (optional)'),
                            hintText: context.tr('留空使用官方默认地址', 'Leave blank for default'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () async {
                            await ref
                                .read(settingsProvider.notifier)
                                .setAuthConfig(
                                  mode: LocalAuthMode.geminiApiKey,
                                  apiKey: _apiKeyCtrl.text,
                                  customBaseUrl: _baseUrlCtrl.text,
                                );
                            if (context.mounted) {
                              showBriefNotice(context, context.tr('已保存，重启引擎后生效', 'Saved — restart engine to apply'));
                            }
                          },
                          icon: const Icon(AppIcons.done, size: 17),
                          label: Text(context.tr('保存 API Key 配置', 'Save API Key')),
                        ),
                      ],
                    ),
            ),
          ],
        ),

        // Runtime info
        SettingsSection(
          title: context.tr('运行环境', 'Runtime Environment'),
          children: [
            InfoRow(
              label: context.tr('当前模式', 'Active Mode'),
              value: settings.localRuntimeMode.label,
            ),
            InfoRow(
              label: 'Appine Debian 13',
              value: st.appineInstalled
                  ? (st.appineVersion ?? context.tr('已安装', 'Installed'))
                  : (st.appineBundled
                        ? (st.appineRootfsBundled ? context.tr('内置镜像待导入', 'Bundled image pending import') : context.tr('引擎就绪 · 镜像按需下载', 'Engine ready · image on demand'))
                        : context.tr('未安装', 'Not installed')),
              mono: true,
            ),
            InfoRow(
              label: context.tr('原生 agy', 'Native agy'),
              value: st.nativeInstalled
                  ? (st.nativeVersion ?? context.tr('已安装', 'Installed'))
                  : context.tr('未安装', 'Not installed'),
              mono: true,
            ),
            InfoRow(
              label: 'PRoot Ubuntu',
              value: st.prootInstalled
                  ? (st.prootVersion ?? context.tr('已安装', 'Installed'))
                  : (st.prootBundled
                        ? context.tr('内置镜像待解压', 'Bundled image pending extract')
                        : context.tr('未安装', 'Not installed')),
              mono: true,
            ),
            SettingsTile(
              icon: AppIcons.checkUpdate,
              tint: 0,
              title: runtime.checkingUpdate ? context.tr('正在检查 agy 最新版本…', 'Checking latest agy version…') : context.tr('检查 agy 官方版本', 'Check Official agy Version'),
              subtitle: runtime.updateCheck != null
                  ? context.tr('官方最新 v${runtime.updateCheck!.latestVersion}${runtime.updateCheck!.updateAvailable ? "（可点击上方「升级 agy」更新）" : "（已是最新）"}', 'Latest v${runtime.updateCheck!.latestVersion}${runtime.updateCheck!.updateAvailable ? " (tap Update above)" : " (up to date)"}')
                  : context.tr('只检查版本号；上方「更新 CLI」会直接拉取并覆盖安装最新版 agy', 'Checks version only; "Update CLI" above installs the latest agy'),
              onTap: runtime.checkingUpdate
                  ? null
                  : () => ref.read(localRuntimeProvider.notifier).checkUpdate(),
            ),
            InfoRow(label: context.tr('设备架构', 'ABI'), value: st.abi, mono: true),
            if (st.workspacePath != null)
              InfoRow(label: tr('默认工作区', 'Default workspace'), value: st.workspacePath!, mono: true),
          ],
        ),

        // Recovery & Maintenance section (borrowed from DSH Go v1.8.0+)
        SettingsSection(
          title: context.tr('故障抢修与维护', 'Recovery & Maintenance'),
          children: [
            SettingsTile(
              icon: AppIcons.restart,
              tint: 2,
              title: _repairing ? context.tr('正在备份并清理扩展配置…', 'Backing up & cleaning configs…') : context.tr('安全清理损坏插件 / MCP', 'Clean Broken Plugins / MCP'),
              subtitle: context.tr('保留登录态、对话与工作区，仅备份并重置损坏的插件或 MCP 配置，无需清空 App 数据', 'Keeps sign-in, chats & workspaces; backs up and resets broken plugin/MCP configs'),
              onTap: _repairing ? null : _confirmRepairExtensions,
            ),
            SettingsSwitchTile(
              icon: AppIcons.folder,
              tint: 5,
              title: context.tr('根目录维护模式（高危）', 'Root Maintenance Mode (Advanced)'),
              subtitle: st.maintenanceModeEnabled
                  ? context.tr('已停机锁定引擎，外部文件管理器可读写 AGY Go 完整配置与容器目录；抢修完请立即关闭', 'Engine stopped & locked; files/ exposed to external managers — disable when done')
                  : context.tr('停机并临时通过系统文件框架开放完整 files/ 目录给 MT 管理器等外部工具抢修', 'Stops engine & temporarily exposes files/ to external file managers'),
              value: st.maintenanceModeEnabled,
              onChanged: (v) => unawaited(_toggleMaintenanceMode(v)),
            ),
          ],
        ),

        // Terminal log card
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(
                  children: [
                    Text(
                      context.tr('引擎日志（已脱敏）', 'Engine Logs (redacted)'),
                      style: SettingsSection.titleStyle(context),
                    ),
                    const Spacer(),
                    if (runtime.logs.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          Clipboard.setData(
                            ClipboardData(text: runtime.logs.join('\n')),
                          );
                          showBriefNotice(context, context.tr('已复制日志', 'Logs copied'));
                        },
                        child: Text(
                          tr('复制', 'Copy'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: dsh.codeWellBg,
                  shape: AppShape.outlined(dsh.codeWellBorder, radius: 16),
                ),
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: 140,
                    maxHeight: 280,
                  ),
                  padding: const EdgeInsets.all(12),
                  child: runtime.logs.isEmpty
                      ? Text(
                          context.tr('暂无日志输出。', 'No logs yet.'),
                          style: AppType.monoSmall(color: dsh.textTertiary),
                        )
                      : SingleChildScrollView(
                          reverse: true,
                          child: SelectableText(
                            runtime.logs.join('\n'),
                            style: AppType.monoSmall(
                              color: dsh.codeWellFg,
                            ).copyWith(fontSize: 11.5),
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
