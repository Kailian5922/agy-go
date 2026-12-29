import 'dart:async';

import 'package:acp_client/acp_client.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_strings.dart';
import 'hosts_state.dart';
import 'runtime_state.dart';
import 'settings_state.dart';

/// Unified active connection to either the on-device Android runtime or a remote SSH host.
class HostConnection {
  const HostConnection({
    required this.host,
    required this.label,
    required this.client,
    required this.initResult,
    required this.defaultCwd,
    this.sshConnection,
  });

  final HostRef host;
  final String label;
  final AcpClient client;
  final AcpInitializeResult initResult;
  final String defaultCwd;

  /// Non-null only for SSH hosts; lets the Terminal screen reuse the live SSH link.
  final SshAcpConnection? sshConnection;

  bool get isLocal => host.isLocal;

  Future<void> close() async {
    await client.close();
    await sshConnection?.close();
  }
}

/// Selects the matching API-key ACP `authMethods` ID (preferring `gemini-api-key`)
/// advertised by `agy acp` during `initialize()`, or `null` if none is advertised.
String? selectApiKeyAuthMethodId(List<AcpAuthMethod> methods) {
  for (final m in methods) {
    if (m.id.trim().toLowerCase() == 'gemini-api-key') return m.id;
  }
  for (final m in methods) {
    final id = m.id.trim().toLowerCase();
    if (id.contains('api-key') || id.contains('api_key') || id == 'gemini') {
      return m.id;
    }
  }
  return null;
}

class ActiveConnectionController extends AsyncNotifier<HostConnection?> {
  int _localAutoReconnectAttempts = 0;
  int? _lastLocalPort;

  @override
  Future<HostConnection?> build() async {
    // Watch ONLY the active host's connection-defining fields so editing
    // unrelated SSH hosts or pinning the first-connect host key never tears
    // down the live ACP connection.
    final activeSelection = ref.watch(
      hostsProvider.select((h) {
        final active = h.active;
        final ssh = active.isLocal ? null : h.sshById(active.id);
        return (
          loaded: h.loaded,
          active: active,
          sshSignature: ssh == null
              ? null
              : (
                  ssh.id,
                  ssh.host,
                  ssh.port,
                  ssh.username,
                  ssh.authMethod,
                  ssh.workingDirectory,
                  ssh.agyCommand,
                ),
        );
      }),
    );
    if (!activeSelection.loaded) return null;
    final activeHost = activeSelection.active;

    if (activeHost.isLocal) {
      return _connectLocal();
    }
    final sshConfig = ref.read(hostsProvider).sshById(activeHost.id);
    if (sshConfig == null) return null;
    return _connectSsh(sshConfig);
  }

  Future<HostConnection?> _connectLocal() async {
    final buildRef = ref;
    final endpoint = buildRef.watch(
      localRuntimeProvider.select((s) {
        final st = s.status;
        return st.isRunning
            ? (st.port, st.token, st.workspacePath)
            : (null, null, null);
      }),
    );
    final (port, token, workspacePath) = endpoint;
    if (port == null || token == null) {
      _localAutoReconnectAttempts = 0;
      _lastLocalPort = null;
      return null;
    }
    if (_lastLocalPort != port) {
      _lastLocalPort = port;
      _localAutoReconnectAttempts = 0;
    }

    var cancelled = false;
    buildRef.onDispose(() {
      cancelled = true;
    });

    final transport = await LoopbackAcpTransport.connect(
      port: port,
      token: token,
    );
    if (cancelled) {
      await transport.close();
      return null;
    }
    final client = AcpClient(transport);
    try {
      final init = await client.initialize();
      if (cancelled) {
        await client.close();
        return null;
      }
      // Explicitly send ACP `authenticate({ methodId: 'gemini-api-key' })` when in
      // API-key mode (adapted from DSH Go's agy ACP adapter) so agy acp binds the
      // injected GEMINI_API_KEY deterministically before session/new or session/load.
      final settings = buildRef.read(settingsProvider);
      if (settings.authMode == LocalAuthMode.geminiApiKey &&
          settings.hasApiKey) {
        final authMethodId = selectApiKeyAuthMethodId(init.authMethods);
        if (authMethodId != null) {
          try {
            await client.authenticate(
              authMethodId,
              timeout: const Duration(seconds: 15),
            );
          } catch (_) {
            // Older or custom agy builds may already accept GEMINI_API_KEY via env
            // or not implement explicit `authenticate`; keep connecting gracefully.
          }
          if (cancelled) {
            await client.close();
            return null;
          }
        }
      }
      _localAutoReconnectAttempts = 0;
      final conn = HostConnection(
        host: const HostRef.local(),
        label: tr('本机引擎', 'Local Engine'),
        client: client,
        initResult: init,
        defaultCwd: workspacePath ?? '/data/local/tmp',
      );
      buildRef.onDispose(() {
        unawaited(conn.close());
      });
      unawaited(
        client.done.then((_) async {
          if (cancelled || !buildRef.mounted) return;
          if (!identical(state.value, conn)) return;
          // If the local `agy acp` process is still alive (e.g. Android briefly froze the
          // loopback socket while backgrounded over another app), transparently reattach
          // before surfacing a disconnect error to the UI.
          final runtimeStatus = buildRef.read(localRuntimeProvider).status;
          if (runtimeStatus.isRunning &&
              runtimeStatus.port == port &&
              _localAutoReconnectAttempts < 6) {
            final attempt = ++_localAutoReconnectAttempts;
            const delaysMs = [300, 600, 1200, 2000, 3000, 4000];
            final delayMs = delaysMs[(attempt - 1).clamp(0, delaysMs.length - 1)];
            await Future<void>.delayed(Duration(milliseconds: delayMs));
            if (cancelled || !buildRef.mounted) return;
            if (identical(state.value, conn) &&
                buildRef.read(localRuntimeProvider).status.isRunning) {
              unawaited(conn.close());
              buildRef.invalidateSelf();
              return;
            }
          }
          if (cancelled || !buildRef.mounted) return;
          if (identical(state.value, conn)) {
            unawaited(conn.close());
            state = AsyncError(
              AcpTransportException(
                tr('与本机引擎的连接已断开', 'Disconnected from Local Engine'),
              ),
              StackTrace.current,
            );
          }
        }),
      );
      return conn;
    } catch (e) {
      await client.close();
      rethrow;
    }
  }

  Future<HostConnection?> _connectSsh(SshHostConfig config) async {
    final buildRef = ref;
    final activeMainAgent = buildRef.watch(
      settingsProvider.select((s) => s.activeMainAgent),
    );
    var cancelled = false;
    buildRef.onDispose(() {
      cancelled = true;
    });

    final hostsCtrl = buildRef.read(hostsProvider.notifier);
    final secrets = await hostsCtrl.loadSecrets(config.id);
    if (cancelled) return null;

    final ssh = await SshAcpConnection.connect(
      config: config,
      secrets: secrets,
      agent: activeMainAgent.isNotEmpty ? activeMainAgent : null,
      // On first connect without a pinned key, pin the observed key automatically on explicit connect.
      onUnknownHostKey: (type, fingerprint) async {
        await hostsCtrl.pinHostKey(config.id, fingerprint);
        return true;
      },
    );
    if (cancelled) {
      await ssh.close();
      return null;
    }
    final client = AcpClient(ssh.transport);
    try {
      final init = await client.initialize();
      if (cancelled) {
        await client.close();
        await ssh.close();
        return null;
      }
      final conn = HostConnection(
        host: HostRef.ssh(config.id),
        label: '${config.name} · SSH',
        client: client,
        initResult: init,
        defaultCwd: ssh.resolvedWorkingDirectory,
        sshConnection: ssh,
      );
      buildRef.onDispose(() {
        unawaited(conn.close());
      });
      unawaited(
        client.done.then((_) {
          if (cancelled || !buildRef.mounted) return;
          if (identical(state.value, conn)) {
            unawaited(conn.close());
            state = AsyncError(
              AcpTransportException(
                tr('与 ${config.name} 的 SSH 连接已断开', 'SSH connection to ${config.name} closed'),
              ),
              StackTrace.current,
            );
          }
        }),
      );
      return conn;
    } catch (e) {
      await client.close();
      await ssh.close();
      rethrow;
    }
  }

  /// Verifies a newly built candidate connection BEFORE tearing down the live
  /// connection. If authentication or `initialize()` fails, the existing active
  /// connection stays alive and untouched (returning `false`).
  Future<bool> verifyAndHotSwap(
    Future<HostConnection?> Function() buildCandidate,
  ) async {
    final previous = state.value;
    HostConnection? candidate;
    try {
      candidate = await buildCandidate();
      if (candidate == null) return false;
      if (!ref.mounted) {
        unawaited(candidate.close());
        return false;
      }
      state = AsyncData(candidate);
      if (previous != null && !identical(previous, candidate)) {
        unawaited(previous.close());
      }
      return true;
    } catch (_) {
      if (candidate != null && !identical(candidate, previous)) {
        unawaited(candidate.close());
      }
      return false;
    }
  }

  void reconnect() {
    ref.invalidateSelf();
  }
}

final activeConnectionProvider =
    AsyncNotifierProvider<ActiveConnectionController, HostConnection?>(
      ActiveConnectionController.new,
    );
