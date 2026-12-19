import 'dart:async';

import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_models.dart';
import 'agy_config_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'plugin_marketplace_state.dart';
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
  r'("(?:csrfToken|bootstrapToken|x-codeium-csrf-token)"\s*:\s*")[^"]+(")',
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
    return '当前主机的 agy CLI 版本暂不支持 --hub 本地网页版，请升级至 v1.6.0+。';
  }
  if (lower.contains('address already in use') || lower.contains('eaddrinuse')) {
    return '本地 Hub 端口被占用，请重试自动分配空闲端口。';
  }
  if (lower.contains('not signed in') ||
      lower.contains('not logged into antigravity') ||
      lower.contains('no oauth token')) {
    return '尚未登录 Google 账号，请先完成 agy 登录。';
  }
  if (lower.contains('command not found') || lower.contains('no such file')) {
    return '未找到 agy 可执行文件，请检查主机安装路径。';
  }
  return null;
}

class HubState {
  const HubState({
    this.phase = HubPhase.stopped,
    this.localPort,
    this.remotePort,
    this.url,
    this.error,
    this.warning,
    this.logs = const [],
    this.isLocal = true,
    this.hostLabel = '本机引擎',
  });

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

class HubController extends Notifier<HubState> {
  SshLocalPortTunnel? _sshTunnel;
  String? _sshInitialToken;
  bool _sshInitialTokenConsumed = false;
  bool _pendingRefreshOnResume = false;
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
    final activeHost = ref.read(hostsProvider).active;
    if (activeHost.isLocal) {
      return _ensureLocalStarted(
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
  Future<String?> resolveOpenUrl({
    String? route,
    String? hostTheme,
    String? workspaceUri,
  }) async {
    final cur = state;
    if (cur.isLocal) {
      final rt = ref.read(localRuntimeProvider);
      var rtStatus = rt.status;
      if ((!rtStatus.isHubRunning || rtStatus.hubPort == null) && !rt.hydrated) {
        try {
          rtStatus = await ref.read(runtimeChannelProvider).getStatus();
        } catch (_) {}
        if (!ref.mounted) return null;
      }
      final running = cur.isRunning || rtStatus.isHubRunning;
      final port = rtStatus.hubPort ?? cur.localPort;
      if (!running || port == null) return null;

      final minted = await ref
          .read(runtimeChannelProvider)
          .mintHubUrl(
            route: route,
            hostTheme: hostTheme,
            workspaceUri: workspaceUri,
          );
      if (minted != null && minted.isNotEmpty) {
        return normalizeHubUrlToLocalhost(minted);
      }
      final fallbackUrl = rtStatus.hubUrl ?? cur.url;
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

    if (!cur.isRunning || cur.localPort == null) return null;
    final port = cur.localPort!;

    // SSH mode: try minting a fresh token over remote loopback, else consume initial token once.
    String? freshToken;
    final remotePort = cur.remotePort;
    final conn = ref.read(activeConnectionProvider).value;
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

  Future<HubStartResult> _ensureLocalStarted({
    required int preferredPort,
    String? workingDir,
    required Duration timeout,
  }) async {
    final rt = ref.read(localRuntimeProvider);
    var status = rt.status;
    if (!rt.hydrated) {
      try {
        status = await ref.read(runtimeChannelProvider).getStatus();
      } catch (_) {}
      if (!ref.mounted) return const HubStartResult.fail('已取消');
    }
    final hasInstalled =
        status.installedVersion != null ||
        switch (status.preferredBackend) {
          'appine' => status.appineInstalled,
          'proot' => status.prootInstalled,
          _ => status.nativeInstalled,
        };
    if (!hasInstalled) {
      const msg = '本机 Antigravity CLI 尚未安装，请先在「本机引擎」完成安装。';
      state = state.copyWith(phase: HubPhase.error, error: msg);
      return const HubStartResult.fail(msg, needsEngineSetup: true);
    }

    if (status.hubPhase == HubPhase.running && status.hubPort != null) {
      final url = normalizeHubUrlToLocalhost(
        status.hubUrl ?? buildHubTargetUrl(port: status.hubPort!),
      );
      return HubStartResult.ok(port: status.hubPort!, url: url);
    }

    final container = ref.container;
    final completer = Completer<HubStartResult>();
    void handleStatus(RuntimeStatus next) {
      if (completer.isCompleted) return;
      switch (next.hubPhase) {
        case HubPhase.running:
          final p = next.hubPort ?? preferredPort;
          final u = normalizeHubUrlToLocalhost(
            next.hubUrl ?? buildHubTargetUrl(port: p),
          );
          completer.complete(HubStartResult.ok(port: p, url: u));
        case HubPhase.error:
          completer.complete(
            HubStartResult.fail(
              next.hubError ?? '启动本地官方网页版失败',
              needsEngineSetup: true,
            ),
          );
        case HubPhase.stopped:
        case HubPhase.starting:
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
            return HubStartResult.ok(
              port: latest.hubPort!,
              url: normalizeHubUrlToLocalhost(
                latest.hubUrl ?? buildHubTargetUrl(port: latest.hubPort!),
              ),
            );
          }
          return HubStartResult.fail(
            latest.hubError ??
                '等待本地 agy --hub 监听超时，请确认本机 agy CLI 已更新至 v1.6.0+ 并查看日志。',
          );
        },
      );
    } catch (e) {
      return HubStartResult.fail('启动本地官方网页版失败：$e');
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
      const msg = 'SSH 主机尚未连接，请先等待远程连接就绪。';
      state = state.copyWith(phase: HubPhase.error, error: msg);
      return const HubStartResult.fail(msg);
    }

    final op = ++_sshOpSeq;
    state = state.copyWith(
      phase: HubPhase.starting,
      clearError: true,
      clearWarning: true,
      logs: const ['[ssh-hub] 正在远端启动 agy --hub 并建立本地端口转发…'],
    );

    try {
      final out = await ssh.startRemoteHub(
        preferredPort: preferredPort,
        workingDir: workingDir ?? conn.defaultCwd,
        timeout: timeout,
      );
      if (!ref.mounted || op != _sshOpSeq) {
        return const HubStartResult.fail('已取消');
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
        final msg = cliErr ?? '远端启动 agy --hub 失败（exit ${out.exitCode}）。';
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
        return const HubStartResult.fail('已取消');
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

      state = state.copyWith(
        phase: HubPhase.running,
        localPort: tunnel.localPort,
        remotePort: remotePort,
        url: forwardedUrl,
        clearError: true,
        warning: cliErr,
        logs: [
          ...redactedLogs,
          '[ssh-hub] 已转发 localhost:${tunnel.localPort} -> 远端 127.0.0.1:$remotePort',
        ],
      );
      return HubStartResult.ok(port: tunnel.localPort, url: forwardedUrl);
    } catch (e) {
      if (!ref.mounted || op != _sshOpSeq) {
        return const HubStartResult.fail('已取消');
      }
      final msg = '建立 SSH 本地网页转发失败：$e';
      state = state.copyWith(phase: HubPhase.error, error: msg);
      return HubStartResult.fail(msg);
    }
  }

  /// Stops `agy --hub` on the active host and releases local memory / SSH port forwarder.
  Future<void> stop() async {
    final activeHost = ref.read(hostsProvider).active;
    if (activeHost.isLocal) {
      await ref.read(runtimeChannelProvider).stopHub();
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
    final conn = ref.read(activeConnectionProvider).value;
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

  Future<HubStartResult> restart({String? workingDir}) async {
    final container = ref.container;
    final isLocalHost = container.read(hostsProvider).active.isLocal;
    Completer<void>? stoppedCompleter;
    ProviderSubscription<HubPhase>? sub;
    if (isLocalHost &&
        container.read(localRuntimeProvider).status.hubPhase == HubPhase.running) {
      stoppedCompleter = Completer<void>();
      sub = container.listen<HubPhase>(
        localRuntimeProvider.select((s) => s.status.hubPhase),
        (_, next) {
          if (next != HubPhase.running && !stoppedCompleter!.isCompleted) {
            stoppedCompleter.complete();
          }
        },
      );
    }
    try {
      await stop();
      if (stoppedCompleter != null &&
          container.read(localRuntimeProvider).status.hubPhase ==
              HubPhase.running) {
        await stoppedCompleter.future.timeout(
          const Duration(seconds: 4),
          onTimeout: () {},
        );
      }
    } finally {
      sub?.close();
    }
    return container.read(hubProvider.notifier).ensureStarted(
      workingDir: workingDir,
    );
  }

  /// Opens [url] in Chrome Custom Tabs (`external: false`) or external browser,
  /// marking sessions & plugin config for automatic refresh upon return.
  Future<bool> openInBrowser({
    required String url,
    bool external = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final launcher = ref.read(webUrlLauncherProvider);
    final opened = await launcher(uri, external: external);
    if (opened) {
      _pendingRefreshOnResume = true;
    }
    return opened;
  }

  /// Synchronizes sessions, local MCP/plugin configs, and installed CLI plugins
  /// after closing the embedded Hub WebView or returning from Chrome Custom Tabs.
  Future<void> syncAfterWebExit() async {
    if (!ref.mounted) return;
    final futures = <Future<void>>[
      ref.read(agyConfigProvider.notifier).refresh(),
      ref.read(pluginMarketplaceProvider.notifier).refreshInstalledFromCli(),
    ];
    if (ref.read(activeConnectionProvider).value != null) {
      futures.add(ref.read(sessionsProvider.notifier).refresh());
    }
    await Future.wait(futures.map((f) => f.catchError((_) {})));
  }

  /// Called by `HomeShell` on `AppLifecycleState.resumed`.
  Future<void> onAppResumed() async {
    if (!_pendingRefreshOnResume) return;
    _pendingRefreshOnResume = false;
    await syncAfterWebExit();
  }
}

final hubProvider = NotifierProvider<HubController, HubState>(
  HubController.new,
);
