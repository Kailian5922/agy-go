import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../l10n/app_strings.dart';
import '../../state/hub_state.dart';
import '../common/app_sheet.dart';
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
/// - Enables Android WebView mixed-content compatibility and third-party cookies
///   so loopback WebSocket / CSRF cookie handshakes succeed reliably.
/// - Provides one-tap fallback to Chrome Custom Tabs (with a freshly minted
///   `#t=` token — or automatic local Hub restart if the one-time token was
///   already consumed and `/auth/mint` is unavailable, preventing white screens).
/// - Captures WebView console, HTTP, and subresource errors alongside `agy --hub`
///   process logs in an in-page redacted diagnostics sheet.
/// - Provides one-tap "停止 Hub" to immediately reclaim phone RAM.
/// - Automatically refreshes `sessionsProvider`, `agyConfigProvider`, and
///   installed plugins when returning to native AGY Go chat.
class HubWebViewPage extends ConsumerStatefulWidget {
  const HubWebViewPage({
    super.key,
    required this.initialUrl,
    this.title,
    this.route,
    this.workspaceUri,
    this.bannerHint,
    this.isLocal = true,
  });

  final String initialUrl;
  final String? title;
  final String? route;
  final String? workspaceUri;
  final String? bannerHint;
  final bool isLocal;

  @override
  ConsumerState<HubWebViewPage> createState() => _HubWebViewPageState();
}

class _HubWebViewPageState extends ConsumerState<HubWebViewPage> {
  static const int _maxWebDiagnostics = 80;

  WebViewController? _controller;
  ProviderContainer? _container;
  late String _currentUrl;
  int _progress = 0;
  String? _loadError;
  bool _bannerDismissed = false;
  bool _syncedOnExit = false;
  bool _restartingForBrowser = false;
  bool _stoppingHub = false;
  bool _needsAuthRecovery = false;
  final List<String> _webDiagnostics = <String>[];
  int _diagnosticErrorCount = 0;

  @override
  void initState() {
    super.initState();
    _currentUrl = normalizeHubUrlToLocalhost(widget.initialUrl);
    if (ref.read(hubWebViewBodyBuilderProvider) == null) {
      _initWebView();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
  }

  void _recordDiagnostic(String entry, {bool isError = false}) {
    final clean = redactHubSecrets(entry).trim();
    if (clean.isEmpty) return;
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    if (!mounted) {
      _webDiagnostics.add('[$ts] $clean');
      if (_webDiagnostics.length > _maxWebDiagnostics) {
        _webDiagnostics.removeAt(0);
      }
      if (isError) _diagnosticErrorCount++;
      return;
    }
    setState(() {
      _webDiagnostics.add('[$ts] $clean');
      if (_webDiagnostics.length > _maxWebDiagnostics) {
        _webDiagnostics.removeAt(0);
      }
      if (isError) _diagnosticErrorCount++;
    });
  }

  void _initWebView() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setOnConsoleMessage((msg) {
        final isErr = msg.level == JavaScriptLogLevel.error;
        if (isErr || msg.level == JavaScriptLogLevel.warning) {
          final lower = msg.message.toLowerCase();
          if (lower.contains('csrf') ||
              lower.contains('unauthenticated') ||
              lower.contains('missing ls csrf')) {
            _needsAuthRecovery = true;
          }
          _recordDiagnostic(
            '[console:${msg.level.name}] ${msg.message}',
            isError: isErr,
          );
        }
      })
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
          onPageFinished: (finishedUrl) {
            if (!mounted) return;
            setState(() {
              _progress = 100;
              // Once loaded, strip any consumed single-use `#t=` from `_currentUrl`
              // so later refreshes reuse the CSRF cookie instead of a stale token.
              if (finishedUrl.isNotEmpty) {
                final uri = Uri.tryParse(finishedUrl);
                if (uri != null && isLoopbackNavigationUri(uri)) {
                  _currentUrl = stripHubBootstrapFragment(
                    normalizeHubUrlToLocalhost(finishedUrl),
                  );
                }
              }
            });
          },
          onHttpError: (error) {
            final status = error.response?.statusCode ?? 0;
            final reqUrl = error.request?.uri.toString() ?? '';
            final reqUri = error.request?.uri;
            if ((status == 401 || status == 403) &&
                reqUri != null &&
                isLoopbackNavigationUri(reqUri)) {
              _needsAuthRecovery = true;
            }
            _recordDiagnostic(
              '[http $status] $reqUrl',
              isError: status >= 400,
            );
          },
          onWebResourceError: (error) {
            final desc = error.description.isNotEmpty
                ? error.description
                : 'code ${error.errorCode}';
            if (error.isForMainFrame == false) {
              _recordDiagnostic(
                '[subresource ${error.errorCode}] ${error.url ?? ''}: $desc',
                isError: true,
              );
              return;
            }
            _needsAuthRecovery = true;
            _recordDiagnostic(
              '[mainframe ${error.errorCode}] ${error.url ?? ''}: $desc',
              isError: true,
            );
            if (mounted) {
              setState(() {
                _loadError = error.description.isNotEmpty
                    ? error.description
                    : context.tr(
                        '页面加载失败（code ${error.errorCode}）',
                        'Page failed to load (code ${error.errorCode})',
                      );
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

    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      unawaited(
        platform
            .setMixedContentMode(MixedContentMode.compatibilityMode)
            .catchError((_) {}),
      );
      final cookiePlatform = WebViewCookieManager().platform;
      if (cookiePlatform is AndroidWebViewCookieManager) {
        unawaited(
          cookiePlatform
              .setAcceptThirdPartyCookies(platform, true)
              .catchError((_) {}),
        );
      }
    }

    _controller = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final bg = Theme.of(context).colorScheme.surface;
      unawaited(_loadBootstrapUrl(controller, bg, _currentUrl));
    });
  }

  Future<void> _resetWebViewSessionState(
    WebViewController controller, {
    bool clearCache = true,
  }) async {
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {}
    if (clearCache) {
      try {
        await controller.clearCache();
      } catch (_) {}
    }
    try {
      await controller.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _loadBootstrapUrl(
    WebViewController controller,
    Color bg,
    String url,
  ) async {
    unawaited(controller.setBackgroundColor(bg));
    // When opening a Hub instance carrying a fresh single-use `#t=` bootstrap token,
    // clear stale cookies and localStorage (where the Hub frontend persists
    // `agy_session_csrf_token`) so `#t=` always exchanges cleanly without keeping a
    // stale token from an earlier Hub process. Preserve HTTP cache so reopening the
    // same Hub reuses the ~5MB JS bundle immediately.
    if (extractHubBootstrapToken(url) != null) {
      await _resetWebViewSessionState(controller, clearCache: false);
    }
    if (!mounted) return;
    await controller.loadRequest(Uri.parse(url));
  }

  String? _workspacePathFromUri(String? uriStr) {
    if (uriStr == null || uriStr.trim().isEmpty) return null;
    final parsed = Uri.tryParse(uriStr.trim());
    if (parsed != null && parsed.scheme == 'file') {
      return parsed.toFilePath();
    }
    return uriStr.trim().startsWith('/') ? uriStr.trim() : null;
  }

  Future<void> _handleExternalNavigation(String url) async {
    final opened = await ref.read(hubProvider.notifier).openInBrowser(
      url: url,
      external: false,
    );
    if (!opened && mounted) {
      showBriefNotice(
        context,
        context.tr(
          '未能拉起系统浏览器完成外部授权',
          'Could not open browser for external sign-in',
        ),
      );
    }
  }

  void _triggerSyncOnce({bool deferred = false}) {
    if (_syncedOnExit) return;
    _syncedOnExit = true;
    final container = _container;
    void runSync() {
      try {
        if (mounted) {
          unawaited(ref.read(hubProvider.notifier).syncAfterWebExit());
        } else if (container != null) {
          unawaited(container.read(hubProvider.notifier).syncAfterWebExit());
        }
      } catch (_) {}
    }
    if (deferred) {
      scheduleMicrotask(runSync);
    } else {
      runSync();
    }
  }

  Future<void> _reloadFresh({
    bool remint = true,
    bool clearCache = false,
    bool forceTokenRestart = false,
  }) async {
    final hadLoadError = _loadError != null;
    final shouldRestartToken = forceTokenRestart || _needsAuthRecovery || hadLoadError;
    if (mounted) {
      setState(() {
        _loadError = null;
        _progress = 10;
      });
    }
    if (clearCache) {
      try {
        await _controller?.clearCache();
      } catch (_) {}
    }
    if (remint && mounted) {
      final hostTheme = Theme.of(context).brightness == Brightness.dark
          ? 'dark'
          : 'light';
      try {
        String? fresh;
        if (widget.isLocal) {
          final entry = await ref
              .read(hubProvider.notifier)
              .resolveFreshWebViewUrl(
                route: widget.route,
                hostTheme: hostTheme,
                workspaceUri: widget.workspaceUri,
                workingDir: _workspacePathFromUri(widget.workspaceUri),
                forceTokenRestart: shouldRestartToken,
                onRestarting: () {
                  if (mounted) {
                    showBriefNotice(
                      context,
                      context.tr(
                        '正在重新生成应用内网页登录令牌…',
                        'Refreshing in-app web login token…',
                      ),
                    );
                  }
                  _recordDiagnostic(
                    '[hub] restarting local Hub to re-authenticate embedded WebView',
                  );
                },
              );
          if (entry.ok) {
            fresh = entry.url;
            if (entry.hasBootstrapToken || entry.restarted) {
              _needsAuthRecovery = false;
            }
          } else if (entry.error != null) {
            _recordDiagnostic(
              '[hub] WebView refresh URL failed: ${entry.error}',
              isError: true,
            );
          }
        } else {
          fresh = await ref.read(hubProvider.notifier).resolveOpenUrl(
            route: widget.route,
            hostTheme: hostTheme,
            workspaceUri: widget.workspaceUri,
          );
        }
        if (!mounted) return;
        if (fresh != null && fresh.isNotEmpty) {
          final hasFreshTok = extractHubBootstrapToken(fresh) != null;
          final target = hasFreshTok ? fresh : stripHubBootstrapFragment(fresh);
          setState(() => _currentUrl = target);
          final ctrl = _controller;
          if (ctrl != null) {
            if (hasFreshTok) {
              await _resetWebViewSessionState(ctrl);
              if (!mounted) return;
            }
            await ctrl.loadRequest(Uri.parse(target));
          }
          return;
        }
      } catch (e) {
        _recordDiagnostic('[hub] refresh error: $e', isError: true);
      }
    }
    if (!mounted) return;
    final cleanUrl = stripHubBootstrapFragment(_currentUrl);
    if (cleanUrl != _currentUrl) {
      setState(() => _currentUrl = cleanUrl);
    }
    await _controller?.reload();
  }

  Future<void> _openInCustomTabs() async {
    if (_restartingForBrowser) return;
    final hostTheme = Theme.of(context).brightness == Brightness.dark
        ? 'dark'
        : 'light';
    setState(() => _restartingForBrowser = true);
    try {
      final entry = await ref
          .read(hubProvider.notifier)
          .resolveFreshBrowserUrl(
            route: widget.route,
            hostTheme: hostTheme,
            workspaceUri: widget.workspaceUri,
            workingDir: _workspacePathFromUri(widget.workspaceUri),
            onRestarting: () {
              if (mounted) {
                showBriefNotice(
                  context,
                  context.tr(
                    '正在重启本地 Hub 生成 Chrome 登录令牌…',
                    'Restarting local Hub for Chrome login token…',
                  ),
                );
              }
              _recordDiagnostic(
                '[hub] no fresh #t token for Chrome; restarting local Hub',
              );
            },
          );
      if (!mounted) return;
      if (!entry.ok) {
        _recordDiagnostic(
          '[hub] Chrome launch aborted: ${entry.error ?? "unknown"}',
          isError: true,
        );
        showBriefNotice(
          context,
          entry.error ??
              context.tr(
                '重启本地 Hub 失败，未能打开 Chrome',
                'Failed to restart local Hub for Chrome',
              ),
        );
        return;
      }

      _recordDiagnostic(
        '[hub] launching Chrome Custom Tabs (port=${entry.port ?? "n/a"}, hasToken=${entry.hasBootstrapToken}, restarted=${entry.restarted})',
      );
      final opened = await ref.read(hubProvider.notifier).openInBrowser(
        url: entry.url!,
        external: false,
      );
      if (!opened && mounted) {
        _recordDiagnostic(
          '[hub] failed to launch Chrome Custom Tabs',
          isError: true,
        );
        showBriefNotice(
          context,
          context.tr(
            '未能打开浏览器，请检查系统是否已安装 Chrome',
            'Could not open browser. Check if Chrome is installed.',
          ),
        );
      }
    } catch (e) {
      _recordDiagnostic('[hub] Chrome launch exception: $e', isError: true);
      if (mounted) {
        showBriefNotice(
          context,
          context.tr('打开 Chrome 失败：$e', 'Failed to open Chrome: $e'),
        );
      }
    } finally {
      if (mounted) setState(() => _restartingForBrowser = false);
    }
  }

  Future<void> _restartLocalHubAndReload() async {
    if (!widget.isLocal) return;
    showBriefNotice(
      context,
      context.tr('正在重启本地官方网页版…', 'Restarting local Web UI…'),
    );
    final res = await ref
        .read(hubProvider.notifier)
        .restart(workingDir: _workspacePathFromUri(widget.workspaceUri));
    if (!mounted) return;
    if (!res.ok) {
      showBriefNotice(
        context,
        res.error ?? context.tr('重启本地 Hub 失败', 'Failed to restart local Hub'),
      );
      return;
    }
    await _reloadFresh(remint: true, clearCache: true);
  }

  Future<void> _showDiagnosticsSheet() async {
    final hub = ref.read(hubProvider);
    final webLines = List<String>.from(_webDiagnostics);
    final hubLines = List<String>.from(hub.logs);
    final combinedForCopy = [
      '=== AGY Go Hub Diagnostics ===',
      'Mode: ${widget.isLocal ? "local" : "ssh"} | Port: ${hub.localPort ?? "n/a"} | Phase: ${hub.phase.name}',
      'URL: ${redactHubSecrets(_currentUrl)}',
      if (hub.warning != null) 'Warning: ${hub.warning}',
      if (hub.error != null) 'Error: ${hub.error}',
      if (_loadError != null) 'WebView Error: $_loadError',
      '',
      '--- WebView Console / HTTP / Resource (${webLines.length}) ---',
      if (webLines.isEmpty)
        context.tr('(无异常记录)', '(no errors recorded)')
      else
        ...webLines,
      '',
      '--- agy --hub Process Logs (${hubLines.length}) ---',
      if (hubLines.isEmpty)
        context.tr('(暂无进程日志)', '(no process logs)')
      else
        ...hubLines.map(redactHubSecrets),
    ].join('\n');

    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final scheme = theme.colorScheme;
        final dsh = DshColors.of(sheetCtx);
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(
                  sheetCtx.tr('网页版诊断日志', 'Web UI Diagnostics'),
                  actions: [
                    SheetIconButton(
                      key: const ValueKey('hub-diagnostics-copy-btn'),
                      icon: AppIcons.copy,
                      tooltip: sheetCtx.tr('复制全部诊断日志', 'Copy all logs'),
                      onPressed: () {
                        unawaited(
                          Clipboard.setData(
                            ClipboardData(text: combinedForCopy),
                          ),
                        );
                        showBriefNotice(
                          sheetCtx,
                          sheetCtx.tr('已复制脱敏后的诊断日志', 'Copied redacted logs'),
                        );
                      },
                    ),
                    if (widget.isLocal)
                      SheetIconButton(
                        key: const ValueKey('hub-diagnostics-restart-btn'),
                        icon: AppIcons.restart,
                        tooltip: sheetCtx.tr('重启本地 Hub', 'Restart local Hub'),
                        onPressed: () {
                          Navigator.of(sheetCtx).pop();
                          unawaited(_restartLocalHubAndReload());
                        },
                      ),
                  ],
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (hub.warning != null && hub.warning!.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: dsh.warning.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              hub.warning!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                        Text(
                          sheetCtx.tr(
                            'WebView 网络与控制台（${webLines.length}）',
                            'WebView Network & Console (${webLines.length})',
                          ),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: dsh.textTertiary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          key: const ValueKey('hub-diagnostics-web-box'),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest.withValues(
                              alpha: 0.45,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: SelectableText(
                            webLines.isEmpty
                                ? sheetCtx.tr(
                                    '暂无 WebView HTTP/控制台报错。若页面仍卡在加载，请先点击刷新或重启本地 Hub。',
                                    'No WebView HTTP/console errors. Try refreshing or restarting the local Hub.',
                                  )
                                : webLines.join('\n'),
                            style: AppType.monoLabel(
                              color: scheme.onSurface,
                            ).copyWith(fontSize: 11, height: 1.45),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          sheetCtx.tr(
                            'agy --hub 进程输出（${hubLines.length}）',
                            'agy --hub Process Output (${hubLines.length})',
                          ),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: dsh.textTertiary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          key: const ValueKey('hub-diagnostics-proc-box'),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest.withValues(
                              alpha: 0.45,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: SelectableText(
                            hubLines.isEmpty
                                ? sheetCtx.tr('暂无进程日志输出。', 'No process logs yet.')
                                : hubLines.map(redactHubSecrets).join('\n'),
                            style: AppType.monoLabel(
                              color: scheme.onSurface,
                            ).copyWith(fontSize: 11, height: 1.45),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _stopHubAndClose() async {
    if (_stoppingHub) return;
    setState(() => _stoppingHub = true);
    try {
      final ctrl = _controller;
      if (ctrl != null) {
        // Sever in-flight SSE / Connect-RPC / WebSocket streams and wipe cookies/cache
        // BEFORE stopping `agy --hub` so Go shuts down gracefully and Chromium releases
        // its per-origin connection pool cleanly.
        try {
          await ctrl.loadRequest(Uri.parse('about:blank'));
        } catch (_) {}
        await _resetWebViewSessionState(ctrl);
      }
      await ref.read(hubProvider.notifier).stop();
      _triggerSyncOnce();
      if (!mounted) return;
      showBriefNotice(
        context,
        context.tr(
          '已停止本地网页版并释放内存',
          'Stopped local Web UI and freed memory',
        ),
      );
      Navigator.of(context).maybePop();
    } finally {
      if (mounted) setState(() => _stoppingHub = false);
    }
  }

  @override
  void dispose() {
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      unawaited(ctrl.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
    }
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
              ? context.tr(
                  '本机 · localhost:${hub.localPort}',
                  'Local · localhost:${hub.localPort}',
                )
              : context.tr(
                  'SSH 转发 · localhost:${hub.localPort}',
                  'SSH · localhost:${hub.localPort}',
                ))
        : (widget.isLocal
              ? context.tr('本机 Hub', 'Local Hub')
              : context.tr('SSH 转发', 'SSH Forward'));
    final hintText = widget.bannerHint ??
        (!widget.isLocal
            ? context.tr(
                'SSH 端口转发已开启：长对话建议在 Wi-Fi 下使用，移动网络日常对话推荐回到原生界面省流量',
                'SSH forwarding active: use Wi-Fi for long chats, or return to native UI on cellular.',
              )
            : null);
    final hasDiagnosticsAlert =
        _diagnosticErrorCount > 0 ||
        (hub.warning != null && hub.warning!.isNotEmpty);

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
                      tooltip: context.tr('返回原生聊天', 'Back to native chat'),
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
                            widget.title ??
                                context.tr('官方本地网页版', 'Official Local Web UI'),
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
                      tooltip: context.tr('清缓存并刷新页面', 'Clear cache & reload'),
                      onPressed: () => unawaited(
                        _reloadFresh(remint: true, clearCache: true),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('hub-webview-logs-btn'),
                      tooltip: context.tr('查看网页与 Hub 诊断日志', 'View diagnostics'),
                      onPressed: () => unawaited(_showDiagnosticsSheet()),
                      icon: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          const Icon(AppIcons.diagnostics, size: 19),
                          if (hasDiagnosticsAlert)
                            Positioned(
                              right: -2,
                              top: -2,
                              child: Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: dsh.warning,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('hub-webview-browser-btn'),
                      icon: _restartingForBrowser
                          ? SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: scheme.primary,
                              ),
                            )
                          : const Icon(AppIcons.openExternal, size: 19),
                      tooltip: context.tr('在 Chrome 应用内标签页打开', 'Open in Chrome'),
                      onPressed: _restartingForBrowser
                          ? null
                          : () => unawaited(_openInCustomTabs()),
                    ),
                    IconButton(
                      key: const ValueKey('hub-webview-stop-btn'),
                      icon: _stoppingHub
                          ? SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: scheme.error,
                              ),
                            )
                          : Icon(AppIcons.stop, size: 19, color: scheme.error),
                      tooltip: context.tr('停止本地 Hub 释放内存', 'Stop Hub to free RAM'),
                      onPressed: _stoppingHub
                          ? null
                          : () => unawaited(_stopHubAndClose()),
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
                        tooltip: context.tr('收起提示', 'Dismiss'),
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
                              context.tr('本地官方网页版加载异常', 'Local Web UI Failed to Load'),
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
                                  onPressed: () => unawaited(
                                    _reloadFresh(
                                      remint: true,
                                      clearCache: true,
                                      forceTokenRestart: true,
                                    ),
                                  ),
                                  icon: const Icon(AppIcons.refresh, size: 16),
                                  label: Text(context.tr('刷新令牌重试', 'Refresh & Retry')),
                                ),
                                if (widget.isLocal)
                                  OutlinedButton.icon(
                                    onPressed: () =>
                                        unawaited(_restartLocalHubAndReload()),
                                    icon: const Icon(AppIcons.restart, size: 16),
                                    label: Text(context.tr('重启本地 Hub', 'Restart Hub')),
                                  ),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      unawaited(_openInCustomTabs()),
                                  icon: const Icon(
                                    AppIcons.openExternal,
                                    size: 16,
                                  ),
                                  label: Text(context.tr('改用浏览器打开', 'Open in Browser')),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      unawaited(_showDiagnosticsSheet()),
                                  icon: const Icon(
                                    AppIcons.diagnostics,
                                    size: 16,
                                  ),
                                  label: Text(context.tr('查看诊断日志', 'Diagnostics')),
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
