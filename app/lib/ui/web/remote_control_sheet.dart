import '../../l10n/app_strings.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../runtime/runtime_models.dart';
import '../../state/chat_state.dart';
import '../../state/hub_state.dart';
import '../../state/remote_control_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/overview_card.dart';
import '../common/status_dot.dart';
import '../engine/engine_screen.dart';
import '../shell/drawer/drawer_actions.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'hub_webview_page.dart';

String? _activeConversationRoute(WidgetRef ref) {
  final sid = ref.read(chatProvider).sessionId?.trim();
  if (sid == null || sid.isEmpty) return null;
  return 'c/$sid';
}

String? _activeWorkspaceUri(WidgetRef ref) {
  final cwd = ref.read(chatProvider).sessionCwd?.trim();
  if (cwd == null || !cwd.startsWith('/')) return null;
  return Uri.file(cwd).toString();
}

/// Launches the local/SSH `agy --hub` official Web UI directly inside
/// [HubWebViewPage] (or Chrome Custom Tabs when [preferBrowser] is true),
/// automatically minting a fresh single-use `#t=` bootstrap token.
///
/// Reused by both the primary "官方网页版" entry and the Plugin OAuth handoff.
Future<bool> openLocalHubWebUiFlow(
  BuildContext context,
  WidgetRef ref, {
  String title = 'Official Local Web App',
  String? route,
  String? bannerHint,
  bool preferBrowser = false,
  VoidCallback? onBeforeOpen,
}) async {
  final hostTheme = Theme.of(context).brightness == Brightness.dark
      ? 'dark'
      : 'light';
  final workspaceCwd = ref.read(chatProvider).sessionCwd;
  final workspaceUri = _activeWorkspaceUri(ref);

  final hubBefore = ref.read(hubProvider);
  if (!hubBefore.isRunning && context.mounted) {
    showBriefNotice(
      context,
      hubBefore.isLocal
          ? context.tr('正在启动本地官方网页版（首次启动需数秒）…', 'Starting local web Hub (takes a few seconds)…')
          : context.tr('正在建立 SSH 官方网页版转发…', 'Setting up SSH web Hub forwarding…'),
    );
  }

  final entry = preferBrowser
      ? await ref.read(hubProvider.notifier).resolveFreshBrowserUrl(
            route: route,
            hostTheme: hostTheme,
            workspaceUri: workspaceUri,
            workingDir: workspaceCwd,
            onRestarting: () {
              if (context.mounted) {
                showBriefNotice(context, context.tr('正在重启本地 Hub 同步最新对话并生成 Chrome 登录令牌…', 'Restarting local Hub to sync chats & mint Chrome token…'));
              }
            },
          )
      : await ref.read(hubProvider.notifier).resolveFreshWebViewUrl(
            route: route,
            hostTheme: hostTheme,
            workspaceUri: workspaceUri,
            workingDir: workspaceCwd,
            onRestarting: () {
              if (context.mounted) {
                showBriefNotice(context, context.tr('正在重启本地 Hub 同步最新对话与网页登录令牌…', 'Restarting local Hub to sync chats & web token…'));
              }
            },
          );
  if (!context.mounted) return false;
  if (!entry.ok) {
    showBriefNotice(context, entry.error ?? tr('启动本地官方网页版失败', 'Failed to start the local official web app'));
    return false;
  }

  final targetUrl = entry.url!;
  onBeforeOpen?.call();
  if (preferBrowser) {
    final opened = await ref
        .read(hubProvider.notifier)
        .openInBrowser(url: targetUrl, external: false);
    if (!opened && context.mounted) {
      showBriefNotice(context, context.tr('未能打开浏览器，请检查系统是否已安装 Chrome 或浏览器应用', 'Could not open browser — check Chrome is installed'));
    }
    return opened;
  }

  final isLocal = ref.read(hubProvider).isLocal;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => HubWebViewPage(
        initialUrl: targetUrl,
        title: title,
        route: route,
        workspaceUri: workspaceUri,
        bannerHint: bannerHint,
        isLocal: isLocal,
      ),
    ),
  );
  return true;
}

/// Quick 1-tap entry for switching to the official Antigravity Web UI.
///
/// Priority:
/// 1. If local/SSH `agy --hub` is already running and idle, jump straight into
///    embedded [HubWebViewPage] at the current conversation route.
/// 2. If legacy cloud Remote Control is already active and confirmed (e.g. for
///    cross-device PC control), jump directly into Chrome Custom Tabs.
/// 3. If cloud Remote Control is running but unconfirmed, open the diagnostic
///    sheet with the cloud section expanded so logs/warnings are immediately visible.
/// 4. Otherwise open [showRemoteControlSheet] focused on local `agy --hub`
///    (auto-starting when idle & stopped), with cloud Remote Control folded below.
Future<void> openOfficialWebUiFlow(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onBeforeOpen,
}) async {
  final hub = ref.read(hubProvider);
  final rc = ref.read(remoteControlProvider);
  final busy = ref.read(chatProvider).isBusy;

  if (hub.isRunning && !busy) {
    await openLocalHubWebUiFlow(
      context,
      ref,
      route: _activeConversationRoute(ref),
      onBeforeOpen: onBeforeOpen,
    );
    return;
  }

  if (rc.isConfirmedConnected && !busy) {
    onBeforeOpen?.call();
    final opened = await ref.read(remoteControlProvider.notifier).openWebUi();
    if (!opened && context.mounted) {
      showBriefNotice(context, context.tr('未能打开浏览器，请检查系统是否已安装 Chrome 或浏览器应用', 'Could not open browser — check Chrome is installed'));
    }
    return;
  }

  if (!context.mounted) return;
  if (rc.isRunning && !rc.confirmed) {
    await showRemoteControlSheet(
      context,
      autoStartAndOpen: false,
      expandCloudSection: true,
    );
    return;
  }

  final shouldAutoStartHub = !busy && hub.phase == HubPhase.stopped;
  await showRemoteControlSheet(
    context,
    autoStartAndOpen: shouldAutoStartHub,
  );
}

/// Frosted-glass bottom sheet for managing the local official Web UI (`agy --hub`)
/// and the folded cross-device cloud Remote Control tunnel (`agy remote-control`).
Future<void> showRemoteControlSheet(
  BuildContext context, {
  bool autoStartAndOpen = false,
  bool expandCloudSection = false,
}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (sheetContext) => _RemoteControlSheet(
    autoStartAndOpen: autoStartAndOpen,
    expandCloudSection: expandCloudSection,
  ),
);

/// Full-page wrapper reachable from [SettingsSearchPage].
class RemoteControlPage extends StatelessWidget {
  const RemoteControlPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage.list(
      title: tr('官方网页版', 'Official web app'),
      subtitle: Text(context.tr('本地 agy --hub 原生网页版，及跨设备云端远程控制', 'Local agy --hub web UI & cloud remote control')),
      children: const [
        _RemoteControlBody(
          autoStartAndOpen: false,
          expandCloudSection: false,
          inSheet: false,
        ),
      ],
    );
  }
}

class _RemoteControlSheet extends StatelessWidget {
  const _RemoteControlSheet({
    required this.autoStartAndOpen,
    required this.expandCloudSection,
  });

  final bool autoStartAndOpen;
  final bool expandCloudSection;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetTitleBar(
            tr('官方网页版', 'Official web app'),
            actions: [
              SheetIconButton(
                icon: AppIcons.close,
                tooltip: context.tr('关闭', 'Close'),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 20,
              ),
              child: _RemoteControlBody(
                autoStartAndOpen: autoStartAndOpen,
                expandCloudSection: expandCloudSection,
                inSheet: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteControlBody extends ConsumerStatefulWidget {
  const _RemoteControlBody({
    required this.autoStartAndOpen,
    required this.expandCloudSection,
    required this.inSheet,
  });

  final bool autoStartAndOpen;
  final bool expandCloudSection;
  final bool inSheet;

  @override
  ConsumerState<_RemoteControlBody> createState() => _RemoteControlBodyState();
}

class _RemoteControlBodyState extends ConsumerState<_RemoteControlBody> {
  bool _launchingHub = false;
  bool _stoppingHub = false;
  bool _launchingCloud = false;
  bool _showHubLogs = false;
  bool _showCloudLogs = false;
  late bool _cloudExpanded;
  bool _scanningEmpty = false;
  int? _scannedEmptyCount;

  @override
  void initState() {
    super.initState();
    final rc = ref.read(remoteControlProvider);
    _cloudExpanded =
        widget.expandCloudSection ||
        rc.isRunning ||
        rc.isStarting ||
        rc.error != null ||
        rc.warning != null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoStartAndOpen) {
        unawaited(_startAndOpenHub(preferBrowser: false));
      } else {
        unawaited(ref.read(remoteControlProvider.notifier).refreshStatus());
        unawaited(_refreshEmptyCount());
      }
    });
  }

  Future<void> _refreshEmptyCount() async {
    if (_scanningEmpty) return;
    setState(() => _scanningEmpty = true);
    try {
      final chat = ref.read(chatProvider);
      final busyIds = {
        ...chat.runningSessionIds,
        if (chat.draftSessionId != null) chat.draftSessionId!,
      };
      final ids = await ref
          .read(sessionsProvider.notifier)
          .discoverEmptyConversationIds(busyIds: busyIds);
      if (!mounted) return;
      setState(() => _scannedEmptyCount = ids.length);
    } finally {
      if (mounted) setState(() => _scanningEmpty = false);
    }
  }

  Future<void> _cleanEmpty() async {
    await cleanEmptySessionsFlow(context, ref);
    if (mounted) {
      unawaited(_refreshEmptyCount());
    }
  }

  Future<void> _startAndOpenHub({required bool preferBrowser}) async {
    if (_launchingHub) return;
    setState(() => _launchingHub = true);
    try {
      final route = _activeConversationRoute(ref);
      final nav = Navigator.of(context);
      final hostTheme = Theme.of(context).brightness == Brightness.dark
          ? 'dark'
          : 'light';
      final workspaceCwd = ref.read(chatProvider).sessionCwd;
      final workspaceUri = _activeWorkspaceUri(ref);

      final entry = preferBrowser
          ? await ref.read(hubProvider.notifier).resolveFreshBrowserUrl(
                route: route,
                hostTheme: hostTheme,
                workspaceUri: workspaceUri,
                workingDir: workspaceCwd,
                onRestarting: () {
                  if (mounted) {
                    showBriefNotice(context, context.tr('正在重启本地 Hub 生成 Chrome 登录令牌…', 'Restarting local Hub to mint Chrome token…'));
                  }
                },
              )
          : await ref.read(hubProvider.notifier).resolveFreshWebViewUrl(
                route: route,
                hostTheme: hostTheme,
                workspaceUri: workspaceUri,
                workingDir: workspaceCwd,
                onRestarting: () {
                  if (mounted) {
                    showBriefNotice(context, context.tr('正在重新生成应用内网页登录令牌…', 'Regenerating in-app web token…'));
                  }
                },
              );
      if (!mounted) return;
      if (!entry.ok) {
        showBriefNotice(context, entry.error ?? tr('启动本地官方网页版失败', 'Failed to start the local official web app'));
        return;
      }
      final targetUrl = entry.url!;

      if (preferBrowser) {
        final opened = await ref.read(hubProvider.notifier).openInBrowser(
              url: targetUrl,
              external: false,
            );
        if (!mounted) return;
        if (!opened) {
          showBriefNotice(context, context.tr('未能打开浏览器，请先复制下方链接手动打开', 'Could not open browser — copy link below'));
          return;
        }
        if (widget.inSheet) {
          nav.maybePop();
        }
        return;
      }

      final isLocal = ref.read(hubProvider).isLocal;
      if (widget.inSheet) {
        nav.pop();
      }
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => HubWebViewPage(
            initialUrl: targetUrl,
            route: route,
            workspaceUri: workspaceUri,
            isLocal: isLocal,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _launchingHub = false);
    }
  }

  Future<void> _restartHub() async {
    if (_launchingHub) return;
    setState(() => _launchingHub = true);
    try {
      final res = await ref
          .read(hubProvider.notifier)
          .restart(workingDir: ref.read(chatProvider).sessionCwd);
      if (!mounted) return;
      if (!res.ok) {
        showBriefNotice(context, res.error ?? context.tr('重启本地官方网页版失败', 'Failed to restart local web Hub'));
      } else {
        showBriefNotice(context, context.tr('本地官方网页版已重启就绪 (localhost:${res.port})', 'Local web Hub ready (localhost:${res.port})'));
      }
    } finally {
      if (mounted) setState(() => _launchingHub = false);
    }
  }

  Future<void> _copyHubLink() async {
    final fresh = await ref.read(hubProvider.notifier).resolveOpenUrl(
      route: _activeConversationRoute(ref),
      hostTheme: Theme.of(context).brightness == Brightness.dark
          ? 'dark'
          : 'light',
      workspaceUri: _activeWorkspaceUri(ref),
    );
    final text = fresh ?? ref.read(hubProvider).displayAddress;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showBriefNotice(context, context.tr('已复制本地官方网页版入口链接', 'Copied local web Hub link'));
    }
  }

  Future<void> _stopHub() async {
    if (_stoppingHub) return;
    setState(() => _stoppingHub = true);
    try {
      await ref.read(hubProvider.notifier).stop();
      if (mounted) {
        showBriefNotice(context, context.tr('已停止本地官方网页版并释放内存', 'Stopped local web Hub'));
      }
    } finally {
      if (mounted) setState(() => _stoppingHub = false);
    }
  }

  Future<void> _startAndOpenCloud({
    required bool external,
    bool allowUnconfirmedOpen = true,
  }) async {
    if (_launchingCloud) return;
    setState(() => _launchingCloud = true);
    try {
      final ctrl = ref.read(remoteControlProvider.notifier);
      final wasRunning = ref.read(remoteControlProvider).isRunning;
      final res = await ctrl.ensureStarted();
      if (!mounted) return;
      if (!res.ok) {
        showBriefNotice(context, res.error ?? context.tr('启动 Remote Control 失败', 'Failed to start Remote Control'));
        return;
      }
      if (!res.confirmed && !wasRunning && !allowUnconfirmedOpen) {
        showBriefNotice(context, context.tr('进程已启动但尚未收到云端注册确认，请先查看下方日志', 'Process started; waiting for cloud registration (see logs below)'));
        return;
      }
      final opened = await ctrl.openWebUi(
        overrideUrl: res.url,
        external: external,
      );
      if (!mounted) return;
      if (!opened) {
        showBriefNotice(context, context.tr('未能拉起浏览器，可先复制下方链接手动打开', 'Could not open browser — copy the link below'));
        return;
      }
      if (widget.inSheet) {
        Navigator.of(context).maybePop();
      }
    } finally {
      if (mounted) setState(() => _launchingCloud = false);
    }
  }

  Future<void> _restartCloudTunnel() async {
    if (_launchingCloud) return;
    setState(() => _launchingCloud = true);
    try {
      final res = await ref.read(remoteControlProvider.notifier).restart();
      if (!mounted) return;
      if (!res.ok) {
        showBriefNotice(context, res.error ?? context.tr('重启 Remote Control 失败', 'Failed to restart Remote Control'));
      } else if (res.confirmed) {
        showBriefNotice(context, context.tr('远程隧道已重新注册上线，可在网页端切换查看本机', 'Remote tunnel re-registered online'));
      } else {
        showBriefNotice(context, context.tr('隧道已重启，但暂未收到云端注册确认，请查看下方日志', 'Tunnel restarted; awaiting cloud registration (see logs)'));
      }
    } finally {
      if (mounted) setState(() => _launchingCloud = false);
    }
  }

  Future<void> _copyCloudLink() async {
    final rc = ref.read(remoteControlProvider);
    await Clipboard.setData(ClipboardData(text: rc.effectiveUrl));
    if (mounted) {
      showBriefNotice(context, context.tr('已复制网页版链接，可在手机或电脑浏览器打开', 'Copied web link'));
    }
  }

  Future<void> _stopCloudTunnel() async {
    await ref.read(remoteControlProvider.notifier).stop();
    if (mounted) {
      showBriefNotice(context, context.tr('已停止 Remote Control 远程隧道', 'Stopped Remote Control tunnel'));
    }
  }

  void _openEngineSettings() {
    final nav = Navigator.of(context);
    if (widget.inSheet) {
      nav.pop();
    }
    nav.push(MaterialPageRoute<void>(builder: (_) => const EngineScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final hub = ref.watch(hubProvider);
    final rc = ref.watch(remoteControlProvider);
    final chatBusy = ref.watch(chatProvider.select((c) => c.isBusy));
    final runningIds = ref.watch(
      chatProvider.select((c) => c.runningSessionIds),
    );
    final draftId = ref.watch(chatProvider.select((c) => c.draftSessionId));
    ref.watch(sessionsProvider.select((s) => s.sessions.length));

    final busyAndDraftIds = {
      ...runningIds,
      ?draftId,
    };
    final memoryEmptyCount = ref
        .read(sessionsProvider.notifier)
        .findEmptyUntitledSessions(busyIds: busyAndDraftIds)
        .length;
    final emptyCount = _scannedEmptyCount != null
        ? (_scannedEmptyCount! > memoryEmptyCount
              ? _scannedEmptyCount!
              : memoryEmptyCount)
        : memoryEmptyCount;
    final apiKeyMode = ref.watch(
      settingsProvider.select((s) => s.authMode == LocalAuthMode.geminiApiKey),
    );

    final hubBusy = _launchingHub || _stoppingHub || hub.isStarting;
    final cloudBusy = _launchingCloud || rc.isStarting;
    final unconfirmedCloudRunning = rc.isRunning && !rc.confirmed;
    final cloudSectionExpanded =
        _cloudExpanded ||
        rc.isRunning ||
        rc.isStarting ||
        rc.error != null ||
        rc.warning != null;

    final (hubTone, hubHeadline) = switch (hub.phase) {
      HubPhase.running => (StatusTone.ok, tr('本地官方网页版已就绪', 'Local web Hub ready')),
      HubPhase.starting => (StatusTone.busy, tr('正在启动 agy --hub…', 'Starting agy --hub…')),
      HubPhase.error => (StatusTone.error, tr('本地网页版未就绪', 'Local web Hub unavailable')),
      HubPhase.stopped => (StatusTone.idle, tr('本地网页版未启动（按需启动省内存）', 'Stopped (starts on demand)')),
    };
    final hubHostDesc = hub.isLocal
        ? tr('本机监听 · agy --hub（零云端中继，与原生共享登录与插件）', 'Local · agy --hub (direct, shares sign-in & plugins)')
        : tr('${hub.hostLabel} · SSH 本地端口转发 (dartssh2)', '${hub.hostLabel} · SSH port forward (dartssh2)');
    final hubLogsExpanded = _showHubLogs || hub.error != null;
    final visibleHubLogs = hub.logs.length > 20
        ? hub.logs.sublist(hub.logs.length - 20)
        : hub.logs;

    final (rcTone, rcHeadline) = switch (rc.phase) {
      RemoteControlPhase.running => rc.confirmed
          ? (StatusTone.ok, tr('远程隧道已连接', 'Tunnel connected'))
          : (StatusTone.busy, tr('进程已启动，等待云端注册…', 'Started, awaiting registration…')),
      RemoteControlPhase.starting => (StatusTone.busy, tr('正在建立云端隧道…', 'Connecting tunnel…')),
      RemoteControlPhase.error => (StatusTone.error, tr('远程隧道未就绪', 'Tunnel error')),
      RemoteControlPhase.stopped => (StatusTone.idle, tr('远程隧道未启动', 'Tunnel stopped')),
    };
    final rcHostDesc = rc.isLocal
        ? tr('本机托管 · agy remote-control serve（供电脑远程连手机）', 'Local host · agy remote-control serve')
        : rc.usedFallbackDaemon
        ? tr('${rc.hostLabel} · 后台 serve 托管模式', '${rc.hostLabel} · background serve mode')
        : tr('${rc.hostLabel} · 远端守护服务', '${rc.hostLabel} · remote daemon');
    final deviceNameLabel = rc.deviceName;
    final rcUrlLabel = rc.effectiveUrl.replaceFirst(RegExp(r'^https://'), '');
    final cloudLogsExpanded =
        _showCloudLogs ||
        rc.error != null ||
        rc.warning != null ||
        unconfirmedCloudRunning;
    final visibleCloudLogs = rc.logs.length > 20
        ? rc.logs.sublist(rc.logs.length - 20)
        : rc.logs;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ────────────────── Primary: Local / SSH agy --hub ──────────────────
        OverviewCard(
          key: const ValueKey('hub-status-card'),
          margin: const EdgeInsets.symmetric(horizontal: 16),
          leading: OverviewGlyph(
            AppIcons.webConsole,
            tint: hub.isRunning ? 2 : 0,
          ),
          title: Row(
            children: [
              StatusDot(tone: hubTone, size: 7),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hubHeadline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hubHostDesc),
              const SizedBox(height: 2),
              Text(
                hub.isRunning
                    ? (hub.remotePort != null
                          ? context.tr('${hub.displayAddress}  →  远端 :${hub.remotePort}', '${hub.displayAddress}  →  remote :${hub.remotePort}')
                          : hub.displayAddress)
                    : context.tr('默认 localhost:$kDefaultHubPort（冲突自动顺延空闲端口）', 'Default localhost:$kDefaultHubPort (auto-picks free port)'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.monoLabel(color: colors.textTertiary),
              ),
            ],
          ),
        ),
        if (chatBusy) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.warning,
              iconColor: colors.warning,
              message:
                  context.tr('当前原生对话正在生成中。由于 agy acp 与本地网页版共享磁盘会话历史，建议等本轮完成后再在网页版操作同一对话，或先在网页版开启新对话。', 'A native chat turn is running. Since agy acp and the web Hub share disk history, wait for it to finish or start a new chat in the web UI.'),
            ),
          ),
        ],
        if (!hub.isLocal) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.info,
              iconColor: scheme.primary,
              message:
                  context.tr('SSH 端口转发适合在 Wi-Fi 下使用官方完整界面与插件页；移动网络下长对话建议继续使用原生 agy acp 界面以节省流量。', 'SSH forwarding works best on Wi-Fi; prefer native chat on mobile data to save bandwidth.'),
            ),
          ),
        ],
        if (hub.error case final err?) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.error,
              iconColor: colors.danger,
              message: err,
              actionLabel: hub.isLocal ? context.tr('前往本机引擎检查更新', 'Check Engine Updates') : null,
              onAction: hub.isLocal ? _openEngineSettings : null,
            ),
          ),
        ] else if (hub.warning case final warn?) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.warning,
              iconColor: colors.warning,
              message: warn,
              actionLabel: hub.isLocal ? tr('前往本机引擎', 'Go to Local Engine') : null,
              onAction: hub.isLocal ? _openEngineSettings : null,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.icon(
            key: const ValueKey('hub-primary-btn'),
            onPressed: hubBusy
                ? null
                : () => unawaited(_startAndOpenHub(preferBrowser: false)),
            icon: hubBusy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    hub.isRunning ? AppIcons.browser : AppIcons.webConsole,
                    size: 18,
                  ),
            label: Text(
              hubBusy
                  ? context.tr('正在启动本地官方网页版…', 'Starting Local Web Hub…')
                  : hub.isRunning
                  ? context.tr('进入本地官方网页版（应用内）', 'Open Local Web Hub (In-App)')
                  : context.tr('启动并进入本地官方网页版（应用内）', 'Start & Open Local Web Hub'),
            ),
          ),
        ),
        const SizedBox(height: 14),
        ListPageCard(
          children: [
            ListPageRow(
              key: const ValueKey('hub-open-browser-row'),
              icon: AppIcons.openExternal,
              title: context.tr('在 Chrome 应用内标签页打开（Custom Tabs）', 'Open in Chrome Custom Tab'),
              subtitle: context.tr('遇到插件 OAuth Cookie 或文件上传时一键切换系统 Chrome', 'Use Chrome for plugin OAuth cookies or file uploads'),
              onTap: hubBusy
                  ? null
                  : () => unawaited(_startAndOpenHub(preferBrowser: true)),
            ),
            if (hub.isRunning)
              ListPageRow(
                icon: AppIcons.copy,
                title: context.tr('复制本地网页链接', 'Copy Local Web URL'),
                subtitle: context.tr('自动铸签一次性访问令牌（${hub.displayAddress}）', 'Mints a one-time access token (${hub.displayAddress})'),
                onTap: () => unawaited(_copyHubLink()),
              ),
            if (emptyCount > 0 || hub.isLocal)
              ListPageRow(
                icon: AppIcons.clearAll,
                title: emptyCount > 0
                    ? context.tr('清理 $emptyCount 个空对话', 'Clean $emptyCount Empty Chats')
                    : context.tr('扫描并清理空对话', 'Scan & Clean Empty Chats'),
                subtitle: emptyCount > 0
                    ? context.tr('移除本机与网页端未发消息的 Untitled Conversation，并同步刷新网页列表', 'Remove empty Untitled Conversations and refresh list')
                    : _scanningEmpty
                    ? context.tr('正在扫描本机 agy 磁盘记录…', 'Scanning local agy disk history…')
                    : context.tr('检查本机与网页端残留的 Untitled Conversation', 'Check for leftover empty Untitled Conversations'),
                onTap: () => unawaited(_cleanEmpty()),
              ),
            if (hub.isRunning)
              ListPageRow(
                icon: AppIcons.restart,
                title: context.tr('重启本地网页版', 'Restart Local Web Hub'),
                subtitle: context.tr('重新绑定端口并刷新 agy --hub 服务', 'Rebind port & refresh agy --hub'),
                onTap: hubBusy ? null : () => unawaited(_restartHub()),
              ),
            if (hub.logs.isNotEmpty)
              ListPageRow(
                icon: AppIcons.terminal,
                title: hubLogsExpanded ? context.tr('收起本地 Hub 日志', 'Hide Hub Logs') : context.tr('查看本地 Hub 日志', 'View Hub Logs'),
                subtitle: context.tr('最近 ${hub.logs.length} 条 agy --hub 输出（已自动脱敏令牌）', 'Last ${hub.logs.length} lines (tokens redacted)'),
                onTap: () => setState(() => _showHubLogs = !hubLogsExpanded),
              ),
            if (hub.isRunning || hub.isStarting)
              ListPageRow(
                key: const ValueKey('hub-stop-row'),
                icon: AppIcons.stop,
                title: _stoppingHub ? context.tr('正在停止本地网页版…', 'Stopping Local Web Hub…') : context.tr('停止本地网页版（释放内存）', 'Stop Local Web Hub (Free RAM)'),
                subtitle: context.tr('退出不再需要时建议关闭，避免与 agy acp 双进程常驻占内存', 'Stop when unused to free memory'),
                danger: true,
                onTap: _stoppingHub ? null : () => unawaited(_stopHub()),
              ),
          ],
        ),
        if (hubLogsExpanded && hub.logs.isNotEmpty) ...[
          const SizedBox(height: 12),
          _LogsCard(
            title: context.tr('本地 Hub 日志', 'Local Hub Logs'),
            logs: visibleHubLogs,
            allLogs: hub.logs,
          ),
        ],

        // ──────── Secondary Folded: Cross-Device Cloud Remote Control ────────
        const SizedBox(height: 16),
        ListPageCard(
          title: context.tr('跨设备远程访问', 'Cross-Device Remote Access'),
          children: [
            ListPageRow(
              key: const ValueKey('cloud-remote-control-toggle'),
              icon: AppIcons.remoteHosts,
              title: context.tr('跨设备云端远程控制（用电脑连手机）', 'Cloud Remote Control'),
              subtitle: rc.isConfirmedConnected
                  ? context.tr('云端隧道已在线 · ${deviceNameLabel ?? rcUrlLabel}', 'Tunnel online · ${deviceNameLabel ?? rcUrlLabel}')
                  : rc.isRunning
                  ? context.tr('云端隧道进程运行中，等待注册确认…', 'Tunnel running, awaiting registration…')
                  : context.tr('通过 antigravity.google.com 中继，在电脑或平板浏览器远程控制本机', 'Control this device via antigravity.google.com from any browser'),
              trailing: Icon(
                cloudSectionExpanded ? AppIcons.collapse : AppIcons.expand,
                size: 18,
                color: colors.textTertiary,
              ),
              onTap: () => setState(() => _cloudExpanded = !cloudSectionExpanded),
            ),
          ],
        ),

        if (cloudSectionExpanded) ...[
          const SizedBox(height: 12),
          OverviewCard(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            leading: OverviewGlyph(
              AppIcons.remoteHosts,
              tint: rc.isConfirmedConnected ? 2 : 0,
            ),
            title: Row(
              children: [
                StatusDot(tone: rcTone, size: 7),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    rcHeadline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rcHostDesc),
                if (deviceNameLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    context.tr('网页端机器名：$deviceNameLabel', 'Web device name: $deviceNameLabel'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  rcUrlLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.monoLabel(color: colors.textTertiary),
                ),
              ],
            ),
          ),
          if (rc.isLocal && apiKeyMode) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _NoticeBanner(
                icon: AppIcons.error,
                iconColor: colors.danger,
                message:
                    context.tr('当前本机引擎使用 Gemini API Key 模式。云端 Remote Control 仅支持 Google 账号 OAuth 登录（本地 agy --hub 不受此限制）。', 'Cloud Remote Control requires Google OAuth sign-in (local agy --hub works with API Key).'),
                actionLabel: context.tr('前往本机引擎切换认证', 'Switch Auth in Engine'),
                onAction: _openEngineSettings,
              ),
            ),
          ] else if (rc.error case final err?) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _NoticeBanner(
                icon: AppIcons.error,
                iconColor: colors.danger,
                message: err,
                actionLabel: rc.isLocal ? context.tr('前往本机引擎检查安装与登录', 'Check Engine Setup') : null,
                onAction: rc.isLocal ? _openEngineSettings : null,
              ),
            ),
          ] else if (rc.warning case final warn?) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _NoticeBanner(
                icon: AppIcons.warning,
                iconColor: colors.warning,
                message: warn,
                actionLabel: rc.isRunning
                    ? context.tr('重启隧道', 'Restart Tunnel')
                    : (rc.isLocal ? context.tr('前往本机引擎检查更新/登录', 'Check Engine / Sign-In') : null),
                onAction: rc.isRunning
                    ? () => unawaited(_restartCloudTunnel())
                    : (rc.isLocal ? _openEngineSettings : null),
              ),
            ),
          ] else if (unconfirmedCloudRunning) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _NoticeBanner(
                icon: AppIcons.warning,
                iconColor: colors.warning,
                message: deviceNameLabel != null
                    ? context.tr('尚未收到云端注册确认。请确认浏览器与 AGY Go 登录了同一个 Google 账号，并在网页左上角设备列表查找「$deviceNameLabel」，或查看下方隧道日志。', 'Awaiting registration. Ensure browser & AGY Go share the same Google account and look for "$deviceNameLabel".')
                    : context.tr('尚未收到云端注册确认。请确认浏览器与 AGY Go 登录了同一个 Google 账号，或查看下方隧道日志排查网络/认证状态。', 'Awaiting registration. Check Google account match or inspect tunnel logs below.'),
                actionLabel: context.tr('重启隧道', 'Restart Tunnel'),
                onAction: () => unawaited(_restartCloudTunnel()),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledButton.tonalIcon(
              key: const ValueKey('remote-control-primary-btn'),
              onPressed: cloudBusy
                  ? null
                  : () => unawaited(
                      _startAndOpenCloud(
                        external: false,
                        allowUnconfirmedOpen: rc.isRunning,
                      ),
                    ),
              icon: cloudBusy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      rc.isRunning ? AppIcons.browser : AppIcons.remoteHosts,
                      size: 18,
                    ),
              label: Text(
                cloudBusy
                    ? context.tr('正在建立云端隧道…', 'Connecting Cloud Tunnel…')
                    : unconfirmedCloudRunning
                    ? context.tr('仍然打开官方网页版', 'Open Web UI Anyway')
                    : rc.isRunning
                    ? context.tr('打开云端 Remote Control 网页', 'Open Cloud Remote Control')
                    : context.tr('启动云端隧道（跨设备远程访问）', 'Start Cloud Tunnel'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          ListPageCard(
            children: [
              ListPageRow(
                icon: AppIcons.openExternal,
                title: context.tr('在外部浏览器打开云端网页', 'Open in External Browser'),
                subtitle: context.tr('打开 antigravity.google.com，支持电脑远程连接或 PWA', 'Opens antigravity.google.com'),
                onTap: cloudBusy
                    ? null
                    : () => unawaited(
                        _startAndOpenCloud(
                          external: true,
                          allowUnconfirmedOpen: true,
                        ),
                      ),
              ),
              ListPageRow(
                icon: AppIcons.copy,
                title: context.tr('复制云端网页版链接', 'Copy Cloud Web URL'),
                subtitle: context.tr('发给电脑或平板浏览器，远程操控当前主机的 agy', 'Share with a desktop or tablet browser'),
                onTap: () => unawaited(_copyCloudLink()),
              ),
              ListPageRow(
                icon: AppIcons.refresh,
                title: context.tr('刷新隧道状态', 'Refresh Tunnel Status'),
                subtitle: rc.checking
                    ? context.tr('正在检测…', 'Checking…')
                    : context.tr('重新检查本机或 SSH 远端的 Remote Control 状态', 'Re-check local or SSH Remote Control status'),
                onTap: (cloudBusy || rc.checking)
                    ? null
                    : () => unawaited(
                        ref.read(remoteControlProvider.notifier).refreshStatus(),
                      ),
              ),
              if (rc.isRunning)
                ListPageRow(
                  icon: AppIcons.restart,
                  title: context.tr('重启 Remote Control 隧道', 'Restart Remote Control Tunnel'),
                  subtitle: context.tr('重新向 Google 云端注册本机（网页未看到机器或令牌刷新断连时使用）', 'Re-register this device with Google Cloud'),
                  onTap: cloudBusy
                      ? null
                      : () => unawaited(_restartCloudTunnel()),
                ),
              if (rc.logs.isNotEmpty)
                ListPageRow(
                  icon: AppIcons.terminal,
                  title: cloudLogsExpanded ? context.tr('收起隧道诊断日志', 'Hide Tunnel Logs') : context.tr('查看隧道诊断日志', 'View Tunnel Logs'),
                  subtitle: context.tr('最近 ${rc.logs.length} 条 agy remote-control 输出', 'Last ${rc.logs.length} lines'),
                  onTap: () =>
                      setState(() => _showCloudLogs = !cloudLogsExpanded),
                ),
              if (rc.isRunning || rc.isStarting)
                ListPageRow(
                  icon: AppIcons.stop,
                  title: context.tr('停止 Remote Control 隧道', 'Stop Remote Control Tunnel'),
                  subtitle: context.tr('关闭后台隧道进程并释放前台保活锁', 'Stop background tunnel & release wake lock'),
                  danger: true,
                  onTap: () => unawaited(_stopCloudTunnel()),
                ),
            ],
          ),
          if (cloudLogsExpanded && rc.logs.isNotEmpty) ...[
            const SizedBox(height: 12),
            _LogsCard(
              title: context.tr('隧道日志', 'Tunnel Logs'),
              logs: visibleCloudLogs,
              allLogs: rc.logs,
            ),
          ],
        ],
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            context.tr('说明：默认通过 agy --hub (v1.6.0+) 在本机直接提供官方网页版，零云端中继且共享登录与插件；退出后建议顺手停止 Hub 以节省手机内存。如需用电脑远程控制手机，展开上方「跨设备云端远程控制」即可。', 'Note: Local agy --hub runs directly on-device with no cloud relay and shares sign-in & plugins. Stop Hub when finished to save memory.'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textTertiary,
            ),
          ),
        ),
      ],
    );
  }
}

class _LogsCard extends StatelessWidget {
  const _LogsCard({
    required this.title,
    required this.logs,
    required this.allLogs,
  });

  final String title;
  final List<String> logs;
  final List<String> allLogs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusMd,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  title,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: allLogs.join('\n')),
                    );
                    if (context.mounted) {
                      showBriefNotice(context, context.tr('已复制$title', 'Copied $title'));
                    }
                  },
                  child: Text(tr('复制', 'Copy')),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.codeWellBg,
                borderRadius: AppShape.radiusSm,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: SelectableText(
                    logs.join('\n'),
                    style: AppType.monoLabel(color: colors.codeWellFg),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({
    required this.icon,
    required this.iconColor,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color iconColor;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusMd,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: iconColor),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
