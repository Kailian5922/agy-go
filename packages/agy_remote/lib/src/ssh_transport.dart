import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:acp_client/acp_client.dart';
import 'package:dartssh2/dartssh2.dart';

import 'host_config.dart';

/// Raised when an SSH host presents an unpinned or mismatched host key.
final class SshHostKeyException extends AcpTransportException {
  const SshHostKeyException({
    required this.host,
    required this.keyType,
    required this.fingerprint,
    required this.expectedFingerprint,
  }) : super(
         expectedFingerprint == null
             ? 'Unknown SSH host key for $host ($keyType $fingerprint)'
             : 'SSH host key mismatch for $host: got $fingerprint, expected $expectedFingerprint',
       );

  final String host;
  final String keyType;
  final String fingerprint;
  final String? expectedFingerprint;
}

/// Callback invoked when a host has no pinned fingerprint yet.
/// Return `true` to trust and proceed (caller should persist the fingerprint).
typedef UnknownHostKeyCallback =
    FutureOr<bool> Function(String keyType, String fingerprint);

/// Captured stdout, stderr, and exit code from a one-shot remote SSH command.
class SshCommandOutput {
  const SshCommandOutput({
    required this.stdout,
    required this.stderr,
    required this.exitCode,
  });

  final String stdout;
  final String stderr;
  final int exitCode;
}

/// Holds a live SSH connection and its `agy acp` stdio transport.
class SshAcpConnection {
  SshAcpConnection._({
    required this.sshClient,
    required this.execSession,
    required this.transport,
    required this.resolvedWorkingDirectory,
    required this.verifiedFingerprint,
    required this.agyCommand,
  });

  final SSHClient sshClient;
  final SSHSession execSession;
  final AcpTransport transport;
  final String resolvedWorkingDirectory;
  final String? verifiedFingerprint;
  final String agyCommand;

  /// Opens an interactive PTY shell over the same SSH connection (for embedded xterm).
  Future<SSHSession> openShell({int width = 80, int height = 24}) {
    return sshClient.shell(
      pty: SSHPtyConfig(width: width, height: height),
    );
  }

  /// Runs `agy -p /usage --output-format json` on the remote host to fetch 5h & weekly quota.
  Future<String> fetchQuotaJson({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final out = await fetchQuotaOutput(timeout: timeout);
    return out.stdout;
  }

  /// Runs `agy -p /usage --output-format json` and returns stdout, stderr, and exitCode.
  Future<SshCommandOutput> fetchQuotaOutput({
    Duration timeout = const Duration(seconds: 30),
  }) => _execBounded(buildRemoteQuotaCommand(agyCommand), timeout: timeout);

  /// Runs `agy remote-control <status|start|stop>` on the connected SSH host.
  ///
  /// For `start`, automatically falls back to a tracked `nohup agy remote-control serve`
  /// process when the remote Linux host lacks `systemd` / `launchd` (e.g. Docker/WSL).
  Future<SshCommandOutput> runRemoteControlCommand(
    String action, {
    Duration timeout = const Duration(seconds: 25),
  }) {
    final cmd = switch (action) {
      'start' => buildRemoteControlStartCommand(agyCommand),
      'stop' => buildRemoteControlStopCommand(agyCommand),
      'status' => buildRemoteControlStatusCommand(agyCommand),
      _ => throw ArgumentError.value(action, 'action', 'Expected start, stop, or status'),
    };
    return _execBounded(cmd, timeout: timeout);
  }

  /// Starts or reuses `agy --hub --hub-port <port>` on the remote SSH host and
  /// prints its bound remote port + fresh tokenized URL (when available).
  Future<SshCommandOutput> startRemoteHub({
    int preferredPort = 4400,
    String? workingDir,
    Duration timeout = const Duration(seconds: 25),
  }) => _execBounded(
    buildRemoteHubStartCommand(
      agyCommand,
      preferredPort: preferredPort,
      workingDir: workingDir,
    ),
    timeout: timeout,
  );

  /// Mints a fresh single-use `#t=<bootstrapToken>` from the remote host's running
  /// `agy --hub` discovery file + `/auth/mint` endpoint (over remote loopback).
  Future<SshCommandOutput> mintRemoteHubBootstrapToken({
    required int remotePort,
    Duration timeout = const Duration(seconds: 10),
  }) => _execBounded(
    buildRemoteHubMintCommand(remotePort),
    timeout: timeout,
  );

  /// Stops the tracked `agy --hub` process on the remote SSH host.
  Future<SshCommandOutput> stopRemoteHub({
    Duration timeout = const Duration(seconds: 15),
  }) => _execBounded(
    buildRemoteHubStopCommand(agyCommand),
    timeout: timeout,
  );

  /// Opens a local loopback TCP port forwarder (`127.0.0.1:<localPort>` ->
  /// remote `127.0.0.1:<remotePort>`) over this active SSH connection.
  ///
  /// When [preferSamePort] is `true` (default), attempts to bind the exact same
  /// local port as [remotePort] first so `agy --hub`'s strict `Origin` port check
  /// (`http://localhost:<remotePort>`) passes without `403 Forbidden Origin`,
  /// falling back automatically to an ephemeral port if already in use.
  Future<SshLocalPortTunnel> openLocalPortForward(
    int remotePort, {
    bool preferSamePort = true,
  }) => SshLocalPortTunnel.start(
    sshClient: sshClient,
    remotePort: remotePort,
    preferSamePort: preferSamePort,
  );

  /// Cleans the specified conversation IDs on the remote SSH host via `agy conversations clean -y`.
  Future<SshCommandOutput> cleanRemoteConversations(
    List<String> sessionIds, {
    Duration timeout = const Duration(seconds: 25),
  }) {
    final safe = sessionIds
        .map((id) => id.trim())
        .where((id) => RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(id))
        .toSet()
        .toList();
    if (safe.isEmpty) {
      return Future.value(
        const SshCommandOutput(stdout: '', stderr: '', exitCode: 0),
      );
    }
    return _execBounded(
      buildRemoteCleanConversationsCommand(agyCommand, safe),
      timeout: timeout,
    );
  }

  Future<SshCommandOutput> _execBounded(
    String cmd, {
    required Duration timeout,
  }) async {
    final session = await sshClient.execute(cmd).timeout(timeout);
    final outChunks = BytesBuilder(copy: false);
    final errChunks = BytesBuilder(copy: false);
    const maxOutBytes = 512 * 1024;
    const maxErrBytes = 64 * 1024;
    try {
      await Future.wait<void>([
        session.stdout.forEach((chunk) {
          if (outChunks.length < maxOutBytes) {
            final remaining = maxOutBytes - outChunks.length;
            outChunks.add(
              chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
            );
          }
        }),
        session.stderr.forEach((chunk) {
          if (errChunks.length < maxErrBytes) {
            final remaining = maxErrBytes - errChunks.length;
            errChunks.add(
              chunk.length <= remaining ? chunk : chunk.sublist(0, remaining),
            );
          }
        }),
        session.done,
      ]).timeout(timeout);
      return SshCommandOutput(
        stdout: utf8.decode(outChunks.takeBytes(), allowMalformed: true),
        stderr: utf8.decode(errChunks.takeBytes(), allowMalformed: true),
        exitCode: session.exitCode ?? 0,
      );
    } finally {
      session.close();
    }
  }

  Future<void> close() async {
    await transport.close();
  }

  /// Connects via SSH, verifies host key, resolves default cwd, and spawns `agy acp`.
  static Future<SshAcpConnection> connect({
    required SshHostConfig config,
    required SshHostSecrets secrets,
    UnknownHostKeyCallback? onUnknownHostKey,
    Duration timeout = const Duration(seconds: 15),
    String? agent,
  }) async {
    final SSHSocket socket;
    try {
      socket = await SSHSocket.connect(
        config.host,
        config.port,
        timeout: timeout,
      );
    } catch (e) {
      throw AcpTransportException(
        'SSH connection to ${config.host}:${config.port} failed',
        cause: e,
      );
    }

    String? observedFingerprint;
    SshHostKeyException? hostKeyError;

    List<SSHKeyPair>? identities;
    if (config.authMethod == SshAuthMethod.privateKey) {
      final pem = secrets.privateKeyPem?.trim() ?? '';
      if (pem.isEmpty) {
        socket.destroy();
        throw const AcpTransportException('SSH private key is not configured');
      }
      try {
        identities = SSHKeyPair.fromPem(pem, secrets.passphrase);
      } catch (e) {
        socket.destroy();
        throw AcpTransportException('Invalid SSH private key or passphrase', cause: e);
      }
    } else {
      if ((secrets.password ?? '').isEmpty) {
        socket.destroy();
        throw const AcpTransportException('SSH password is not configured');
      }
    }

    var passwordAttempts = 0;
    var awaitingUserTrust = false;
    final client = SSHClient(
      socket,
      username: config.username,
      identities: identities,
      onPasswordRequest: config.authMethod == SshAuthMethod.password
          ? () {
              if (passwordAttempts++ > 0) return null;
              return secrets.password;
            }
          : null,
      onVerifyHostKey: (String type, Uint8List fingerprintBytes) async {
        final fp = formatHostKeyFingerprint(type, fingerprintBytes);
        observedFingerprint = fp;
        final pinned = config.pinnedHostKeySha256;
        if (pinned != null && pinned.isNotEmpty) {
          // Accept either modern SHA256:<base64> or legacy hex-encoded SHA256 pin during migration.
          if (pinned == fp || pinned == _legacyHexFingerprint(type, fingerprintBytes)) {
            return true;
          }
          hostKeyError = SshHostKeyException(
            host: config.host,
            keyType: type,
            fingerprint: fp,
            expectedFingerprint: pinned,
          );
          return false;
        }
        if (onUnknownHostKey != null) {
          awaitingUserTrust = true;
          try {
            final allowed = await onUnknownHostKey(type, fp);
            if (!allowed) {
              hostKeyError = SshHostKeyException(
                host: config.host,
                keyType: type,
                fingerprint: fp,
                expectedFingerprint: null,
              );
            }
            return allowed;
          } finally {
            awaitingUserTrust = false;
          }
        }
        // Fail closed when neither pinned nor interactively confirmed.
        hostKeyError = SshHostKeyException(
          host: config.host,
          keyType: type,
          fingerprint: fp,
          expectedFingerprint: null,
        );
        return false;
      },
      keepAliveInterval: const Duration(seconds: 20),
    );

    try {
      // Allow extra time when waiting on interactive host-key confirmation.
      await client.authenticated.timeout(
        onUnknownHostKey != null ? const Duration(minutes: 2) : timeout,
      );
    } catch (e) {
      client.close();
      socket.destroy();
      if (hostKeyError != null) throw hostKeyError!;
      final reason = awaitingUserTrust
          ? 'Timed out waiting for SSH host key confirmation for ${config.authority}'
          : 'SSH authentication failed for ${config.authority}';
      throw AcpTransportException(reason, cause: e);
    }

    // Resolve remote home / working directory before spawning `agy acp`.
    var cwd = config.workingDirectory?.trim() ?? '';
    if (cwd.isEmpty || cwd == '~') {
      try {
        final rawHome = await client
            .run('printf %s "\$HOME"', stderr: false)
            .timeout(const Duration(seconds: 8));
        final resolved = utf8.decode(rawHome, allowMalformed: true).trim();
        cwd = resolved.isNotEmpty ? resolved : '/';
      } catch (_) {
        cwd = '/';
      }
    } else if (cwd.startsWith('~/')) {
      try {
        final rawHome = await client
            .run('printf %s "\$HOME"', stderr: false)
            .timeout(const Duration(seconds: 8));
        final resolved = utf8.decode(rawHome, allowMalformed: true).trim();
        if (resolved.isNotEmpty) {
          cwd = '$resolved/${cwd.substring(2)}';
        }
      } catch (_) {}
    }

    final command = buildRemoteAcpCommand(config.agyCommand, agent: agent);
    final SSHSession session;
    try {
      session = await client.execute(command).timeout(timeout);
    } catch (e) {
      client.close();
      socket.destroy();
      throw AcpTransportException(
        'Failed to launch remote "$command" on ${config.authority}',
        cause: e,
      );
    }

    unawaited(client.done.catchError((_) {}));

    final transport = LineStreamAcpTransport(
      kind: 'ssh',
      inputBytes: session.stdout,
      stderrBytes: session.stderr,
      writeBytes: (bytes) async {
        if (client.isClosed) {
          throw const AcpTransportException('SSH connection is closed');
        }
        session.stdin.add(
          bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
        );
      },
      onClose: () async {
        session.close();
        client.close();
        socket.destroy();
      },
    );

    return SshAcpConnection._(
      sshClient: client,
      execSession: session,
      transport: transport,
      resolvedWorkingDirectory: cwd,
      verifiedFingerprint: observedFingerprint,
      agyCommand: config.agyCommand,
    );
  }

  /// Formats an SSH host key fingerprint deterministically for pinning & human verification.
  ///
  /// Starting in `dartssh2` 2.18.0, `onVerifyHostKey` passes the UTF-8 ASCII bytes of
  /// OpenSSH's `SHA256:<base64>` fingerprint string; older versions pass raw digest bytes.
  static String formatHostKeyFingerprint(String type, Uint8List bytes) {
    if (bytes.length >= 7) {
      final decoded = utf8.decode(bytes, allowMalformed: true).trim();
      if (decoded.startsWith('SHA256:')) {
        return '$type:$decoded';
      }
    }
    return _legacyHexFingerprint(type, bytes);
  }

  static String _legacyHexFingerprint(String type, Uint8List bytes) {
    final hex = bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(':');
    return '$type:$hex';
  }

  static String _sanitizeAgyCommand(String agyCommand) {
    final cleaned = agyCommand.replaceAll(RegExp(r'[\x00\r\n]+'), '').trim();
    return cleaned.isEmpty ? 'agy' : cleaned;
  }

  static String _sanitizeAgentName(String? raw) {
    final cleaned = (raw ?? '').replaceAll(RegExp(r'[\x00\r\n]+'), '').trim();
    if (cleaned.isEmpty ||
        cleaned.toLowerCase() == 'default' ||
        cleaned.startsWith('-')) {
      return '';
    }
    if (!RegExp(r'^[A-Za-z0-9._:@/-]{1,128}$').hasMatch(cleaned)) {
      return '';
    }
    return cleaned;
  }

  /// Builds a POSIX-safe shell command that ensures `~/.local/bin` is on PATH and execs `agy acp`.
  static String buildRemoteAcpCommand(String agyCommand, {String? agent}) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    final safeAgent = _sanitizeAgentName(agent);
    final agentArgs = safeAgent.isNotEmpty
        ? " --agent '${safeAgent.replaceAll("'", "'\\''")}'"
        : '';
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'exec $quoted acp$agentArgs';
  }

  /// Builds a POSIX-safe command to fetch Antigravity 5h & weekly quota JSON on demand.
  static String buildRemoteQuotaCommand(String agyCommand) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'AGY_CLI_DISABLE_AUTO_UPDATE=true NO_BROWSER=1 $quoted -p /usage --output-format json </dev/null';
  }

  /// Builds a POSIX-safe command to start Antigravity Remote Control on an SSH host,
  /// falling back to a PID-tracked `nohup agy remote-control serve` when systemd/launchd is absent.
  static String buildRemoteControlStartCommand(String agyCommand) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'AGY_BIN=$quoted; '
        'PID_FILE="\$HOME/.gemini/antigravity-cli/.agy-go-rc.pid"; '
        'LOG_FILE="\$HOME/.gemini/antigravity-cli/.agy-go-rc.log"; '
        'if [ -f "\$PID_FILE" ]; then '
        'PID="\$(cat "\$PID_FILE" 2>/dev/null || true)"; '
        'if [ -n "\$PID" ] && kill -0 "\$PID" 2>/dev/null && ps -p "\$PID" -o args= 2>/dev/null | grep -q "remote-control"; then '
        'echo "AGY_GO_RC_FALLBACK_RUNNING pid=\$PID"; exit 0; '
        'fi; '
        'rm -f "\$PID_FILE"; '
        'fi; '
        'OUT="\$(AGY_CLI_DISABLE_AUTO_UPDATE=true NO_BROWSER=1 "\$AGY_BIN" remote-control start </dev/null 2>&1)"; '
        'RC=\$?; '
        'printf "%s\\n" "\$OUT"; '
        'if [ "\$RC" -eq 0 ]; then exit 0; fi; '
        'case "\$OUT" in '
        '*systemd*|*systemctl*|*dbus*|*D-Bus*|*launchd*|*launchctl*|*"service manager"*) '
        'mkdir -p "\$HOME/.gemini/antigravity-cli"; '
        ': > "\$LOG_FILE"; '
        'nohup env AGY_CLI_DISABLE_AUTO_UPDATE=true NO_BROWSER=1 "\$AGY_BIN" remote-control serve </dev/null >>"\$LOG_FILE" 2>&1 & '
        'PID=\$!; '
        'echo "\$PID" > "\$PID_FILE"; '
        'sleep 2; '
        'if kill -0 "\$PID" 2>/dev/null; then '
        'echo "AGY_GO_RC_FALLBACK_STARTED pid=\$PID"; '
        'cat "\$LOG_FILE" 2>/dev/null || true; '
        'exit 0; '
        'fi; '
        'rm -f "\$PID_FILE"; '
        'cat "\$LOG_FILE" 2>/dev/null || true; '
        'exit 1 ;; '
        '*) exit "\$RC" ;; '
        'esac';
  }

  /// Builds a POSIX-safe command to stop Antigravity Remote Control (both OS daemon and fallback PID).
  static String buildRemoteControlStopCommand(String agyCommand) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'AGY_BIN=$quoted; '
        'PID_FILE="\$HOME/.gemini/antigravity-cli/.agy-go-rc.pid"; '
        'if [ -f "\$PID_FILE" ]; then '
        'PID="\$(cat "\$PID_FILE" 2>/dev/null || true)"; '
        'if [ -n "\$PID" ] && kill -0 "\$PID" 2>/dev/null && ps -p "\$PID" -o args= 2>/dev/null | grep -q "remote-control"; then '
        'kill "\$PID" 2>/dev/null || true; '
        'fi; '
        'rm -f "\$PID_FILE"; '
        'fi; '
        'AGY_CLI_DISABLE_AUTO_UPDATE=true NO_BROWSER=1 "\$AGY_BIN" remote-control stop </dev/null 2>&1 || true';
  }

  /// Builds a POSIX-safe command to inspect Antigravity Remote Control status on an SSH host.
  static String buildRemoteControlStatusCommand(String agyCommand) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'AGY_BIN=$quoted; '
        'PID_FILE="\$HOME/.gemini/antigravity-cli/.agy-go-rc.pid"; '
        'if [ -f "\$PID_FILE" ]; then '
        'PID="\$(cat "\$PID_FILE" 2>/dev/null || true)"; '
        'if [ -n "\$PID" ] && kill -0 "\$PID" 2>/dev/null && ps -p "\$PID" -o args= 2>/dev/null | grep -q "remote-control"; then '
        'echo "AGY_GO_RC_FALLBACK_RUNNING pid=\$PID"; exit 0; '
        'fi; '
        'rm -f "\$PID_FILE"; '
        'fi; '
        'AGY_CLI_DISABLE_AUTO_UPDATE=true NO_BROWSER=1 "\$AGY_BIN" remote-control status </dev/null 2>&1';
  }

  /// Builds a POSIX-safe command to start or reuse `agy --hub` on an SSH host,
  /// probing a free remote loopback port starting from [preferredPort] and emitting
  /// `AGY_GO_HUB_PORT=<port>` + any bootstrap `#t=` URL.
  static String buildRemoteHubStartCommand(
    String agyCommand, {
    int preferredPort = 4400,
    String? workingDir,
  }) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    final safePort = (preferredPort >= 1024 && preferredPort <= 65500)
        ? preferredPort
        : 4400;
    final cleanCwd = workingDir
        ?.replaceAll(RegExp(r'[\x00\r\n]+'), '')
        .trim();
    final addDirExpr = (cleanCwd != null && cleanCwd.startsWith('/'))
        ? "--add-dir '${cleanCwd.replaceAll("'", "'\\''")}'"
        : '';
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'AGY_BIN=$quoted; '
        'STATE_DIR="\$HOME/.gemini/antigravity-cli"; '
        'mkdir -p "\$STATE_DIR"; '
        'PID_FILE="\$STATE_DIR/.agy-go-hub.pid"; '
        'PORT_FILE="\$STATE_DIR/.agy-go-hub.port"; '
        'LOG_FILE="\$STATE_DIR/.agy-go-hub.log"; '
        'if [ -f "\$PID_FILE" ] && [ -f "\$PORT_FILE" ]; then '
        'PID="\$(cat "\$PID_FILE" 2>/dev/null || true)"; '
        'PORT="\$(cat "\$PORT_FILE" 2>/dev/null || true)"; '
        'if [ -n "\$PID" ] && [ -n "\$PORT" ] && kill -0 "\$PID" 2>/dev/null && ps -p "\$PID" -o args= 2>/dev/null | grep -q -- "--hub"; then '
        'echo "AGY_GO_HUB_RUNNING port=\$PORT pid=\$PID"; '
        '${_mintShellSnippet("\$PORT")} '
        'cat "\$LOG_FILE" 2>/dev/null | tail -n 30 || true; '
        'exit 0; '
        'fi; '
        'rm -f "\$PID_FILE" "\$PORT_FILE"; '
        'fi; '
        'PORT=$safePort; '
        'if command -v python3 >/dev/null 2>&1; then '
        'PORT="\$(python3 -c "import socket; s=socket.socket(); '
        'p=$safePort; '
        'res=None\n'
        'for cand in [p, 0]:\n'
        ' try:\n'
        '  t=socket.socket(); t.bind((\'127.0.0.1\', cand)); res=t.getsockname()[1]; t.close(); break\n'
        ' except OSError:\n'
        '  pass\n'
        'print(res or p)" 2>/dev/null || echo $safePort)"; '
        'fi; '
        ': > "\$LOG_FILE"; '
        'unset GODEBUG; '
        'nohup env AGY_CLI_DISABLE_AUTO_UPDATE=true AGY_ENABLE_HUB=1 NO_BROWSER=1 "\$AGY_BIN" --hub --hub-port "\$PORT" $addDirExpr </dev/null >>"\$LOG_FILE" 2>&1 & '
        'PID=\$!; '
        'echo "\$PID" > "\$PID_FILE"; '
        'echo "\$PORT" > "\$PORT_FILE"; '
        'i=0; '
        'while [ "\$i" -lt 24 ]; do '
        'if ! kill -0 "\$PID" 2>/dev/null; then '
        'rm -f "\$PID_FILE" "\$PORT_FILE"; '
        'cat "\$LOG_FILE" 2>/dev/null || true; '
        'exit 1; '
        'fi; '
        'if grep -Eq "http://(127\\.0\\.0\\.1|localhost):[0-9]+" "\$LOG_FILE" 2>/dev/null; then break; fi; '
        'if [ -f "\$STATE_DIR/daemon/hub_\$PORT.json" ] || [ -f "\$HOME/.gemini/antigravity/daemon/hub_\$PORT.json" ]; then break; fi; '
        'sleep 0.25; i=\$((i+1)); '
        'done; '
        'echo "AGY_GO_HUB_STARTED port=\$PORT pid=\$PID"; '
        '${_mintShellSnippet("\$PORT")} '
        'cat "\$LOG_FILE" 2>/dev/null | tail -n 40 || true';
  }

  /// Builds a POSIX-safe command to mint a fresh single-use bootstrap token on the
  /// remote SSH host over its own loopback interface (`POST /auth/mint`).
  static String buildRemoteHubMintCommand(int remotePort) {
    final safePort = remotePort.clamp(1024, 65535);
    return _mintShellSnippet('$safePort');
  }

  static String _mintShellSnippet(String portExpr) {
    return 'for DISC in "\$HOME/.gemini/antigravity-cli/daemon/hub_$portExpr.json" "\$HOME/.gemini/antigravity/daemon/hub_$portExpr.json" "\$HOME/.gemini/antigravity-cli/daemon"/ls_*.json "\$HOME/.gemini/antigravity/daemon"/ls_*.json; do '
        'if [ -f "\$DISC" ] && command -v curl >/dev/null 2>&1; then '
        'CSRF="\$(sed -n \'s/.*"csrfToken"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p\' "\$DISC" 2>/dev/null | head -n 1)"; '
        'if [ -n "\$CSRF" ]; then '
        'MINT="\$(curl -fsS --noproxy \'*\' --max-time 2 -X POST -H "x-codeium-csrf-token: \$CSRF" -H "Content-Length: 0" "http://127.0.0.1:$portExpr/auth/mint" 2>/dev/null || true)"; '
        'TOK="\$(printf "%s" "\$MINT" | sed -n \'s/.*"bootstrapToken"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p\' | head -n 1)"; '
        'if [ -n "\$TOK" ]; then echo "AGY_GO_HUB_MINT_TOKEN=\$TOK"; break; fi; '
        'fi; '
        'fi; '
        'done;';
  }

  /// Builds a POSIX-safe command to stop the tracked remote `agy --hub` daemon.
  static String buildRemoteHubStopCommand(String agyCommand) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    return 'AGY_BIN=$quoted; '
        'STATE_DIR="\$HOME/.gemini/antigravity-cli"; '
        'PID_FILE="\$STATE_DIR/.agy-go-hub.pid"; '
        'PORT_FILE="\$STATE_DIR/.agy-go-hub.port"; '
        'if [ -f "\$PID_FILE" ]; then '
        'PID="\$(cat "\$PID_FILE" 2>/dev/null || true)"; '
        'if [ -n "\$PID" ] && kill -0 "\$PID" 2>/dev/null && ps -p "\$PID" -o args= 2>/dev/null | grep -q -- "--hub"; then '
        'kill "\$PID" 2>/dev/null || true; '
        'fi; '
        'rm -f "\$PID_FILE" "\$PORT_FILE"; '
        'fi; '
        'true';
  }

  /// Builds a POSIX-safe command to delete conversation IDs on an SSH host via `agy conversations clean -y`.
  static String buildRemoteCleanConversationsCommand(
    String agyCommand,
    List<String> safeSessionIds,
  ) {
    final trimmed = _sanitizeAgyCommand(agyCommand);
    final quoted = "'${trimmed.replaceAll("'", "'\\''")}'";
    final args = safeSessionIds
        .map((id) => "'${id.replaceAll("'", "'\\''")}'")
        .join(' ');
    return 'export PATH="\$HOME/.local/bin:\$HOME/.gemini/antigravity-cli/bin:/usr/local/bin:\$PATH"; '
        'AGY_CLI_DISABLE_AUTO_UPDATE=true NO_BROWSER=1 $quoted conversations clean -y $args </dev/null 2>&1';
  }
}

/// Active local TCP loopback port forwarder (`127.0.0.1:<localPort>` -> remote
/// `127.0.0.1:<remotePort>`) multiplexed over an existing [SSHClient].
class SshLocalPortTunnel {
  SshLocalPortTunnel._({
    required ServerSocket server,
    required this.remotePort,
  }) : _server = server,
       localPort = server.port;

  final ServerSocket _server;
  final int localPort;
  final int remotePort;
  final Set<Socket> _sockets = {};
  final Set<SSHForwardChannel> _channels = {};
  bool _closed = false;

  bool get isOpen => !_closed;

  static Future<ServerSocket> bindLoopbackSocket({
    required int remotePort,
    int localBindPort = 0,
    bool preferSamePort = false,
  }) async {
    if (localBindPort > 0) {
      return ServerSocket.bind(InternetAddress.loopbackIPv4, localBindPort);
    }
    if (preferSamePort && remotePort >= 1024 && remotePort <= 65535) {
      try {
        return await ServerSocket.bind(InternetAddress.loopbackIPv4, remotePort);
      } on SocketException {
        // Preferred local port is occupied (e.g. local Hub is running); fall back to ephemeral.
      }
    }
    return ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  }

  static Future<SshLocalPortTunnel> start({
    required SSHClient sshClient,
    required int remotePort,
    int localBindPort = 0,
    bool preferSamePort = false,
  }) async {
    final server = await bindLoopbackSocket(
      remotePort: remotePort,
      localBindPort: localBindPort,
      preferSamePort: preferSamePort,
    );
    final tunnel = SshLocalPortTunnel._(server: server, remotePort: remotePort);
    server.listen(
      (socket) => unawaited(tunnel._handleClient(sshClient, socket)),
      onError: (_) {},
      onDone: () {
        tunnel._closed = true;
      },
    );
    return tunnel;
  }

  Future<void> _handleClient(SSHClient sshClient, Socket socket) async {
    if (_closed) {
      socket.destroy();
      return;
    }
    _sockets.add(socket);
    SSHForwardChannel? channel;
    try {
      channel = await sshClient.forwardLocal('127.0.0.1', remotePort);
      if (_closed) {
        channel.close();
        socket.destroy();
        return;
      }
      _channels.add(channel);

      final done = Completer<void>();
      void finish() {
        if (!done.isCompleted) done.complete();
      }

      final sockSub = socket.listen(
        (data) {
          if (!_closed) {
            channel?.sink.add(data);
          }
        },
        onError: (_) => finish(),
        onDone: () {
          try {
            channel?.sink.close();
          } catch (_) {}
          finish();
        },
        cancelOnError: true,
      );

      final chanSub = channel.stream.listen(
        (data) {
          if (!_closed) {
            socket.add(data);
          }
        },
        onError: (_) => finish(),
        onDone: () {
          try {
            socket.close();
          } catch (_) {}
          finish();
        },
        cancelOnError: true,
      );

      await done.future;
      await Future.wait([
        sockSub.cancel(),
        chanSub.cancel(),
      ]);
    } catch (_) {
      // Connection dropped or SSH tunnel closed.
    } finally {
      _sockets.remove(socket);
      if (channel != null) {
        _channels.remove(channel);
        try {
          channel.close();
        } catch (_) {}
      }
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final ch in _channels.toList()) {
      try {
        ch.close();
      } catch (_) {}
    }
    _channels.clear();
    for (final s in _sockets.toList()) {
      try {
        s.destroy();
      } catch (_) {}
    }
    _sockets.clear();
    try {
      await _server.close();
    } catch (_) {}
  }
}
