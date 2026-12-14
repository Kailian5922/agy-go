import 'dart:convert';
import 'dart:io';

import 'package:agy_go/app.dart';
import 'package:agy_go/state/agy_config_state.dart';
import 'package:agy_go/state/plugin_detail_state.dart';
import 'package:agy_go/state/plugin_marketplace_state.dart';
import 'package:agy_go/ui/features/plugin_marketplace_view.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Real loopback HTTP client override so loopback `HttpServer` tests aren't
/// intercepted by `TestWidgetsFlutterBinding`'s mock 400 HTTP client.
class _DirectLoopbackHttpOverrides extends HttpOverrides {}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  group('Pure-Dart SHA-256 & PKCE S256', () {
    test('matches NIST FIPS 180-4 SHA-256 vectors', () {
      expect(
        _hex(sha256Bytes(const [])),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        _hex(sha256Bytes(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        _hex(
          sha256Bytes(
            utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
            ),
          ),
        ),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
    });

    test('matches RFC 7636 Appendix B PKCE S256 test vector', () {
      const verifier = 'dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk';
      expect(
        computePkceS256Challenge(verifier),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('parses Cloudflare-style WWW-Authenticate challenge', () {
      const header =
          'Bearer realm="OAuth", resource_metadata="https://mcp.cloudflare.com/.well-known/oauth-protected-resource/mcp", scope="user:read account:read"';
      final params = parseWwwAuthenticateParams(header);
      expect(params['realm'], 'OAuth');
      expect(
        params['resource_metadata'],
        'https://mcp.cloudflare.com/.well-known/oauth-protected-resource/mcp',
      );
      expect(params['scope'], 'user:read account:read');
    });
  });

  group('MCP OAuth 2.1 end-to-end discovery, DCR, loopback callback, and refresh', () {
    test('completes full OAuth 2.1 PKCE+DCR flow, persists agy format, and silently refreshes', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final tmpHome = await Directory.systemTemp.createTemp('agy-oauth-e2e-');
        final mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await mockServer.close(force: true);
          if (await tmpHome.exists()) {
            await tmpHome.delete(recursive: true);
          }
        });

        final origin = 'http://127.0.0.1:${mockServer.port}';
        final mcpUrl = '$origin/mcp';
        String? registeredClientId;
        String? registeredRedirectUri;
        String? lastRefreshGrant;

        mockServer.listen((req) async {
          final path = req.uri.path;
          if (req.method == 'POST' && path == '/mcp') {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.headers.set(
              'www-authenticate',
              'Bearer realm="OAuth", resource_metadata="$origin/.well-known/oauth-protected-resource/mcp", scope="workers:read account:read"',
            );
            await req.response.close();
            return;
          }
          if (req.method == 'GET' &&
              path == '/.well-known/oauth-protected-resource/mcp') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'resource': mcpUrl,
                'authorization_servers': [origin],
              }),
            );
            await req.response.close();
            return;
          }
          if (req.method == 'GET' &&
              path == '/.well-known/oauth-authorization-server') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'issuer': origin,
                'authorization_endpoint': '$origin/authorize',
                'token_endpoint': '$origin/token',
                'registration_endpoint': '$origin/register',
                'code_challenge_methods_supported': ['S256'],
              }),
            );
            await req.response.close();
            return;
          }
          if (req.method == 'POST' && path == '/register') {
            final body =
                jsonDecode(await utf8.decoder.bind(req).join()) as Map;
            registeredRedirectUri =
                (body['redirect_uris'] as List).first.toString();
            registeredClientId = 'dcr_client_42';
            req.response.statusCode = HttpStatus.created;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'client_id': registeredClientId}));
            await req.response.close();
            return;
          }
          if (req.method == 'POST' && path == '/token') {
            final raw = await utf8.decoder.bind(req).join();
            final form = Uri.splitQueryString(raw);
            if (form['grant_type'] == 'authorization_code') {
              expect(form['code'], 'cf_auth_code_999');
              expect(form['client_id'], registeredClientId);
              expect(form['redirect_uri'], registeredRedirectUri);
              expect((form['code_verifier'] ?? '').length, greaterThanOrEqualTo(43));
              req.response.headers.contentType = ContentType.json;
              req.response.write(
                jsonEncode({
                  'access_token': 'cf_access_initial',
                  'refresh_token': 'cf_refresh_1',
                  'token_type': 'Bearer',
                  'expires_in': 60, // within 5-minute refresh window
                  'scope': 'workers:read account:read',
                }),
              );
            } else if (form['grant_type'] == 'refresh_token') {
              lastRefreshGrant = form['refresh_token'];
              req.response.headers.contentType = ContentType.json;
              req.response.write(
                jsonEncode({
                  'access_token': 'cf_access_refreshed',
                  'token_type': 'Bearer',
                  'expires_in': 3600,
                }),
              );
            } else {
              req.response.statusCode = HttpStatus.badRequest;
            }
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        // 1. Start OAuth session (discovers PRM + AS metadata + runs DCR)
        final session = await McpOAuthSession.start(
          serverUrl: mcpUrl,
          allowLoopbackHttp: true,
        );
        expect(session.authorizationUri.host, '127.0.0.1');
        expect(session.authorizationUri.path, '/authorize');
        expect(session.authorizationUri.queryParameters['client_id'], 'dcr_client_42');
        expect(session.authorizationUri.queryParameters['code_challenge_method'], 'S256');
        expect(session.authorizationUri.queryParameters['scope'], 'workers:read account:read');
        expect(session.authorizationUri.queryParameters['resource'], mcpUrl);

        // 2. Simulate external browser completing login and hitting loopback callback
        final tokenFuture = session.waitForToken(timeout: const Duration(seconds: 5));
        final callbackClient = HttpClient();
        try {
          final cbUri = Uri.parse(session.redirectUri).replace(
            queryParameters: {
              'code': 'cf_auth_code_999',
              'state': session.expectedState,
            },
          );
          final cbReq = await callbackClient.getUrl(cbUri);
          final cbResp = await cbReq.close();
          expect(cbResp.statusCode, HttpStatus.ok);
          await cbResp.drain<void>();
        } finally {
          callbackClient.close(force: true);
        }

        final record = await tokenFuture;
        expect(record.accessToken, 'cf_access_initial');
        expect(record.refreshToken, 'cf_refresh_1');
        expect(record.needsRefresh, isTrue);

        // 3. Persist to agy CLI token store + global mcp_config.json
        final globalMcpPath = '${tmpHome.path}/.gemini/config/mcp_config.json';
        await saveMcpOAuthToken(homePath: tmpHome.path, record: record);
        await persistPluginMcpAuthOverride(
          globalMcpConfigPath: globalMcpPath,
          pluginId: 'cloudflare',
          serverKey: 'cloudflare',
          serverUrl: mcpUrl,
          authorizationHeader: record.authorizationHeader,
        );

        final rawTokens =
            jsonDecode(
              await File(mcpOAuthTokensPathForHome(tmpHome.path)).readAsString(),
            ) as Map<String, Object?>;
        final savedEntry = rawTokens[mcpUrl] as Map<String, Object?>;
        expect(savedEntry['client_id'], 'dcr_client_42');
        expect((savedEntry['token'] as Map)['access_token'], 'cf_access_initial');

        // 4. Silent refresh updates BOTH mcp_oauth_tokens.json and mcp_config.json
        final refreshedCount = await refreshExpiredMcpOAuthTokens(
          homePath: tmpHome.path,
          globalMcpConfigPath: globalMcpPath,
          allowLoopbackHttp: true,
        );
        expect(refreshedCount, 1);
        expect(lastRefreshGrant, 'cf_refresh_1');

        final reloadedTokens = await readMcpOAuthTokens(tmpHome.path);
        expect(reloadedTokens[mcpUrl]?.accessToken, 'cf_access_refreshed');
        expect(reloadedTokens[mcpUrl]?.refreshToken, 'cf_refresh_1');

        final reloadedMcp =
            jsonDecode(await File(globalMcpPath).readAsString()) as Map<String, Object?>;
        final cfEntry =
            (reloadedMcp['mcpServers'] as Map)['cloudflare'] as Map<String, Object?>;
        expect(
          (cfEntry['headers'] as Map)['Authorization'],
          'Bearer cf_access_refreshed',
        );
      }, _DirectLoopbackHttpOverrides());
    });

    test('supports manual callback paste and rejects mismatched state', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async => mockServer.close(force: true));
        final origin = 'http://127.0.0.1:${mockServer.port}';

        mockServer.listen((req) async {
          if (req.uri.path == '/.well-known/oauth-authorization-server') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'authorization_endpoint': '$origin/authorize',
                'token_endpoint': '$origin/token',
              }),
            );
          } else if (req.uri.path == '/token') {
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'access_token': 'manual_access_tok',
                'token_type': 'Bearer',
              }),
            );
          } else {
            req.response.statusCode = HttpStatus.notFound;
          }
          await req.response.close();
        });

        final session = await McpOAuthSession.start(
          serverUrl: '$origin/mcp',
          clientId: 'static_client',
          allowLoopbackHttp: true,
        );

        expect(
          () => session.submitManualCallback(
            'http://127.0.0.1:9999/callback?code=abc&state=wrong_state',
          ),
          throwsA(isA<McpOAuthException>()),
        );

        final fut = session.waitForToken(timeout: const Duration(seconds: 5));
        session.submitManualCallback(
          'http://127.0.0.1:9999/callback?code=good_code&state=${session.expectedState}',
        );
        final rec = await fut;
        expect(rec.accessToken, 'manual_access_tok');
      }, _DirectLoopbackHttpOverrides());
    });
  });

  group('Cloudflare & OAuth plugin credential detection + UI', () {
    test('detects Cloudflare implicit OAuth remote MCP and tracks live authorized state', () async {
      final tmp = await Directory.systemTemp.createTemp('agy-cf-plugin-');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final pluginDir = Directory('${tmp.path}/.gemini/config/plugins/cloudflare');
      await pluginDir.create(recursive: true);
      await File('${pluginDir.path}/mcp_config.json').writeAsString(
        jsonEncode({
          'mcpServers': {
            'cloudflare': {'serverUrl': 'https://mcp.cloudflare.com/mcp'},
          },
        }),
      );

      final cfgPath = '${tmp.path}/.gemini/config/config.json';
      final mcpPath = '${tmp.path}/.gemini/config/mcp_config.json';

      // Even without an explicit `oauth` block, Cloudflare is recognized as OAuth.
      final specBefore = await inspectPluginCredentials(
        pluginId: 'cloudflare',
        pluginDir: pluginDir.path,
        globalConfigJsonPath: cfgPath,
        globalMcpConfigPath: mcpPath,
        homePath: tmp.path,
        mobileCompatHint: PluginMobileCompat.oauth,
      );
      expect(specBefore.hasAnyAuth, isTrue);
      expect(specBefore.hasOAuth, isTrue);
      expect(specBefore.hasUnauthorizedOAuth, isTrue);
      expect(specBefore.oauthServers.single.serverKey, 'cloudflare');
      expect(
        specBefore.oauthServers.single.serverUrl,
        'https://mcp.cloudflare.com/mcp',
      );
      expect(specBefore.oauthServers.single.supportsInAppOAuth, isTrue);
      expect(specBefore.oauthServers.single.authorized, isFalse);

      // parseMcpServersFromJson also detects requiresOAuth == true for detail page.
      final detailServers = parseMcpServersFromJson(
        await File('${pluginDir.path}/mcp_config.json').readAsString(),
        pluginId: 'cloudflare',
      );
      expect(detailServers.single.requiresOAuth, isTrue);
      expect(detailServers.single.namespacedKey, 'cloudflare');

      // After writing OAuth token, live status flips to authorized == true.
      await saveMcpOAuthToken(
        homePath: tmp.path,
        record: const McpOAuthTokenRecord(
          serverUrl: 'https://mcp.cloudflare.com/mcp',
          accessToken: 'cf_live_token',
          refreshToken: 'cf_refresh',
        ),
      );
      final specAfter = await inspectPluginCredentials(
        pluginId: 'cloudflare',
        pluginDir: pluginDir.path,
        globalConfigJsonPath: cfgPath,
        globalMcpConfigPath: mcpPath,
        homePath: tmp.path,
        mobileCompatHint: PluginMobileCompat.oauth,
      );
      expect(specAfter.hasUnauthorizedOAuth, isFalse);
      expect(specAfter.oauthServers.single.authorized, isTrue);
      expect(specAfter.oauthServers.single.hasRefreshToken, isTrue);
    });

    test('OAuth-tagged CLI plugin (e.g. gdrive) never reports "无需额外凭据"', () async {
      final tmp = await Directory.systemTemp.createTemp('agy-gdrive-plugin-');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final pluginDir = Directory('${tmp.path}/gdrive');
      await pluginDir.create(recursive: true);

      final spec = await inspectPluginCredentials(
        pluginId: 'gdrive',
        pluginDir: pluginDir.path,
        globalConfigJsonPath: '${tmp.path}/config.json',
        mobileCompatHint: PluginMobileCompat.oauth,
      );
      expect(spec.hasAnyAuth, isTrue);
      expect(spec.hasOAuth, isTrue);
      expect(spec.oauthServers.single.isCliAuth, isTrue);
    });

    testWidgets(
      'Cloudflare credential sheet renders Browser OAuth login + manual Bearer fallback (never "无需额外凭据")',
      (tester) async {
        final tmp = Directory.systemTemp.createTempSync('agy-cf-sheet-');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final pluginDir = Directory('${tmp.path}/.gemini/config/plugins/cloudflare')
          ..createSync(recursive: true);
        File('${pluginDir.path}/mcp_config.json').writeAsStringSync(
          jsonEncode({
            'mcpServers': {
              'cloudflare': {'serverUrl': 'https://mcp.cloudflare.com/mcp'},
            },
          }),
        );
        final cfgPath = '${tmp.path}/.gemini/config/config.json';
        final mcpPath = '${tmp.path}/.gemini/config/mcp_config.json';

        const runtimeChannel = MethodChannel('agy/runtime');
        const runtimeEventsChannel = MethodChannel('agy/runtime/events');
        const phoneEventsChannel = MethodChannel('agy/phone/events');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(runtimeEventsChannel, (_) async => null);
        messenger.setMockMethodCallHandler(phoneEventsChannel, (_) async => null);
        messenger.setMockMethodCallHandler(runtimeChannel, (call) async {
          if (call.method == 'getStatus') {
            return <String, Object?>{
              'phase': 'installed',
              'appineInstalled': true,
              'homePath': tmp.path,
              'workspacePath': '${tmp.path}/workspace',
            };
          }
          if (call.method == 'getLogs') return const <String>[];
          if (call.method == 'storageStatus') return const <String, Object?>{};
          if (call.method == 'runPluginCommand') {
            return {'exitCode': 0, 'stdout': '[]', 'stderr': ''};
          }
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(runtimeChannel, null);
          messenger.setMockMethodCallHandler(runtimeEventsChannel, null);
          messenger.setMockMethodCallHandler(phoneEventsChannel, null);
        });

        Future<void> pumpUntil(Finder finder, {int maxTries = 60}) async {
          for (var i = 0; i < maxTries; i++) {
            await tester.pump(const Duration(milliseconds: 25));
            if (finder.evaluate().isNotEmpty) return;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
          await tester.pump(const Duration(milliseconds: 200));
        }

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              agyConfigProvider.overrideWith(
                () => _StubAgyConfigNotifier(cfgPath),
              ),
            ],
            child: AgyGoApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => Center(
                    child: FilledButton(
                      key: const ValueKey('open-cf-sheet'),
                      onPressed: () => showPluginCredentialsSheet(
                        context,
                        ref,
                        pluginId: 'cloudflare',
                        displayName: 'Cloudflare',
                        pluginDir: pluginDir.path,
                        mobileCompat: PluginMobileCompat.oauth,
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await pumpUntil(find.byKey(const ValueKey('open-cf-sheet')));

        await tester.tap(find.byKey(const ValueKey('open-cf-sheet')));
        await pumpUntil(find.text('浏览器 OAuth 一键登录'));
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.text('无需额外凭据'), findsNothing);
        expect(find.text('浏览器 OAuth 一键登录'), findsOneWidget);
        expect(find.text('https://mcp.cloudflare.com/mcp'), findsOneWidget);

        // Expand manual API Token input and save Bearer token
        final manualToggle = find.byKey(
          const ValueKey('plugin-oauth-manual-toggle-cloudflare'),
        );
        await tester.ensureVisible(manualToggle);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(manualToggle);
        await pumpUntil(
          find.byKey(const ValueKey('plugin-oauth-token-input-cloudflare')),
        );
        final tokenInput = find.byKey(
          const ValueKey('plugin-oauth-token-input-cloudflare'),
        );
        await tester.ensureVisible(tokenInput);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.enterText(tokenInput, 'cf_api_token_abc');
        final tokenSave = find.byKey(
          const ValueKey('plugin-oauth-token-save-cloudflare'),
        );
        await tester.ensureVisible(tokenSave);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(tokenSave);
        await pumpUntil(find.text('已授权'));

        // Verify persisted into ~/.gemini/config/mcp_config.json
        final saved =
            jsonDecode(File(mcpPath).readAsStringSync()) as Map<String, Object?>;
        final cfSrv =
            (saved['mcpServers'] as Map)['cloudflare'] as Map<String, Object?>;
        expect(cfSrv['serverUrl'], 'https://mcp.cloudflare.com/mcp');
        expect(
          (cfSrv['headers'] as Map)['Authorization'],
          'Bearer cf_api_token_abc',
        );
        expect(find.text('已授权'), findsOneWidget);

        // Drain brief notice dismissal timer cleanly.
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets('showPluginInstallErrorDialog shows CLI output and terminal retry button', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: AgyGoApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    key: const ValueKey('open-err-dialog'),
                    onPressed: () => showPluginInstallErrorDialog(
                      context,
                      target: 'gdrive@antigravity-plugins-official',
                      displayName: 'Google Drive',
                      result: const PluginActionResult(
                        ok: false,
                        message: '安装失败：invalid cross-device link',
                        stderr: 'rename /tmp/gdrive /root/.gemini/config/plugins/gdrive: EXDEV',
                      ),
                    ),
                    child: const Text('Err'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byKey(const ValueKey('open-err-dialog')));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('安装「Google Drive」失败'), findsOneWidget);
      expect(find.textContaining('EXDEV'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-install-error-terminal-btn')),
        findsOneWidget,
      );
    });
  });
}

class _StubAgyConfigNotifier extends AgyConfigController {
  _StubAgyConfigNotifier(this._cfgPath);

  final String _cfgPath;

  @override
  AgyConfigState build() =>
      AgyConfigState(loaded: true, globalConfigJsonPath: _cfgPath);

  @override
  Future<void> refresh() async {}
}
