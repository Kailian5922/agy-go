import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:acp_client/acp_client.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:test/test.dart';

void main() {
  group('LoopbackAcpTransport', () {
    test('authenticates with session token and exchanges ACP JSON-RPC frames', () async {
      const expectedToken = 'test-secret-token-123';
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      unawaited(
        server.first.then((socket) {
          var authed = false;
          socket
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen((line) {
                final msg = jsonDecode(line) as Map<String, dynamic>;
                if (!authed) {
                  if (msg['auth'] == expectedToken) {
                    authed = true;
                    socket.writeln(jsonEncode({'ok': true}));
                  } else {
                    socket.writeln(jsonEncode({'ok': false, 'error': 'unauthorized'}));
                    socket.destroy();
                  }
                  return;
                }
                if (msg['method'] == 'initialize') {
                  socket.writeln(
                    jsonEncode({
                      'jsonrpc': '2.0',
                      'id': msg['id'],
                      'result': {
                        'protocolVersion': 1,
                        'agentInfo': {'name': 'agy-local', 'version': '1.5.17'},
                        'agentCapabilities': {'loadSession': true},
                      },
                    }),
                  );
                }
              });
        }),
      );

      final transport = await LoopbackAcpTransport.connect(
        port: server.port,
        token: expectedToken,
      );
      final client = AcpClient(transport);
      final init = await client.initialize();
      expect(init.agentInfo?.name, 'agy-local');
      expect(init.capabilities.loadSession, isTrue);

      await client.close();
    });

    test('rejects invalid bridge token fail-closed', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      unawaited(
        server.first.then((socket) {
          socket
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen((_) {
                socket.writeln(jsonEncode({'ok': false, 'error': 'bad token'}));
                socket.destroy();
              });
        }),
      );

      await expectLater(
        LoopbackAcpTransport.connect(port: server.port, token: 'wrong'),
        throwsA(isA<AcpTransportException>()),
      );
    });

    test('serializes concurrent RPC writes (closeSession + loadSession) without StreamSink errors', () async {
      const token = 'concurrent-test-token';
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final receivedMethods = <String>[];
      unawaited(
        server.first.then((socket) {
          var authed = false;
          socket
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen((line) {
                final msg = jsonDecode(line) as Map<String, dynamic>;
                if (!authed) {
                  authed = msg['auth'] == token;
                  socket.writeln(jsonEncode({'ok': authed}));
                  return;
                }
                final method = msg['method'] as String;
                receivedMethods.add(method);
                final result = switch (method) {
                  'initialize' => {
                    'protocolVersion': 1,
                    'agentCapabilities': {
                      'loadSession': true,
                      'sessionCapabilities': {'close': {}, 'list': {}},
                    },
                  },
                  'session/load' => {'sessionId': (msg['params'] as Map)['sessionId']},
                  'session/list' => {'sessions': const <Object?>[]},
                  _ => <String, Object?>{},
                };
                socket.writeln(
                  jsonEncode({
                    'jsonrpc': '2.0',
                    'id': msg['id'],
                    'result': result,
                  }),
                );
              });
        }),
      );

      final transport = await LoopbackAcpTransport.connect(
        port: server.port,
        token: token,
      );
      final client = AcpClient(transport);
      addTearDown(client.close);

      await client.initialize();

      // Reproduce switching from a new chat (closing draft) to a previous chat (loading history)
      // plus listing sessions all in the exact same event-loop turn.
      final results = await Future.wait<Object?>([
        client.closeSession('draft-1').then((_) => 'closed'),
        client.loadSession(sessionId: 'old-session-1', cwd: '/tmp'),
        client.listSessions(),
      ]);

      expect(results[0], 'closed');
      expect((results[1] as AcpSessionHandle).sessionId, 'old-session-1');
      expect(receivedMethods, ['initialize', 'session/close', 'session/load', 'session/list']);
    });
  });

  group('SshAcpConnection helpers', () {
    test('quotes custom agy path safely', () {
      expect(
        SshAcpConnection.buildRemoteAcpCommand("/opt/my'bin/agy"),
        contains("exec '/opt/my'\\''bin/agy' acp"),
      );
    });

    test('builds non-interactive remote quota command with updater disabled', () {
      final cmd = SshAcpConnection.buildRemoteQuotaCommand("/opt/my'bin/agy");
      expect(cmd, contains('AGY_CLI_DISABLE_AUTO_UPDATE=true'));
      expect(cmd, contains('NO_BROWSER=1'));
      expect(cmd, contains("'/opt/my'\\''bin/agy' -p /usage --output-format json </dev/null"));
    });

    test('decodes dartssh2 2.18+ SHA256 ASCII fingerprints cleanly without double hex-encoding', () {
      const openSshFp = 'SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU';
      final formatted = SshAcpConnection.formatHostKeyFingerprint(
        'ssh-ed25519',
        utf8.encode(openSshFp),
      );
      expect(formatted, 'ssh-ed25519:$openSshFp');
    });

    test('LoopbackAcpTransport rejects non-loopback hosts fail-closed', () async {
      await expectLater(
        LoopbackAcpTransport.connect(
          host: '192.168.1.50',
          port: 12345,
          token: 'secret',
        ),
        throwsA(isA<AcpTransportException>()),
      );
    });

    test('builds POSIX-safe SSH remote-control start/stop/status commands with non-systemd fallback', () {
      final start = SshAcpConnection.buildRemoteControlStartCommand("/opt/my'bin/agy\nrm -rf /");
      expect(start, contains("AGY_BIN='/opt/my'\\''bin/agyrm -rf /'"));
      expect(start, contains('remote-control start'));
      expect(start, contains('remote-control serve'));
      expect(start, contains('AGY_GO_RC_FALLBACK_STARTED'));
      expect(start, contains('NO_BROWSER=1'));

      final stop = SshAcpConnection.buildRemoteControlStopCommand('agy');
      expect(stop, contains('remote-control stop'));
      expect(stop, contains('.agy-go-rc.pid'));
      expect(stop, contains('grep -q "remote-control"'));

      final status = SshAcpConnection.buildRemoteControlStatusCommand('agy');
      expect(status, contains('remote-control status'));
      expect(status, contains('AGY_GO_RC_FALLBACK_RUNNING'));

      final clean = SshAcpConnection.buildRemoteCleanConversationsCommand(
        "/opt/my'bin/agy",
        ['conv-11111111', 'conv-22222222'],
      );
      expect(
        clean,
        contains("'/opt/my'\\''bin/agy' conversations clean -y 'conv-11111111' 'conv-22222222'"),
      );
    });

    test('builds POSIX-safe SSH agy --hub start, mint, and stop commands without splitting app_data_dir', () {
      final start = SshAcpConnection.buildRemoteHubStartCommand(
        "/opt/my'bin/agy\nrm -rf /",
        preferredPort: 4400,
        workingDir: "/srv/my'repo",
      );
      expect(start, contains("AGY_BIN='/opt/my'\\''bin/agyrm -rf /'"));
      expect(start, contains('--hub --hub-port'));
      expect(start, contains("--add-dir '/srv/my'\\''repo'"));
      expect(start, contains('NO_BROWSER=1'));
      expect(start, contains('unset GODEBUG'));
      expect(start, isNot(contains('--app_data_dir')));

      final mint = SshAcpConnection.buildRemoteHubMintCommand(4400);
      expect(mint, contains('hub_4400.json'));
      expect(mint, contains('http://127.0.0.1:4400/auth/mint'));
      expect(mint, contains('x-codeium-csrf-token'));

      final stop = SshAcpConnection.buildRemoteHubStopCommand('agy');
      expect(stop, contains('.agy-go-hub.pid'));
      expect(stop, contains('grep -q -- "--hub"'));
    });

    test('buildRemoteAcpCommand appends sanitized --agent flag and rejects unsafe or default values', () {
      final bare = SshAcpConnection.buildRemoteAcpCommand('agy');
      expect(bare, endsWith("exec 'agy' acp"));

      final def = SshAcpConnection.buildRemoteAcpCommand('agy', agent: 'default');
      expect(def, endsWith("exec 'agy' acp"));

      final custom = SshAcpConnection.buildRemoteAcpCommand(
        'agy',
        agent: 'architect',
      );
      expect(custom, endsWith("exec 'agy' acp --agent 'architect'"));

      final pluginAgent = SshAcpConnection.buildRemoteAcpCommand(
        'agy',
        agent: 'plugin:reviewer',
      );
      expect(pluginAgent, endsWith("exec 'agy' acp --agent 'plugin:reviewer'"));

      final unsafeFlag = SshAcpConnection.buildRemoteAcpCommand(
        'agy',
        agent: '--evil',
      );
      expect(unsafeFlag, endsWith("exec 'agy' acp"));

      final injection = SshAcpConnection.buildRemoteAcpCommand(
        'agy',
        agent: 'bad; rm -rf /',
      );
      expect(injection, endsWith("exec 'agy' acp"));
    });

    test('SshLocalPortTunnel.bindLoopbackSocket prefers exact remotePort and falls back when busy', () async {
      // Reserve an ephemeral port, release it to know a free high port, then verify 1:1 binding.
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final targetPort = probe.port;
      await probe.close();

      final exact = await SshLocalPortTunnel.bindLoopbackSocket(
        remotePort: targetPort,
        preferSamePort: true,
      );
      try {
        expect(exact.port, targetPort);

        // While targetPort is occupied, a second bind with preferSamePort falls back cleanly.
        final fallback = await SshLocalPortTunnel.bindLoopbackSocket(
          remotePort: targetPort,
          preferSamePort: true,
        );
        try {
          expect(fallback.port, isNot(targetPort));
          expect(fallback.port, greaterThan(0));
        } finally {
          await fallback.close();
        }
      } finally {
        await exact.close();
      }
    });
  });
}
