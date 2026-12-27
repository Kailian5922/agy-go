import '../l10n/app_strings.dart';
import 'dart:async';

import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_models.dart';
import 'agy_config_state.dart';
import 'chat_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'remote_control_state.dart';
import 'runtime_state.dart';
import 'sessions_state.dart';

const kDefaultHubPort = 4400;

final _ansiRegex = RegExp(r'\x1B\[[;\d]*[ -/]*[@-~]');
final _localHubUrlRegex = RegExp(
  r'''http://(?:127\.0\.0\.1|localhost):(\d{2,5})(?:/[^\s"'<>`]*)?''',
  caseSensitive: false,
);
final _fragmentTokenRegex = RegExp(
  r'''(#(?:[^&\s"'<>]*&)?t=)([^&\s"'<>]+)''',
  caseSensitive: false,
);
final _jsonSecretRegex = RegExp(
  r'("(?:csrfToken|sessionToken|bootstrapToken|x-codeium-csrf-token)"\s*:\s*")[^"]+(")',
  caseSensitive: false,
);

/// Extracts a local `agy --hub` URL (`http://127.0.0.1:<port>/...` or
/// `http://localhost:<port>/...`) from CLI output, stripping ANSI & punctuation.
String? extractLocalHubUrl(String raw) {
  if (raw.isEmpty) return null;
  final cleaned = raw.replaceAll(_ansiRegex, '');
  final openIdx = cleaned.indexOf('ANTIGRAVITY_OPEN_URL:');
  final target = openIdx >= 0
      ? cleaned.substring(openIdx + 'ANTIGRAVITY_OPEN_URL:'.length)
      : cleaned;
  final m = _localHubUrlRegex.firstMatch(target);
  if (m == null) return null;
  return m.group(0)!.replaceFirst(RegExp(r'[.,;)\]}]+$'), '');
}

/// Extracts the single-use `#t=<bootstrapToken>` fragment from a Hub URL.
String? extractHubBootstrapToken(String raw) {
  final m = _fragmentTokenRegex.firstMatch(raw);
  final tok = m?.group(2)?.trim();
  return (tok != null && tok.isNotEmpty) ? tok : null;
}

/// Extracts a remote Hub port printed by `buildRemoteHubStartCommand`.
int? extractRemoteHubPort(String raw) {
  final cleaned = raw.replaceAll(_ansiRegex, '');
  final marker = RegExp(
    r'AGY_GO_HUB_(?:STARTED|RUNNING)\s+port=(\d{2,5})',
  ).firstMatch(cleaned);
  if (marker != null) {
    return int.tryParse(marker.group(1)!);
  }
  final url = extractLocalHubUrl(cleaned);
  if (url != null) {
    final m = _localHubUrlRegex.firstMatch(url);
    if (m != null) return int.tryParse(m.group(1)!);
  }
  return null;
}

/// Extracts a freshly minted remote bootstrap token emitted by `buildRemoteHubMintCommand`.
String? extractMintedHubToken(String raw) {
  final cleaned = raw.replaceAll(_ansiRegex, '');
  final m = RegExp(r'AGY_GO_HUB_MINT_TOKEN=([^\s\r\n]+)').firstMatch(cleaned);
  final tok = m?.group(1)?.trim();
  return (tok != null && tok.isNotEmpty) ? tok : null;
}

/// Rewrites `http://127.0.0.1:<port>` to `http://localhost:<port>` (required so
/// Google OAuth & browser fetches match `localhost` allowlists on Android),
/// optionally replacing the port (e.g. for SSH local port forwarding).
String normalizeHubUrlToLocalhost(String raw, {int? overridePort}) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasScheme) {
    return raw.replaceFirst(
      RegExp(r'^http://127\.0\.0\.1(?=:\d)', caseSensitive: false),
      'http://localhost',
    );
  }
  final isLoopback = uri.host == '127.0.0.1' || uri.host.toLowerCase() == 'localhost';
  if (!isLoopback) return raw;
  return uri
      .replace(
        host: 'localhost',
        port: overridePort ?? uri.port,
      )
      .toString();
}

/// Builds a canonical `http://localhost:<port>/...` entry URL for `agy --hub`.
String buildHubTargetUrl({
  required int port,
  String? route,
  String? hostTheme,
  String? workspaceUri,
  String? bootstrapToken,
}) {
  final cleanRoute = route?.trim().replaceFirst(RegExp(r'^/+'), '') ?? '';
  final query = <String, String>{};
  final theme = hostTheme?.trim();
  if (theme != null && theme.isNotEmpty) query['hostTheme'] = theme;
  final ws = workspaceUri?.trim();
  if (ws != null && ws.isNotEmpty) query['workspaceUri'] = ws;

  final uri = Uri(
    scheme: 'http',
    host: 'localhost',
    port: port,
    path: cleanRoute.isEmpty ? '/' : '/$cleanRoute',
    queryParameters: query.isEmpty ? null : query,
    fragment: (bootstrapToken != null && bootstrapToken.trim().isNotEmpty)
        ? 't=${bootstrapToken.trim()}'
        : null,
  );
  return uri.toString();
}

/// Removes the `#t=<bootstrapToken>` fragment from a Hub URL once consumed so
/// subsequent WebView reloads reuse the established CSRF session cookie instead
/// of re-submitting an expired single-use bootstrap token.
String stripHubBootstrapFragment(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasFragment) return raw;
  final nextFragment = uri.fragment
      .replaceFirst(RegExp(r'(?:^|&)t=[^&]*', caseSensitive: false), '')
      .replaceFirst(RegExp(r'^&+'), '');
  if (nextFragment.isEmpty) {
    return uri.removeFragment().toString();
  }
  return uri.replace(fragment: nextFragment).toString();
}

/// Returns true iff [uri] should load inside the embedded Hub WebView.
///
/// Any non-loopback `http`/`https` destination (e.g. `accounts.google.com`,
/// GitHub/partner OAuth consent pages, docs) MUST return `false` so it opens in
/// Chrome Custom Tabs and avoids Google's `disallowed_useragent` WebView block.
bool isLoopbackNavigationUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'about' || scheme == 'data' || scheme == 'blob') return true;
  if (scheme != 'http' && scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'localhost' || host == '127.0.0.1' || host == '::1';
}

/// Redacts Hub bootstrap/CSRF tokens before displaying or copying logs.
String redactHubSecrets(String raw) {
  return raw
      .replaceAll(_ansiRegex, '')
      .replaceAllMapped(_fragmentTokenRegex, (m) => '${m.group(1)}[REDACTED_TOKEN]')
      .replaceAllMapped(_jsonSecretRegex, (m) => '${m.group(1)}[REDACTED_TOKEN]${m.group(2)}');
}

/// Maps common `agy --hub` CLI errors into clear user-facing Chinese guidance.
String? detectHubCliError(String raw) {
  final lower = raw.replaceAll(_ansiRegex, '').toLowerCase();
  if (lower.trim().isEmpty) return null;
  if ((lower.contains('unknown flag') ||
          lower.contains('flag provided but not defined')) &&
      lower.contains('hub')) {
    return tr('当前主机的 agy CLI 版本暂不支持 --hub 本地网页版，请升级至 v1.6.0+。', 'The agy CLI on this host doesn\'t support the --hub local web app yet. Please upgrade to v1.6.0+.');
  }
  if (lower.contains('address already in use') || lower.contains('eaddrinuse')) {
    return tr('本地 Hub 端口被占用，请重试自动分配空闲端口。', 'The local Hub port is in use. Retry to auto-assign a free port.');
  }
  if (lower.contains('not signed in') ||
      lower.contains('not logged into antigravity') ||
      lower.contains('no oauth token')) {
    return tr('尚未登录 Google 账号，请先完成 agy 登录。', 'Not signed in to a Google account. Please sign in to agy first.');
  }
  if (lower.contains('command not found') || lower.contains('no such file')) {
    return tr('未找到 agy 可执行文件，请检查主机安装路径。', 'agy executable not found. Check the host install path.');
  }
  return null;
}

class HubState {
  HubState({
    this.phase = HubPhase.stopped,
    this.localPort,
    this.remotePort,
    this.url,
    this.error,
    this.warning,
    this.logs = const [],
    this.isLocal = true,
    String? hostLabel,
  }) : hostLabel = hostLabel ?? tr('本机引擎', 'Local Engine');

  final HubPhase phase;
  final int? localPort;
  final int? remotePort;
  final String? url;
  final String? error;
  final String? warning;
  final List<String> logs;
  final bool isLocal;
  final String hostLabel;

  bool get isRunning => phase == HubPhase.running && localPort != null;
  bool get isStarting => phase == HubPhase.starting;

  /// Clean display URL without `#t=<token>`.
  String get displayAddress =>
      localPort != null ? 'http://localhost:$localPort' : 'http://localhost:$kDefaultHubPort';

  HubState copyWith({
    HubPhase? phase,
    int? localPort,
    bool clearLocalPort = false,
    int? remotePort,
    bool clearRemotePort = false,
    String? url,
    bool clearUrl = false,
    String? error,
    bool clearError = false,
    String? warning,
    bool clearWarning = false,
    List<String>? logs,
    bool? isLocal,
    String? hostLabel,
  }) => HubState(
    phase: phase ?? this.phase,
    localPort: clearLocalPort ? null : (localPort ?? this.localPort),
    remotePort: clearRemotePort ? null : (remotePort ?? this.remotePort),
    url: clearUrl ? null : (url ?? this.url),
    error: clearError ? null : (error ?? this.error),
    warning: clearWarning ? null : (warning ?? this.warning),
    logs: logs ?? this.logs,
    isLocal: isLocal ?? this.isLocal,
    hostLabel: hostLabel ?? this.hostLabel,
  );
}

class HubStartResult {
  const HubStartResult({
    required this.ok,
    this.port,
    this.url,
    this.error,
    this.needsEngineSetup = false,
  });

  const HubStartResult.ok({required int port, required String url})
    : this(ok: true, port: port, url: url);

  const HubStartResult.fail(String error, {bool needsEngineSetup = false})
    : this(ok: false, error: error, needsEngineSetup: needsEngineSetup);

  final bool ok;
  final int? port;
  final String? url;
  final String? error;
  final bool needsEngineSetup;
}

/// Result of preparing a fresh browser or WebView entry URL for `agy --hub`.
class HubEntryUrlResult {
  const HubEntryUrlResult({
    this.url,
    this.port,
    this.error,
    this.restarted = false,
    this.hasBootstrapToken = false,
  });

  final String? url;
  final int? port;
  final String? error;
  final bool restarted;
  final bool hasBootstrapToken;

  bool get ok => url != null && url!.isNotEmpty && error == null;
}

/// Tracks which cookie jar consumed the current local `agy --hub` process's
/// single-use `#t=` bootstrap token so switching between embedded WebView and
/// Chrome Custom Tabs automatically restarts local Hub only when needed.
enum HubAuthConsumer { none, webView, externalBrowser }

class _HubSessionTracker {
  HubAuthConsumer lastLocalConsumer = HubAuthConsumer.none;
  bool pendingRefreshOnResume = false;
  Future<void>? localStopFuture;
  Future<void>? localAcpSyncFuture;
  int hubSyncedConversationSeq = 0;

  void resetLocalConsumer() {
    lastLocalConsumer = HubAuthConsumer.none;
  }
}

final _hubSessionTrackerProvider = Provider<_HubSessionTracker>(
  (ref) => _HubSessionTracker(),
);

class HubController extends Notifier<HubState> {
  SshLocalPortTunnel? _sshTunnel;
  String? _sshInitialToken;
  bool _sshInitialTokenConsumed = false;
  int _sshOpSeq = 0;

  @override
  HubState build() {
    ref.onDispose(() {
      final tunnel = _sshTunnel;
      _sshTunnel = null;
      if (tunnel != null) {
        unawaited(tunnel.close());
      }
    });

    final activeHost = ref.watch(hostsProvider.select((h) => h.active));
    final hostLabel = ref.watch(hostsProvider.select((h) => h.activeLabel()));
    if (activeHost.isLocal) {
      // Tear down any leftover SSH port-forwarder when switching back to local host.
      final stale = _sshTunnel;
      _sshTunnel = null;
      if (stale != null) unawaited(stale.close());

      final hub = ref.watch(
        localRuntimeProvider.select(
          (s) => (
            phase: s.status.hubPhase,
            port: s.status.hubPort,
            url: s.status.hubUrl,
            error: s.status.hubError,
            warning: s.status.hubWarning,
            logs: s.status.hubLogs,
          ),
        ),
      );
      if (hub.phase == HubPhase.stopped || hub.phase == HubPhase.error) {
        ref.read(_hubSessionTrackerProvider).resetLocalConsumer();
      }
      return HubState(
        phase: hub.phase,
        localPort: hub.port,
        url: hub.url,
        error: hub.error,
        warning: hub.warning,
        logs: hub.logs,
        isLocal: true,
        hostLabel: hostLabel,
      );
    }

    return HubState(
      phase: HubPhase.stopped,
      isLocal: false,
      hostLabel: hostLabel,
    );
  }

  /// Ensures `agy --hub` is running on the active host (local Android process or
  /// remote SSH process + `dartssh2` local TCP port forwarder).
  Future<HubStartResult> ensureStarted({
    int preferredPort = kDefaultHubPort,
    String? workingDir,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final container = ref.container;
    final activeHost = container.read(hostsProvider).active;
    if (activeHost.isLocal) {
      return _ensureLocalStarted(
        container: container,
        preferredPort: preferredPort,
        workingDir: workingDir,
        timeout: timeout,
      );
    }
    return _ensureSshStarted(
      activeHost,
      preferredPort: preferredPort,
      workingDir: workingDir,
      timeout: timeout,
    );
  }

  /// Resolves a fresh `http://localhost:<localPort>/...#t=<token>` URL ready for
  /// WebView or Chrome Custom Tabs, minting a single-use bootstrap token when supported.
  ///
  /// Uses [ProviderContainer] directly so `hubProvider` rebuilds triggered by
  /// `hubLogs` / `hubPhase` updates never throw `UnmountedRefException`.
  Future<String?> resolveOpenUrl({
    String? route,
    String? hostTheme,
    String? workspaceUri,
  }) async {
    final container = ref.container;
    final activeHost = container.read(hostsProvider).active;
    if (activeHost.isLocal) {
      final rt = container.read(localRuntimeProvider);
      var rtStatus = rt.status;
      if ((!rtStatus.isHubRunning || rtStatus.hubPort == null) && !rt.hydrated) {
        try {
          rtStatus = await container.read(runtimeChannelProvider).getStatus();
        } catch (_) {}
      }
      final hubState = container.read(hubProvider);
      final running = hubState.isRunning || rtStatus.isHubRunning;
      final port = rtStatus.hubPort ?? hubState.localPort;
      if (!running || port == null) return null;

      final minted = await container
          .read(runtimeChannelProvider)
          .mintHubUrl(
            route: route,
            hostTheme: hostTheme,
            workspaceUri: workspaceUri,
          );
      if (minted != null && minted.isNotEmpty) {
        return normalizeHubUrlToLocalhost(minted);
      }
      final fallbackUrl = rtStatus.hubUrl ?? hubState.url;
      final existingTok =
          fallbackUrl != null ? extractHubBootstrapToken(fallbackUrl) : null;
      return buildHubTargetUrl(
        port: port,
        route: route,
        hostTheme: hostTheme,
        workspaceUri: workspaceUri,
        bootstrapToken: existingTok,
      );
    }

    final cur = container.read(hubProvider);
    if (!cur.isRunning || cur.localPort == null) return null;
    final port = cur.localPort!;

    // SSH mode: try minting a fresh token over remote loopback, else consume initial token once.
    String? freshToken;
    final remotePort = cur.remotePort;
    final conn = container.read(activeConnectionProvider).value;
    final ssh = conn?.sshConnection;
    if (remotePort != null && ssh != null) {
      try {
        final out = await ssh.mintRemoteHubBootstrapToken(remotePort: remotePort);
        freshToken = extractMintedHubToken('${out.stdout}\n${out.stderr}');
      } catch (_) {}
    }
    if (freshToken == null &&
        _sshInitialToken != null &&
        !_sshInitialTokenConsumed) {
      _sshInitialTokenConsumed = true;
      freshToken = _sshInitialToken;
    }
    return buildHubTargetUrl(
      port: port,
      route: route,
      hostTheme: hostTheme,
      workspaceUri: workspaceUri,
      bootstrapToken: freshToken,
    );
  }

  /// Marks that the native client mutated a local conversation (prompt sent,
  /// session created/deleted) so the next reopen of an already-running local
  /// `agy --hub` restarts cleanly and loads the latest turns from disk.
  void markLocalNativeConversationMutated() {
    ref.container.read(localNativeConversationSeqProvider.notifier).bump();
  }

  /// Prepares a Chrome Custom Tabs / external browser URL with a guaranteed fresh
  /// `#t=` bootstrap token on local hosts.
  ///
  /// Chrome Custom Tabs uses a separate cookie jar from Android WebView. When
  /// `/auth/mint` has no daemon discovery file (e.g. `agy 1.6.1` under Appine)
  /// and the single-use stdout `#t=` token was already consumed, OR when the
  /// native client mutated local conversations after Hub booted, this method
  /// transparently restarts the local Hub once and mints the brand-new `#t=`
  /// token without ever reusing a stale/disposed `Notifier` reference.
  Future<HubEntryUrlResult> resolveFreshBrowserUrl({
    String? route,
    String? hostTheme,
    String? workspaceUri,
    String? workingDir,
    void Function()? onRestarting,
  }) async {
    final container = ref.container;
    final isLocalBefore = container.read(hostsProvider).active.isLocal;
    final tracker = container.read(_hubSessionTrackerProvider);
    final wasLocalRunning =
        isLocalBefore &&
        container.read(localRuntimeProvider).status.hubPhase == HubPhase.running;

    final started = await container
        .read(hubProvider.notifier)
        .ensureStarted(workingDir: workingDir);
    if (!started.ok) {
      return HubEntryUrlResult(error: started.error ?? tr('启动本地官方网页版失败', 'Failed to start the local official web app'));
    }

    var port = started.port ?? container.read(hubProvider).localPort;
    var url = await container.read(hubProvider.notifier).resolveOpenUrl(
          route: route,
          hostTheme: hostTheme,
          workspaceUri: workspaceUri,
        ) ??
        started.url;
    final isLocal = container.read(hostsProvider).active.isLocal;
    var hasTok = extractHubBootstrapToken(url ?? '') != null;
    var restarted = false;

    final currentConvSeq = container.read(localNativeConversationSeqProvider);
    final needsConversationSync =
        isLocal &&
        wasLocalRunning &&
        currentConvSeq != tracker.hubSyncedConversationSeq;

    if (isLocal && (needsConversationSync || !hasTok)) {
      onRestarting?.call();
      final restartRes = await container
          .read(hubProvider.notifier)
          .restart(workingDir: workingDir);
      if (!restartRes.ok) {
        return HubEntryUrlResult(
          error: restartRes.error ?? tr('重启本地 Hub 失败', 'Failed to restart the local Hub'),
          restarted: true,
        );
      }
      restarted = true;
      port = restartRes.port ?? container.read(hubProvider).localPort;
      url = await container.read(hubProvider.notifier).resolveOpenUrl(
            route: route,
            hostTheme: hostTheme,
            workspaceUri: workspaceUri,
          );
      hasTok = extractHubBootstrapToken(url ?? '') != null;
      if (!hasTok) {
        // Brief retry in case `agy --hub` flushed `#t=` right after port readiness.
        await Future<void>.delayed(const Duration(milliseconds: 350));
        final retryUrl = await container.read(hubProvider.notifier).resolveOpenUrl(
              route: route,
              hostTheme: hostTheme,
              workspaceUri: workspaceUri,
            );
        if (retryUrl != null && retryUrl.isNotEmpty) {
          url = retryUrl;
          hasTok = extractHubBootstrapToken(url) != null;
        }
      }
      url ??= restartRes.url;
    }

    if (url == null || url.isEmpty) {
      return HubEntryUrlResult(
        error: tr('未能获取本地官方网页版入口地址', 'Could not get the local official web app URL'),
        restarted: restarted,
      );
    }

    if (isLocal && (hasTok || restarted)) {
      tracker.lastLocalConsumer = HubAuthConsumer.externalBrowser;
    }

    return HubEntryUrlResult(
      url: url,
      port: port,
      restarted: restarted,
      hasBootstrapToken: hasTok,
    );
  }

  /// Prepares an entry URL for the embedded [HubWebViewPage].
  ///
  /// Reuses WebView's existing CSRF cookie without restarting when WebView
  /// already authenticated against the running local Hub process and no native
  /// conversations changed since Hub booted, but automatically restarts local
  /// Hub once if native conversations were mutated (so Hub reloads fresh turns
  /// from disk) or if Chrome Custom Tabs consumed the single-use `#t=` token.
  Future<HubEntryUrlResult> resolveFreshWebViewUrl({
    String? route,
    String? hostTheme,
    String? workspaceUri,
    String? workingDir,
    bool forceTokenRestart = false,
    void Function()? onRestarting,
  }) async {
    final container = ref.container;
    final isLocalBefore = container.read(hostsProvider).active.isLocal;
    final tracker = container.read(_hubSessionTrackerProvider);
    final wasLocalRunning =
        isLocalBefore &&
        container.read(localRuntimeProvider).status.hubPhase == HubPhase.running;

    final started = await container
        .read(hubProvider.notifier)
        .ensureStarted(workingDir: workingDir);
    if (!started.ok) {
      return HubEntryUrlResult(error: started.error ?? tr('启动本地官方网页版失败', 'Failed to start the local official web app'));
    }

    var port = started.port ?? container.read(hubProvider).localPort;
    var url = await container.read(hubProvider.notifier).resolveOpenUrl(
          route: route,
          hostTheme: hostTheme,
          workspaceUri: workspaceUri,
        ) ??
        started.url;
    final isLocal = container.read(hostsProvider).active.isLocal;
    var hasTok = extractHubBootstrapToken(url ?? '') != null;
    var restarted = false;

    final currentConvSeq = container.read(localNativeConversationSeqProvider);
    final needsConversationSync =
        isLocal &&
        wasLocalRunning &&
        currentConvSeq != tracker.hubSyncedConversationSeq;

    if (isLocal &&
        (needsConversationSync ||
            (!hasTok &&
                (forceTokenRestart ||
                    tracker.lastLocalConsumer ==
                        HubAuthConsumer.externalBrowser)))) {
      onRestarting?.call();
      final restartRes = await container
          .read(hubProvider.notifier)
          .restart(workingDir: workingDir);
      if (!restartRes.ok) {
        return HubEntryUrlResult(
          error: restartRes.error ?? tr('重启本地 Hub 失败', 'Failed to restart the local Hub'),
          restarted: true,
        );
      }
      restarted = true;
      port = restartRes.port ?? container.read(hubProvider).localPort;
      url = await container.read(hubProvider.notifier).resolveOpenUrl(
            route: route,
            hostTheme: hostTheme,
            workspaceUri: workspaceUri,
          );
      hasTok = extractHubBootstrapToken(url ?? '') != null;
      if (!hasTok) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        final retryUrl = await container.read(hubProvider.notifier).resolveOpenUrl(
              route: route,
              hostTheme: hostTheme,
              workspaceUri: workspaceUri,
            );
        if (retryUrl != null && retryUrl.isNotEmpty) {
          url = retryUrl;
          hasTok = extractHubBootstrapToken(url) != null;
        }
      }
      url ??= restartRes.url;
    }

    if (url == null || url.isEmpty) {
      return HubEntryUrlResult(
        error: tr('未能获取本地官方网页版入口地址', 'Could not get the local official web app URL'),
        restarted: restarted,
      );
    }

    if (isLocal &&
        (hasTok || restarted || tracker.lastLocalConsumer == HubAuthConsumer.none)) {
      tracker.lastLocalConsumer = HubAuthConsumer.webView;
    }

    return HubEntryUrlResult(
      url: url,
      port: port,
      restarted: restarted,
      hasBootstrapToken: hasTok,
    );
  }

  Future<HubStartResult> _ensureLocalStarted({
    required ProviderContainer container,
    required int preferredPort,
    String? workingDir,
    required Duration timeout,
    bool forceStart = false,
  }) async {
    final tracker = container.read(_hubSessionTrackerProvider);
    final pendingStop = tracker.localStopFuture;
    if (pendingStop != null) {
      try {
        await pendingStop;
      } catch (_) {}
      if (!container.read(hostsProvider).active.isLocal) {
        return HubStartResult.fail(tr('已取消', 'Cancelled'));
      }
    }

    final rt = container.read(localRuntimeProvider);
    var status = rt.status;
    if (!rt.hydrated ||
        (!forceStart &&
            status.hubPhase == HubPhase.running &&
            status.hubPort != null)) {
      try {
        status = await container.read(runtimeChannelProvider).getStatus();
      } catch (_) {}
      if (!container.read(hostsProvider).active.isLocal) {
        return HubStartResult.fail(tr('已取消', 'Cancelled'));
      }
    }
    final hasInstalled =
        status.installedVersion != null ||
        switch (status.preferredBackend) {
          'appine' => status.appineInstalled,
          'proot' => status.prootInstalled,
          _ => status.nativeInstalled,
        };
    if (!hasInstalled) {
      final msg = tr('本机 Antigravity CLI 尚未安装，请先在「本机引擎」完成安装。', 'Local Antigravity CLI is not installed yet. Install it in "Local Engine" first.');
      if (ref.mounted) {
        state = state.copyWith(phase: HubPhase.error, error: msg);
      }
      return HubStartResult.fail(msg, needsEngineSetup: true);
    }

    if (!forceStart && status.hubPhase == HubPhase.running && status.hubPort != null) {
      final url = normalizeHubUrlToLocalhost(
        status.hubUrl ?? buildHubTargetUrl(port: status.hubPort!),
      );
      return HubStartResult.ok(port: status.hubPort!, url: url);
    }

    final startConvSeq = container.read(localNativeConversationSeqProvider);
    tracker.resetLocalConsumer();
    var sawNonRunning = !forceStart || status.hubPhase != HubPhase.running;
    final completer = Completer<HubStartResult>();
    void handleStatus(RuntimeStatus next) {
      if (completer.isCompleted) return;
      switch (next.hubPhase) {
        case HubPhase.running:
          if (!sawNonRunning) return;
          tracker.hubSyncedConversationSeq = startConvSeq;
          final p = next.hubPort ?? preferredPort;
          final u = normalizeHubUrlToLocalhost(
            next.hubUrl ?? buildHubTargetUrl(port: p),
          );
          completer.complete(HubStartResult.ok(port: p, url: u));
        case HubPhase.error:
          sawNonRunning = true;
          completer.complete(
            HubStartResult.fail(
              next.hubError ?? tr('启动本地官方网页版失败', 'Failed to start the local official web app'),
              needsEngineSetup: true,
            ),
          );
        case HubPhase.stopped:
        case HubPhase.starting:
          sawNonRunning = true;
          break;
      }
    }

    // Use ProviderContainer.listen (not `ref.listen`) because `HubController.build`
    // watches `hubPhase` and rebuilds on `stopped -> starting -> running`, which
    // would otherwise cancel a `ref.listen` subscription mid-boot and stall until timeout.
    final sub = container.listen<RuntimeStatus>(
      localRuntimeProvider.select((s) => s.status),
      (_, next) => handleStatus(next),
    );

    try {
      await container
          .read(runtimeChannelProvider)
          .startHub(port: preferredPort, workingDir: workingDir);
      // In case startHub transitioned synchronously before awaiting completer.
      handleStatus(container.read(localRuntimeProvider).status);
      return await completer.future.timeout(
        timeout,
        onTimeout: () {
          final latest = container.read(localRuntimeProvider).status;
          if (latest.hubPhase == HubPhase.running && latest.hubPort != null) {
            tracker.hubSyncedConversationSeq = startConvSeq;
            return HubStartResult.ok(
              port: latest.hubPort!,
              url: normalizeHubUrlToLocalhost(
                latest.hubUrl ?? buildHubTargetUrl(port: latest.hubPort!),
              ),
            );
          }
          return HubStartResult.fail(
            latest.hubError ??
                tr('等待本地 agy --hub 监听超时，请确认本机 agy CLI 已更新至 v1.6.0+ 并查看日志。', 'Timed out waiting for local agy --hub to listen. Make sure the local agy CLI is v1.6.0+ and check the logs.'),
          );
        },
      );
    } catch (e) {
      return HubStartResult.fail(tr('启动本地官方网页版失败：$e', 'Failed to start the local official web app: $e'));
    } finally {
      sub.close();
    }
  }

  Future<HubStartResult> _ensureSshStarted(
    HostRef activeHost, {
    required int preferredPort,
    String? workingDir,
    required Duration timeout,
  }) async {
    final existingTunnel = _sshTunnel;
    if (state.isRunning &&
        existingTunnel != null &&
        existingTunnel.isOpen &&
        state.localPort != null) {
      return HubStartResult.ok(
        port: state.localPort!,
        url: state.url ?? buildHubTargetUrl(port: state.localPort!),
      );
    }

    final conn = ref.read(activeConnectionProvider).value;
    final ssh = conn?.sshConnection;
    if (conn == null || conn.host != activeHost || ssh == null) {
      final msg = tr('SSH 主机尚未连接，请先等待远程连接就绪。', 'SSH host not connected yet. Wait for the remote connection to be ready.');
      state = state.copyWith(phase: HubPhase.error, error: msg);
      return HubStartResult.fail(msg);
    }

    final op = ++_sshOpSeq;
    state = state.copyWith(
      phase: HubPhase.starting,
      clearError: true,
      clearWarning: true,
      logs: [
        tr(
          '[ssh-hub] 正在远端启动 agy --hub 并建立本地端口转发…',
          '[ssh-hub] Starting agy --hub on remote host and setting up local port forwarding…',
        ),
      ],
    );

    try {
      final out = await ssh.startRemoteHub(
        preferredPort: preferredPort,
        workingDir: workingDir ?? conn.defaultCwd,
        timeout: timeout,
      );
      if (!ref.mounted || op != _sshOpSeq) {
        return HubStartResult.fail(tr('已取消', 'Cancelled'));
      }

      final combined = '${out.stdout}\n${out.stderr}';
      final redactedLogs = combined
          .split('\n')
          .map((l) => redactHubSecrets(l).trimRight())
          .where((l) => l.isNotEmpty)
          .take(40)
          .toList();

      final cliErr = detectHubCliError(combined);
      if (out.exitCode != 0) {
        final msg = cliErr ?? tr('远端启动 agy --hub 失败（exit ${out.exitCode}）。', 'Failed to start agy --hub on the remote host (exit ${out.exitCode}).');
        state = state.copyWith(
          phase: HubPhase.error,
          error: msg,
          logs: redactedLogs,
        );
        return HubStartResult.fail(msg);
      }

      final remotePort = extractRemoteHubPort(combined) ?? preferredPort;
      final prevTunnel = _sshTunnel;
      _sshTunnel = null;
      if (prevTunnel != null) await prevTunnel.close();

      final tunnel = await ssh.openLocalPortForward(remotePort);
      if (!ref.mounted || op != _sshOpSeq) {
        await tunnel.close();
        return HubStartResult.fail(tr('已取消', 'Cancelled'));
      }
      _sshTunnel = tunnel;

      final mintedTok = extractMintedHubToken(combined);
      final rawUrl = extractLocalHubUrl(combined);
      final urlTok = rawUrl != null ? extractHubBootstrapToken(rawUrl) : null;
      _sshInitialToken = mintedTok ?? urlTok;
      _sshInitialTokenConsumed = false;

      final forwardedUrl = buildHubTargetUrl(
        port: tunnel.localPort,
        bootstrapToken: _sshInitialToken,
      );

      final portMismatchWarn = tunnel.localPort != remotePort
          ? tr('本地端口 $remotePort 已被占用，当前改用 localhost:${tunnel.localPort} 转发；若远端网页鉴权出现 403，请先停止本机 Hub 后重试。', 'Local port $remotePort is in use; forwarding via localhost:${tunnel.localPort} instead. If the remote web app shows 403, stop the local Hub and retry.')
          : null;
      state = state.copyWith(
        phase: HubPhase.running,
        localPort: tunnel.localPort,
        remotePort: remotePort,
        url: forwardedUrl,
        clearError: true,
        warning: cliErr ?? portMismatchWarn,
        logs: [
          ...redactedLogs,
          tr(
            '[ssh-hub] 已转发 localhost:${tunnel.localPort} -> 远端 127.0.0.1:$remotePort',
            '[ssh-hub] Forwarded localhost:${tunnel.localPort} -> remote 127.0.0.1:$remotePort',
          ),
          if (portMismatchWarn != null) '[ssh-hub] $portMismatchWarn',
        ],
      );
      return HubStartResult.ok(port: tunnel.localPort, url: forwardedUrl);
    } catch (e) {
      if (!ref.mounted || op != _sshOpSeq) {
        return HubStartResult.fail(tr('已取消', 'Cancelled'));
      }
      final msg = tr('建立 SSH 本地网页转发失败：$e', 'Failed to set up SSH local web forwarding: $e');
      state = state.copyWith(phase: HubPhase.error, error: msg);
      return HubStartResult.fail(msg);
    }
  }

  /// Stops `agy --hub` on the active host and releases local memory / SSH port forwarder.
  Future<void> stop() async {
    final container = ref.container;
    final activeHost = container.read(hostsProvider).active;
    if (activeHost.isLocal) {
      final tracker = container.read(_hubSessionTrackerProvider);
      final inFlight = tracker.localStopFuture;
      if (inFlight != null) {
        await inFlight;
        return;
      }

      Future<void> runLocalStop() async {
        final initialPhase = container.read(localRuntimeProvider).status.hubPhase;
        final needsWait =
            initialPhase == HubPhase.running || initialPhase == HubPhase.starting;
        Completer<void>? stoppedCompleter;
        ProviderSubscription<HubPhase>? sub;
        if (needsWait) {
          stoppedCompleter = Completer<void>();
          sub = container.listen<HubPhase>(
            localRuntimeProvider.select((s) => s.status.hubPhase),
            (_, next) {
              if ((next == HubPhase.stopped || next == HubPhase.error) &&
                  !stoppedCompleter!.isCompleted) {
                stoppedCompleter.complete();
              }
            },
          );
        }
        try {
          await container.read(runtimeChannelProvider).stopHub();
          tracker.resetLocalConsumer();
          if (stoppedCompleter != null) {
            final currentPhase =
                container.read(localRuntimeProvider).status.hubPhase;
            if (currentPhase == HubPhase.running ||
                currentPhase == HubPhase.starting) {
              await stoppedCompleter.future.timeout(
                const Duration(seconds: 5),
                onTimeout: () {},
              );
            }
          }
        } finally {
          sub?.close();
        }
      }

      final op = runLocalStop();
      tracker.localStopFuture = op;
      try {
        await op;
      } finally {
        if (identical(tracker.localStopFuture, op)) {
          tracker.localStopFuture = null;
        }
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        phase: HubPhase.stopped,
        clearLocalPort: true,
        clearRemotePort: true,
        clearUrl: true,
        clearError: true,
        clearWarning: true,
      );
      return;
    }

    final op = ++_sshOpSeq;
    final tunnel = _sshTunnel;
    _sshTunnel = null;
    _sshInitialToken = null;
    _sshInitialTokenConsumed = false;
    if (tunnel != null) {
      await tunnel.close();
    }
    final conn = container.read(activeConnectionProvider).value;
    final ssh = conn?.sshConnection;
    if (conn != null && conn.host == activeHost && ssh != null) {
      try {
        await ssh.stopRemoteHub(timeout: const Duration(seconds: 12));
      } catch (_) {}
    }
    if (!ref.mounted || op != _sshOpSeq) return;
    state = state.copyWith(
      phase: HubPhase.stopped,
      clearLocalPort: true,
      clearRemotePort: true,
      clearUrl: true,
      clearError: true,
      clearWarning: true,
    );
  }

  Future<HubStartResult> restart({
    String? workingDir,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final container = ref.container;
    final isLocalHost = container.read(hostsProvider).active.isLocal;
    if (isLocalHost) {
      final initialPhase = container.read(localRuntimeProvider).status.hubPhase;
      final needsWaitForStop =
          initialPhase == HubPhase.running || initialPhase == HubPhase.starting;
      Completer<void>? stoppedCompleter;
      ProviderSubscription<HubPhase>? sub;
      if (needsWaitForStop) {
        stoppedCompleter = Completer<void>();
        sub = container.listen<HubPhase>(
          localRuntimeProvider.select((s) => s.status.hubPhase),
          (_, next) {
            if ((next == HubPhase.stopped || next == HubPhase.error) &&
                !stoppedCompleter!.isCompleted) {
              stoppedCompleter.complete();
            }
          },
        );
      }
      try {
        await container.read(runtimeChannelProvider).stopHub();
        container.read(_hubSessionTrackerProvider).resetLocalConsumer();
        if (stoppedCompleter != null) {
          final currentPhase =
              container.read(localRuntimeProvider).status.hubPhase;
          if (currentPhase == HubPhase.running ||
              currentPhase == HubPhase.starting) {
            await stoppedCompleter.future.timeout(
              const Duration(seconds: 5),
              onTimeout: () {},
            );
          }
        }
      } finally {
        sub?.close();
      }
      return container.read(hubProvider.notifier)._ensureLocalStarted(
        container: container,
        preferredPort: kDefaultHubPort,
        workingDir: workingDir,
        timeout: timeout,
        forceStart: true,
      );
    }

    await container.read(hubProvider.notifier).stop();
    return container.read(hubProvider.notifier).ensureStarted(
      workingDir: workingDir,
      timeout: timeout,
    );
  }

  /// Opens [url] in Chrome Custom Tabs (`external: false`) or external browser,
  /// marking sessions & plugin config for automatic refresh upon return.
  Future<bool> openInBrowser({
    required String url,
    bool external = false,
  }) async {
    final container = ref.container;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final launcher = container.read(webUrlLauncherProvider);
    final opened = await launcher(uri, external: external);
    if (opened) {
      container.read(_hubSessionTrackerProvider).pendingRefreshOnResume = true;
    }
    return opened;
  }

  /// Synchronizes local MCP/plugin configs from disk and reloads conversations
  /// after closing the embedded Hub WebView or returning from Chrome Custom Tabs.
  ///
  /// On local Android hosts where `agy acp` is running and no native chat turn
  /// is currently streaming, this restarts ONLY `agy acp` (leaving `agy --hub`,
  /// Remote Control, and `AgyService` untouched) so `agy acp`'s in-memory
  /// trajectory/summary cache and plugin/auth state reload fresh disk updates
  /// written by `agy --hub`.
  ///
  /// Deliberately avoids spawning an extra `agy plugin list --json` Appine/PRoot
  /// process on resume so it never contends with live `agy acp` + `agy --hub`
  /// processes for the Appine inode store or `~/.gemini/antigravity-cli`.
  Future<void> syncAfterWebExit() async {
    final container = ref.container;
    final isLocal = container.read(hostsProvider).active.isLocal;
    final rtStatus = container.read(localRuntimeProvider).status;
    final hasRunningNativeTurn =
        container.read(chatProvider).hasAnyRunningSession;
    final shouldRestartLocalAcp =
        isLocal && rtStatus.isRunning && !hasRunningNativeTurn;

    final futures = <Future<void>>[
      container.read(agyConfigProvider.notifier).refresh(),
    ];
    if (shouldRestartLocalAcp) {
      futures.add(_syncLocalAcpAfterHubExit(container));
    } else if (container.read(activeConnectionProvider).value != null) {
      futures.add(container.read(sessionsProvider.notifier).refresh());
    }
    await Future.wait(futures.map((f) => f.catchError((_) {})));
  }

  Future<void> _syncLocalAcpAfterHubExit(ProviderContainer container) async {
    final tracker = container.read(_hubSessionTrackerProvider);
    final inFlight = tracker.localAcpSyncFuture;
    if (inFlight != null) {
      await inFlight;
      return;
    }

    final op = container.read(runtimeChannelProvider).restartAcp();
    tracker.localAcpSyncFuture = op;
    try {
      await op;
    } finally {
      if (identical(tracker.localAcpSyncFuture, op)) {
        tracker.localAcpSyncFuture = null;
      }
    }
  }

  /// Called by `HomeShell` on `AppLifecycleState.resumed`.
  Future<void> onAppResumed() async {
    final container = ref.container;
    final tracker = container.read(_hubSessionTrackerProvider);
    if (!tracker.pendingRefreshOnResume) return;
    tracker.pendingRefreshOnResume = false;
    await container.read(hubProvider.notifier).syncAfterWebExit();
  }
}

final hubProvider = NotifierProvider<HubController, HubState>(
  HubController.new,
);
