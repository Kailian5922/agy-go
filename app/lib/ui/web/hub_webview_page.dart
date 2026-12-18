import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../state/hub_state.dart';
import '../common/brief_notice.dart';
import '../theme/theme.dart';

/// Optional test/override builder for the WebView body of [HubWebViewPage] so
/// headless widget tests can verify toolbar controls, OAuth delegation, and
/// return-refresh behavior without requiring a live Android WebView surface.
typedef HubWebViewBodyBuilder = Widget Function(
  BuildContext context, {
  required String currentUrl,
  required ValueChanged<String> onExternalNavigation,
  required ValueChanged<int> onProgress,
  required ValueChanged<String?> onError,
});

final hubWebViewBodyBuilderProvider = Provider<HubWebViewBodyBuilder?>(
  (ref) => null,
);

/// Full-screen embedded container for the local official Antigravity Web UI
/// (`agy --hub` on `http://localhost:<port>` or SSH `dartssh2` loopback forward).
///
/// Key safeguards:
/// - External non-loopback OAuth/login links (e.g. `accounts.google.com`, GitHub,
///   partner OAuth) are intercepted in `NavigationDelegate` and handed off to
///   Chrome Custom Tabs so Google never rejects them with `disallowed_useragent`.
/// - Provides one-tap fallback to Chrome Custom Tabs (with a freshly minted
///   `#t=` token) for full browser OAuth cookies / file upload / PWA support.
/// - Provides one-tap "停止 Hub" to immediately reclaim phone RAM.
/// - Automatically refreshes `sessionsProvider`, `agyConfigProvider`, and
///   installed plugins when returning to native AGY Go chat.
class HubWebViewPage extends ConsumerStatefulWidget {
  const HubWebViewPage({
    super.key,
    required this.initialUrl,
    this.title = '官方本地网页版',
    this.route,
    this.workspaceUri,
    this.bannerHint,
    this.isLocal = true,
  });

  final String initialUrl;
  final String title;
  final String? route;
  final String? workspaceUri;
  final String? bannerHint;
  final bool isLocal;

  @override
  ConsumerState<HubWebViewPage> createState() => _HubWebViewPageState();
}

class _HubWebViewPageState extends ConsumerState<HubWebViewPage> {
  WebViewController? _controller;
  late final HubController _hubController;
  late String _currentUrl;
  int _progress = 0;
  String? _loadError;
  bool _bannerDismissed = false;
  bool _syncedOnExit = false;

  @override
  void initState() {
    super.initState();
    _hubController = ref.read(hubProvider.notifier);
    _currentUrl = normalizeHubUrlToLocalhost(widget.initialUrl);
    if (ref.read(hubWebViewBodyBuilderProvider) == null) {
      _initWebView();
    }
  }

  void _initWebView() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (_) {
            if (mounted && _loadError != null) {
              setState(() => _loadError = null);
            }
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _progress = 100);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == false) return;
            if (mounted) {
              setState(() {
                _loadError = error.description.isNotEmpty
                    ? error.description
                    : '页面加载失败（code ${error.errorCode}）';
              });
            }
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null || isLoopbackNavigationUri(uri)) {
              return NavigationDecision.navigate;
            }
            unawaited(_handleExternalNavigation(request.url));
            return NavigationDecision.prevent;
          },
        ),
      );
    _controller = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bg = Theme.of(context).colorScheme.surface;
      unawaited(controller.setBackgroundColor(bg));
      unawaited(controller.loadRequest(Uri.parse(_currentUrl)));
    });
  }

  Future<void> _handleExternalNavigation(String url) async {
    final opened = await _hubController.openInBrowser(
      url: url,
      external: false,
    );
    if (!opened && mounted) {
      showBriefNotice(context, '未能拉起系统浏览器完成外部授权');
    }
  }

  void _triggerSyncOnce({bool deferred = false}) {
    if (_syncedOnExit) return;
    _syncedOnExit = true;
    if (deferred) {
      scheduleMicrotask(() => unawaited(_hubController.syncAfterWebExit()));
    } else {
      unawaited(_hubController.syncAfterWebExit());
    }
  }

  Future<void> _reloadFresh({bool remint = false}) async {
    if (mounted) {
      setState(() {
        _loadError = null;
        _progress = 10;
      });
    }
    if (remint) {
      final hostTheme = Theme.of(context).brightness == Brightness.dark
          ? 'dark'
          : 'light';
      final fresh = await _hubController.resolveOpenUrl(
        route: widget.route,
        hostTheme: hostTheme,
        workspaceUri: widget.workspaceUri,
      );
      if (fresh != null && fresh.isNotEmpty) {
        if (mounted) setState(() => _currentUrl = fresh);
        await _controller?.loadRequest(Uri.parse(fresh));
        return;
      }
    }
    await _controller?.reload();
  }

  Future<void> _openInCustomTabs() async {
    final hostTheme = Theme.of(context).brightness == Brightness.dark
        ? 'dark'
        : 'light';
    final fresh = await _hubController.resolveOpenUrl(
      route: widget.route,
      hostTheme: hostTheme,
      workspaceUri: widget.workspaceUri,
    );
    final target = fresh ?? _currentUrl;
    final opened = await _hubController.openInBrowser(
      url: target,
      external: false,
    );
    if (!opened && mounted) {
      showBriefNotice(context, '未能打开浏览器，请检查系统是否已安装 Chrome');
    }
  }

  Future<void> _stopHubAndClose() async {
    await _hubController.stop();
    _triggerSyncOnce();
    if (!mounted) return;
    showBriefNotice(context, '已停止本地网页版并释放内存');
    Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _triggerSyncOnce(deferred: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final hub = ref.watch(hubProvider);
    final customBuilder = ref.watch(hubWebViewBodyBuilderProvider);
    final portLabel = hub.localPort != null
        ? (widget.isLocal
              ? '本机 · localhost:${hub.localPort}'
              : 'SSH 转发 · localhost:${hub.localPort}')
        : (widget.isLocal ? '本机 Hub' : 'SSH 转发');
    final hintText = widget.bannerHint ??
        (!widget.isLocal
            ? 'SSH 端口转发已开启：长对话建议在 Wi-Fi 下使用，移动网络日常对话推荐回到原生界面省流量'
            : null);

    return PopScope(
      onPopInvokedWithResult: (_, _) => _triggerSyncOnce(),
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          child: Column(
            children: [
              // Compact native top bar matching AGY Go surface language.
              Container(
                key: const ValueKey('hub-webview-toolbar'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  border: Border(
                    bottom: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      key: const ValueKey('hub-webview-back-btn'),
                      icon: const Icon(AppIcons.back, size: 20),
                      tooltip: '返回原生聊天',
                      onPressed: () {
                        _triggerSyncOnce();
                        Navigator.of(context).maybePop();
                      },
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            portLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.monoLabel(
                              color: dsh.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('hub-webview-refresh-btn'),
                      icon: const Icon(AppIcons.refresh, size: 19),
                      tooltip: '刷新页面',
                      onPressed: () => unawaited(_reloadFresh(remint: false)),
                    ),
                    IconButton(
                      key: const ValueKey('hub-webview-browser-btn'),
                      icon: const Icon(AppIcons.openExternal, size: 19),
                      tooltip: '在 Chrome 应用内标签页打开',
                      onPressed: () => unawaited(_openInCustomTabs()),
                    ),
                    IconButton(
                      key: const ValueKey('hub-webview-stop-btn'),
                      icon: Icon(AppIcons.stop, size: 19, color: scheme.error),
                      tooltip: '停止本地 Hub 释放内存',
                      onPressed: () => unawaited(_stopHubAndClose()),
                    ),
                  ],
                ),
              ),
              if (_progress > 0 && _progress < 100)
                LinearProgressIndicator(
                  value: _progress / 100.0,
                  minHeight: 2,
                ),
              if (hintText != null && !_bannerDismissed)
                Container(
                  key: const ValueKey('hub-webview-hint-banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                  color: scheme.primaryContainer.withValues(alpha: 0.32),
                  child: Row(
                    children: [
                      Icon(AppIcons.info, size: 15, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hintText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(AppIcons.close, size: 16),
                        visualDensity: VisualDensity.compact,
                        tooltip: '收起提示',
                        onPressed: () =>
                            setState(() => _bannerDismissed = true),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Stack(
                  children: [
                    if (customBuilder != null)
                      customBuilder(
                        context,
                        currentUrl: _currentUrl,
                        onExternalNavigation: (u) =>
                            unawaited(_handleExternalNavigation(u)),
                        onProgress: (p) {
                          if (mounted) setState(() => _progress = p);
                        },
                        onError: (e) {
                          if (mounted) setState(() => _loadError = e);
                        },
                      )
                    else if (_controller != null)
                      WebViewWidget(controller: _controller!),
                    if (_loadError != null)
                      Container(
                        color: scheme.surface.withValues(alpha: 0.96),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              AppIcons.warning,
                              size: 36,
                              color: dsh.warning,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '本地官方网页版加载异常',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _loadError!,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: () =>
                                      unawaited(_reloadFresh(remint: true)),
                                  icon: const Icon(AppIcons.refresh, size: 16),
                                  label: const Text('刷新令牌重试'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      unawaited(_openInCustomTabs()),
                                  icon: const Icon(
                                    AppIcons.openExternal,
                                    size: 16,
                                  ),
                                  label: const Text('改用浏览器打开'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
