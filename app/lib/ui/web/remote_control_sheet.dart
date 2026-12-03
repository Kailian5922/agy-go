import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../runtime/runtime_models.dart';
import '../../state/chat_state.dart';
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

/// Quick 1-tap entry for switching to the official Antigravity Web UI via Remote Control.
///
/// - When the tunnel is already running and no native ACP turn is actively streaming,
///   opens Chrome Custom Tabs immediately for zero-friction switching.
/// - Otherwise opens [showRemoteControlSheet] (auto-starting when idle & stopped) so the
///   user can see tunnel progress, active-turn conflict hints, or auth diagnostics.
Future<void> openOfficialWebUiFlow(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onBeforeOpen,
}) async {
  final rc = ref.read(remoteControlProvider);
  final busy = ref.read(chatProvider).isBusy;

  if (rc.isConfirmedConnected && !busy) {
    onBeforeOpen?.call();
    final opened = await ref.read(remoteControlProvider.notifier).openWebUi();
    if (!opened && context.mounted) {
      showBriefNotice(context, '未能打开浏览器，请检查系统是否已安装 Chrome 或浏览器应用');
    }
    return;
  }

  if (!context.mounted) return;
  final shouldAutoStart =
      !busy &&
      rc.phase == RemoteControlPhase.stopped &&
      (!rc.isLocal ||
          ref.read(settingsProvider).authMode != LocalAuthMode.geminiApiKey);
  await showRemoteControlSheet(context, autoStartAndOpen: shouldAutoStart);
}

/// Frosted-glass bottom sheet for managing the Antigravity Remote Control web tunnel.
Future<void> showRemoteControlSheet(
  BuildContext context, {
  bool autoStartAndOpen = false,
}) => showAppSheet<void>(
  context,
  isScrollControlled: true,
  builder: (sheetContext) => _RemoteControlSheet(
    autoStartAndOpen: autoStartAndOpen,
  ),
);

/// Full-page wrapper reachable from [SettingsSearchPage].
class RemoteControlPage extends StatelessWidget {
  const RemoteControlPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppPage.list(
      title: '官方网页版',
      subtitle: const Text('通过 Antigravity Remote Control 切换网页版或跨设备访问'),
      children: const [
        _RemoteControlBody(
          autoStartAndOpen: false,
          inSheet: false,
        ),
      ],
    );
  }
}

class _RemoteControlSheet extends StatelessWidget {
  const _RemoteControlSheet({required this.autoStartAndOpen});

  final bool autoStartAndOpen;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetTitleBar(
            '官方网页版',
            actions: [
              SheetIconButton(
                icon: AppIcons.close,
                tooltip: '关闭',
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
    required this.inSheet,
  });

  final bool autoStartAndOpen;
  final bool inSheet;

  @override
  ConsumerState<_RemoteControlBody> createState() => _RemoteControlBodyState();
}

class _RemoteControlBodyState extends ConsumerState<_RemoteControlBody> {
  bool _launching = false;
  bool _showLogs = false;
  bool _scanningEmpty = false;
  int? _scannedEmptyCount;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.autoStartAndOpen) {
        unawaited(_startAndOpen(external: false, allowUnconfirmedOpen: false));
      } else {
        unawaited(ref.read(remoteControlProvider.notifier).refreshStatus());
      }
      unawaited(_refreshEmptyCount());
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

  Future<void> _startAndOpen({
    required bool external,
    bool allowUnconfirmedOpen = true,
  }) async {
    if (_launching) return;
    setState(() => _launching = true);
    try {
      final ctrl = ref.read(remoteControlProvider.notifier);
      final wasRunning = ref.read(remoteControlProvider).isRunning;
      final res = await ctrl.ensureStarted();
      if (!mounted) return;
      if (!res.ok) {
        showBriefNotice(context, res.error ?? '启动 Remote Control 失败');
        return;
      }
      if (!res.confirmed && !wasRunning && !allowUnconfirmedOpen) {
        showBriefNotice(context, '进程已启动但尚未收到云端注册确认，请先查看下方日志');
        return;
      }
      final opened = await ctrl.openWebUi(
        overrideUrl: res.url,
        external: external,
      );
      if (!mounted) return;
      if (!opened) {
        showBriefNotice(context, '未能拉起浏览器，可先复制下方链接手动打开');
        return;
      }
      if (widget.inSheet) {
        Navigator.of(context).maybePop();
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _restartTunnel() async {
    if (_launching) return;
    setState(() => _launching = true);
    try {
      final res = await ref.read(remoteControlProvider.notifier).restart();
      if (!mounted) return;
      if (!res.ok) {
        showBriefNotice(context, res.error ?? '重启 Remote Control 失败');
      } else if (res.confirmed) {
        showBriefNotice(context, '远程隧道已重新注册上线，可在网页端切换查看本机');
      } else {
        showBriefNotice(context, '隧道已重启，但暂未收到云端注册确认，请查看下方日志');
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _copyLink() async {
    final rc = ref.read(remoteControlProvider);
    await Clipboard.setData(ClipboardData(text: rc.effectiveUrl));
    if (mounted) {
      showBriefNotice(context, '已复制网页版链接，可在手机或电脑浏览器打开');
    }
  }

  Future<void> _stopTunnel() async {
    await ref.read(remoteControlProvider.notifier).stop();
    if (mounted) {
      showBriefNotice(context, '已停止 Remote Control 远程隧道');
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
    final rc = ref.watch(remoteControlProvider);
    final chatBusy = ref.watch(chatProvider.select((c) => c.isBusy));
    final runningIds = ref.watch(
      chatProvider.select((c) => c.runningSessionIds),
    );
    final draftId = ref.watch(chatProvider.select((c) => c.draftSessionId));
    // Watch sessions list so empty-count updates immediately after cleanup.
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
    final busy = _launching || rc.isStarting;
    final unconfirmedRunning = rc.isRunning && !rc.confirmed;

    final (tone, statusHeadline) = switch (rc.phase) {
      RemoteControlPhase.running => rc.confirmed
          ? (StatusTone.ok, '远程隧道已连接')
          : (StatusTone.busy, '进程已启动，等待云端注册…'),
      RemoteControlPhase.starting => (StatusTone.busy, '正在建立云端隧道…'),
      RemoteControlPhase.error => (StatusTone.error, '远程隧道未就绪'),
      RemoteControlPhase.stopped => (StatusTone.idle, '远程隧道未启动'),
    };

    final hostModeDesc = rc.isLocal
        ? '本机托管 · agy remote-control serve（前台保活）'
        : rc.usedFallbackDaemon
        ? '${rc.hostLabel} · 后台 serve 托管模式'
        : '${rc.hostLabel} · 远端守护服务';

    final deviceNameLabel = rc.deviceName;
    final urlLabel = rc.effectiveUrl.replaceFirst(RegExp(r'^https://'), '');
    final logsExpanded =
        _showLogs || rc.error != null || rc.warning != null || unconfirmedRunning;
    final visibleLogs = rc.logs.length > 20
        ? rc.logs.sublist(rc.logs.length - 20)
        : rc.logs;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OverviewCard(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          leading: OverviewGlyph(
            AppIcons.webConsole,
            tint: rc.isConfirmedConnected ? 2 : 0,
          ),
          title: Row(
            children: [
              StatusDot(tone: tone, size: 7),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusHeadline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hostModeDesc),
              if (deviceNameLabel != null) ...[
                const SizedBox(height: 2),
                Text(
                  '网页端机器名：$deviceNameLabel',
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
                urlLabel,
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
                  '当前原生对话正在生成中。由于 agy acp 与 Remote Control 共享磁盘会话历史，建议等本轮完成后再在网页版操作同一对话，或先在网页版开启新对话。',
            ),
          ),
        ],
        if (rc.isLocal && apiKeyMode) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.error,
              iconColor: colors.danger,
              message:
                  '当前本机引擎使用 Gemini API Key 模式。官方 Remote Control 网页版仅支持 Google 账号 OAuth 登录。',
              actionLabel: '前往本机引擎切换认证',
              onAction: _openEngineSettings,
            ),
          ),
        ] else if (rc.error case final err?) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.error,
              iconColor: colors.danger,
              message: err,
              actionLabel: rc.isLocal ? '前往本机引擎检查安装与登录' : null,
              onAction: rc.isLocal ? _openEngineSettings : null,
            ),
          ),
        ] else if (rc.warning case final warn?) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.warning,
              iconColor: colors.warning,
              message: warn,
              actionLabel: rc.isRunning ? '重启隧道' : (rc.isLocal ? '前往本机引擎检查更新/登录' : null),
              onAction: rc.isRunning
                  ? () => unawaited(_restartTunnel())
                  : (rc.isLocal ? _openEngineSettings : null),
            ),
          ),
        ] else if (unconfirmedRunning) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _NoticeBanner(
              icon: AppIcons.warning,
              iconColor: colors.warning,
              message: deviceNameLabel != null
                  ? '尚未收到云端注册确认。请确认浏览器与 AGY Go 登录了同一个 Google 账号，并在网页左上角设备列表查找「$deviceNameLabel」，或查看下方隧道日志。'
                  : '尚未收到云端注册确认。请确认浏览器与 AGY Go 登录了同一个 Google 账号，或查看下方隧道日志排查网络/认证状态。',
              actionLabel: '重启隧道',
              onAction: () => unawaited(_restartTunnel()),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton.icon(
            key: const ValueKey('remote-control-primary-btn'),
            onPressed: busy
                ? null
                : () => unawaited(
                    _startAndOpen(
                      external: false,
                      allowUnconfirmedOpen: rc.isRunning,
                    ),
                  ),
            icon: busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    rc.isRunning ? AppIcons.browser : AppIcons.webConsole,
                    size: 18,
                  ),
            label: Text(
              busy
                  ? '正在建立云端隧道…'
                  : unconfirmedRunning
                  ? '仍然打开官方网页版'
                  : rc.isRunning
                  ? '打开官方网页版（应用内浏览器）'
                  : '启动隧道并打开官方网页版',
            ),
          ),
        ),
        const SizedBox(height: 16),
        ListPageCard(
          children: [
            ListPageRow(
              icon: AppIcons.openExternal,
              title: '在外部浏览器打开',
              subtitle: '使用系统 Chrome / 浏览器打开，支持添加到主屏幕 PWA',
              onTap: busy
                  ? null
                  : () => unawaited(
                      _startAndOpen(
                        external: true,
                        allowUnconfirmedOpen: true,
                      ),
                    ),
            ),
            ListPageRow(
              icon: AppIcons.copy,
              title: '复制网页版链接',
              subtitle: '发给电脑或平板浏览器，远程操控当前主机的 agy',
              onTap: () => unawaited(_copyLink()),
            ),
            if (emptyCount > 0 || rc.isLocal)
              ListPageRow(
                icon: AppIcons.clearAll,
                title: emptyCount > 0
                    ? '清理 $emptyCount 个空对话'
                    : '扫描并清理空对话',
                subtitle: emptyCount > 0
                    ? '移除本机与网页端未发消息的 Untitled Conversation，并同步刷新网页列表'
                    : _scanningEmpty
                    ? '正在扫描本机 agy 磁盘记录…'
                    : '检查本机与网页端残留的 Untitled Conversation',
                onTap: () => unawaited(_cleanEmpty()),
              ),
            ListPageRow(
              icon: AppIcons.refresh,
              title: '刷新隧道状态',
              subtitle: rc.checking ? '正在检测…' : '重新检查本机或 SSH 远端的 Remote Control 状态',
              onTap: (busy || rc.checking)
                  ? null
                  : () => unawaited(
                      ref.read(remoteControlProvider.notifier).refreshStatus(),
                    ),
            ),
            if (rc.isRunning)
              ListPageRow(
                icon: AppIcons.restart,
                title: '重启 Remote Control 隧道',
                subtitle: '重新向 Google 云端注册本机（网页未看到机器或令牌刷新断连时使用）',
                onTap: busy ? null : () => unawaited(_restartTunnel()),
              ),
            if (rc.logs.isNotEmpty)
              ListPageRow(
                icon: AppIcons.terminal,
                title: logsExpanded ? '收起隧道诊断日志' : '查看隧道诊断日志',
                subtitle: '最近 ${rc.logs.length} 条 agy remote-control 输出',
                onTap: () => setState(() => _showLogs = !logsExpanded),
              ),
            if (rc.isRunning || rc.isStarting)
              ListPageRow(
                icon: AppIcons.stop,
                title: '停止 Remote Control 隧道',
                subtitle: '关闭后台隧道进程并释放前台保活锁',
                danger: true,
                onTap: () => unawaited(_stopTunnel()),
              ),
          ],
        ),
        if (logsExpanded && rc.logs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Padding(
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
                        '隧道日志',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: rc.logs.join('\n')),
                          );
                          if (context.mounted) {
                            showBriefNotice(context, '已复制隧道诊断日志');
                          }
                        },
                        child: const Text('复制'),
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
                          visibleLogs.join('\n'),
                          style: AppType.monoLabel(color: colors.codeWellFg),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            '说明：官方网页版需在浏览器登录与本机 agy 相同的 Google 账号；打开后点击左上角设备列表选择「${deviceNameLabel ?? '本机设备'}」（如未刷新可点右上角刷新按钮）。切后台易断流时可在「保活与更新」开启 Shizuku 深度保活。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textTertiary,
            ),
          ),
        ),
      ],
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
