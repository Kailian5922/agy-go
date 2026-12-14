// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../runtime/runtime_models.dart';
import '../../state/chat_state.dart';
import '../../state/plugin_preflight.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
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

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _baseUrlCtrl.dispose();
    _oauthCodeCtrl.dispose();
    super.dispose();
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
      _ => StatusTone.idle,
    };

    final phaseText = switch (st.phase) {
      RuntimePhase.notInstalled => '未安装官方 agy',
      RuntimePhase.installing => '正在安装本机引擎…',
      RuntimePhase.installed => '已安装（未运行）',
      RuntimePhase.starting => '正在启动本机引擎…',
      RuntimePhase.running => '运行中 (127.0.0.1:${st.port ?? '-'})',
      RuntimePhase.stopping => '正在停止…',
      RuntimePhase.error => st.error ?? '引擎启动异常',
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
      title: '本机引擎',
      subtitle: const Text('直接在本机运行官方 Google Antigravity CLI（免 Root）'),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: '检查 agy 更新',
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
                        label: singleLineLabel('停止'),
                      )
                    : FilledButton.icon(
                        style: compactFilled,
                        onPressed: st.phase.isBusy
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
                          st.installedVersion == null
                              ? switch (settings.localRuntimeMode) {
                                  LocalRuntimeMode.appine => '安装 Appine',
                                  LocalRuntimeMode.proot => '安装 PRoot',
                                  LocalRuntimeMode.nativeBionic => '安装 agy',
                                }
                              : '启动',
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
                        ? '下载安装'
                        : runtime.updateCheck?.updateAvailable == true
                        ? '升级 agy'
                        : '更新 CLI',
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
                    label: singleLineLabel('重置'),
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
                    ? 'Appine 异常？一键切回 PRoot Ubuntu 兜底'
                    : 'Appine 异常？切回 PRoot Ubuntu 并安装兜底',
              ),
            ),
          ),

        SettingsSection(
          title: '启动与挂载',
          children: [
            SettingsSegmentTile<LocalRuntimeMode>(
              icon: AppIcons.terminal,
              tint: 5,
              title: '运行模式',
              segments: const [
                PillSegment(LocalRuntimeMode.appine, 'Appine Debian'),
                PillSegment(LocalRuntimeMode.nativeBionic, '原生运行'),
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
              title: '运行环境对比与切换',
              subtitle: switch (settings.localRuntimeMode) {
                LocalRuntimeMode.appine => st.appineInstalled
                    ? 'Debian 13 (trixie) 用户态内核已就绪，遇兼容问题可一键切回 PRoot'
                    : '点击对比或一键安装 Appine Debian 13（免 Root、零 ptrace 开销）',
                LocalRuntimeMode.proot => st.prootInstalled
                    ? 'Ubuntu 24.04 + GNU bash / apt 兜底容器已就绪'
                    : '点击对比或一键下载 PRoot Ubuntu 24.04 兜底容器',
                LocalRuntimeMode.nativeBionic =>
                  '原生 Android Bionic 直跑（最轻体积），可随时切换 Appine / PRoot',
              },
              value: Text(settings.localRuntimeMode.shortLabel),
              onTap: () => unawaited(showRuntimeModePickerSheet(context, ref)),
            ),
            SettingsTile(
              key: const ValueKey('engine-plugin-runtime-deps-tile'),
              icon: AppIcons.plugin,
              tint: 2,
              title: '插件基础运行库',
              subtitle:
                  settings.localRuntimeMode == LocalRuntimeMode.appine ||
                      settings.localRuntimeMode == LocalRuntimeMode.proot
                  ? 'curl / git / jq / python3 / node（解锁脚本与本地 stdio MCP 插件）'
                  : '当前为原生 Bionic，切换至 Appine Debian 13 后可一键安装运行库',
              value: Text(
                toolchain.probing && !toolchain.probed
                    ? '检测中'
                    : (toolchain.hasFullBundle
                          ? '已齐备'
                          : '${toolchain.installedCoreCount}/5 已装'),
              ),
              onTap: () => unawaited(showPluginRuntimeDepsSheet(context, ref)),
            ),
            SettingsSwitchTile(
              icon: AppIcons.running,
              tint: 0,
              title: '打开 App 时自动启动本机引擎',
              value: settings.autoStartLocalEngine,
              onChanged: (v) => unawaited(
                ref.read(settingsProvider.notifier).setAutoStartLocalEngine(v),
              ),
            ),
            SettingsTile(
              icon: AppIcons.phoneStorage,
              tint: 4,
              title: '手机存储挂载',
              value: Text(
                settings.phoneStorage && runtime.storage.granted ? '已挂载' : '未挂载',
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
              title: '后台保活引导',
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
          title: '账号与认证',
          children: [
            SettingsSegmentTile<LocalAuthMode>(
              icon: AppIcons.apiKey,
              tint: 0,
              title: '认证方式',
              segments: const [
                PillSegment(LocalAuthMode.oauth, 'Google 账号'),
                PillSegment(LocalAuthMode.geminiApiKey, 'API Key'),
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
                                    ? '已登录 Google 账号'
                                    : '尚未登录 Google 账号',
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
                              ? '本机已保存 Google OAuth 凭据，可直接对话与启用官方网页版（Remote Control）；如需切换账号可点击下方重新授权。'
                              : '调用官方 `agy acp --login` 在系统浏览器完成 Google 账号授权，凭据仅存于本机应用私有目录。',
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
                            label: const Text('重新授权 / 切换账号'),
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
                            label: const Text('开始 Google 登录'),
                          ),
                        if (runtime.pendingOAuthUrl != null) ...[
                          const SizedBox(height: 12),
                          FilledButton.tonalIcon(
                            onPressed: () => launchUrl(
                              Uri.parse(runtime.pendingOAuthUrl!),
                              mode: LaunchMode.externalApplication,
                            ),
                            icon: const Icon(AppIcons.openExternal, size: 17),
                            label: const Text('在浏览器打开登录页'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _oauthCodeCtrl,
                            decoration: const InputDecoration(
                              labelText: '粘贴浏览器显示的授权码',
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
                              showBriefNotice(context, '已提交授权码');
                            },
                            child: const Text('提交授权码'),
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
                            labelText: '自定义端点（可选）',
                            hintText: '留空使用官方默认地址',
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
                              showBriefNotice(context, '已保存，重启引擎后生效');
                            }
                          },
                          icon: const Icon(AppIcons.done, size: 17),
                          label: const Text('保存 API Key 配置'),
                        ),
                      ],
                    ),
            ),
          ],
        ),

        // Runtime info
        SettingsSection(
          title: '运行环境',
          children: [
            InfoRow(
              label: '当前模式',
              value: settings.localRuntimeMode.label,
            ),
            InfoRow(
              label: 'Appine Debian 13',
              value: st.appineInstalled
                  ? (st.appineVersion ?? '已安装')
                  : (st.appineBundled
                        ? (st.appineRootfsBundled ? '内置镜像待导入' : '引擎就绪 · 镜像按需下载')
                        : '未安装'),
              mono: true,
            ),
            InfoRow(
              label: '原生 agy',
              value: st.nativeInstalled
                  ? (st.nativeVersion ?? '已安装')
                  : '未安装',
              mono: true,
            ),
            InfoRow(
              label: 'PRoot Ubuntu',
              value: st.prootInstalled
                  ? (st.prootVersion ?? '已安装')
                  : (st.prootBundled ? '内置镜像待解压' : '未安装'),
              mono: true,
            ),
            SettingsTile(
              icon: AppIcons.checkUpdate,
              tint: 0,
              title: runtime.checkingUpdate ? '正在检查 agy 最新版本…' : '检查 agy 官方版本',
              subtitle: runtime.updateCheck != null
                  ? '官方最新 v${runtime.updateCheck!.latestVersion}${runtime.updateCheck!.updateAvailable ? "（可点击上方「升级 agy」更新）" : "（已是最新）"}'
                  : '只检查版本号；上方「更新 CLI」会直接拉取并覆盖安装最新版 agy',
              onTap: runtime.checkingUpdate
                  ? null
                  : () => ref.read(localRuntimeProvider.notifier).checkUpdate(),
            ),
            InfoRow(label: '设备架构', value: st.abi, mono: true),
            if (st.workspacePath != null)
              InfoRow(label: '默认工作区', value: st.workspacePath!, mono: true),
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
                      '引擎日志（已脱敏）',
                      style: SettingsSection.titleStyle(context),
                    ),
                    const Spacer(),
                    if (runtime.logs.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          Clipboard.setData(
                            ClipboardData(text: runtime.logs.join('\n')),
                          );
                          showBriefNotice(context, '已复制日志');
                        },
                        child: Text(
                          '复制',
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
                          '暂无日志输出。',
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
