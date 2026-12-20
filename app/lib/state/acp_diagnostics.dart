import 'session_controls.dart';

/// Actionable diagnostic classes extracted from live `agy acp` stderr logs.
enum AcpDiagnosticKind {
  /// Broken or stalled plugin / MCP preload (`Listing the MCP servers ... context deadline exceeded`).
  pluginOrMcpTimeout,

  /// Missing, expired, or revoked Google OAuth credentials (`You are not logged into Antigravity`).
  oauthExpired,

  /// Unexpected `agy acp` process crash with redacted stderr tail excerpt.
  processCrash,
}

/// Concise, redacted diagnostic surfaced directly in the Chat screen with a
/// one-tap remediation action (safe plugin repair, Google re-login, or logs).
class AcpDiagnosticHint {
  const AcpDiagnosticHint({
    required this.kind,
    required this.title,
    required this.detail,
    required this.signature,
    this.excerpt,
  });

  final AcpDiagnosticKind kind;
  final String title;
  final String detail;

  /// Stable key scoped to the latest launch + diagnostic kind so dismissing
  /// stays dismissed until the next engine launch or a different issue occurs.
  final String signature;
  final String? excerpt;

  @override
  bool operator ==(Object other) =>
      other is AcpDiagnosticHint &&
      other.kind == kind &&
      other.signature == signature &&
      other.title == title &&
      other.detail == detail &&
      other.excerpt == excerpt;

  @override
  int get hashCode => Object.hash(kind, signature, title, detail, excerpt);
}

/// Inspects live local engine logs strictly since the most recent `[runtime] launching`
/// line and classifies actionable `agy acp` failures (DSH Go stderr diagnostics).
AcpDiagnosticHint? detectAcpDiagnostic(
  List<String> logs, {
  required bool isRunning,
  String? runtimeError,
  bool isApiKeyMode = false,
  String apiKey = '',
}) {
  if (logs.isEmpty && (runtimeError == null || runtimeError.trim().isEmpty)) {
    return null;
  }

  // Only inspect logs from the current engine launch generation so resolved
  // issues from prior restarts never re-appear.
  var startIdx = 0;
  for (var i = logs.length - 1; i >= 0; i--) {
    if (logs[i].contains('[runtime] launching')) {
      startIdx = i;
      break;
    }
  }
  final recent = logs.sublist(startIdx);
  final launchMarker = recent.isNotEmpty ? recent.first : 'init';

  String? mcpTimeoutLine;
  String? authExpiredLine;
  String? lastStderrLine;
  var sawLoginSuccessAfterError = false;

  for (final raw in recent) {
    final lower = raw.toLowerCase();
    if (lower.contains('logged in as ')) {
      sawLoginSuccessAfterError = true;
      authExpiredLine = null;
      continue;
    }
    if (lower.contains('listing the mcp servers of config files and plugins') &&
            lower.contains('context deadline exceeded') ||
        lower.contains('failed to preload the session\'s mcp servers') &&
            lower.contains('context deadline exceeded')) {
      mcpTimeoutLine = raw;
      continue;
    }
    if (!isApiKeyMode &&
        (lower.contains('you are not logged into antigravity') ||
            lower.contains('error getting token source:') ||
            lower.contains('oauth2: token expired') ||
            lower.contains('invalid_grant'))) {
      authExpiredLine = raw;
      sawLoginSuccessAfterError = false;
      continue;
    }
    if (raw.startsWith('[acp] E') ||
        raw.startsWith('[error]') ||
        lower.contains('fatal') ||
        lower.contains('panic:')) {
      lastStderrLine = raw;
    }
  }

  // Priority 1: Plugin/MCP preload timeout (the exact hang caused by broken extensions).
  if (mcpTimeoutLine != null) {
    final clean = _cleanExcerpt(mcpTimeoutLine, apiKey: apiKey);
    return AcpDiagnosticHint(
      kind: AcpDiagnosticKind.pluginOrMcpTimeout,
      title: '检测到插件或 MCP 加载超时',
      detail:
          '异常插件或 MCP 配置会拖慢对话响应，可一键安全备份并清理插件/MCP 配置（保留登录态与对话历史）。',
      signature: 'mcp_timeout:${launchMarker.hashCode}',
      excerpt: clean,
    );
  }

  // Priority 2: Missing/expired Google OAuth credentials while in OAuth mode.
  if (authExpiredLine != null && !sawLoginSuccessAfterError) {
    final clean = _cleanExcerpt(authExpiredLine, apiKey: apiKey);
    return AcpDiagnosticHint(
      kind: AcpDiagnosticKind.oauthExpired,
      title: 'Antigravity 登录态未就绪或已失效',
      detail: '引擎未能获取 Google 登录令牌，请前往本机引擎页重新登录或改用 Gemini API Key。',
      signature: 'oauth_expired:${launchMarker.hashCode}',
      excerpt: clean,
    );
  }

  // Priority 3: Engine exited unexpectedly with an informative stderr excerpt.
  if (!isRunning && runtimeError != null && runtimeError.trim().isNotEmpty) {
    final raw = lastStderrLine ?? runtimeError;
    final clean = _cleanExcerpt(raw, apiKey: apiKey);
    return AcpDiagnosticHint(
      kind: AcpDiagnosticKind.processCrash,
      title: '本机 Antigravity 引擎异常中止',
      detail: clean,
      signature: 'crash:${launchMarker.hashCode}:${clean.hashCode}',
      excerpt: clean,
    );
  }

  return null;
}

String _cleanExcerpt(String raw, {String apiKey = ''}) {
  final stripped = raw
      .replaceFirst(RegExp(r'^\[(acp|error|system|auth)\]\s*'), '')
      .trim();
  final redacted = redactSensitiveStderrLine(
    stripped,
    extraSecrets: apiKey.trim().isNotEmpty ? [apiKey.trim()] : const [],
  );
  if (redacted.length <= 180) return redacted;
  return '${redacted.substring(0, 177)}…';
}
