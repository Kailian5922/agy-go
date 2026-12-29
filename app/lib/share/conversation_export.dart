import 'dart:convert';

import 'package:acp_client/acp_client.dart';

import '../l10n/app_strings.dart';

/// Utilities for secret redaction, Markdown export, and structured JSON replay bundles.
class ConversationExport {
  const ConversationExport._();

  static const schemaVersion = 'agy-go-replay/v1';

  static final _pemKeyRe = RegExp(
    r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----',
  );
  static final _geminiKeyRe = RegExp(r'AIza[0-9A-Za-z_-]{20,}');
  static final _oauthAccessRe = RegExp(r'ya29\.[0-9A-Za-z._-]{20,}');
  static final _oauthRefreshRe = RegExp(r'1//[0-9A-Za-z._-]{20,}');
  static final _providerKeyRe = RegExp(
    r'\b(?:sk-|gh[pousr]_|github_pat_|glpat-|xox[baprs]-|hf_|gsk_|xai-|npm_|pypi-)[0-9A-Za-z._-]{16,}',
  );
  static final _awsKeyRe = RegExp(r'\b(?:AKIA|ASIA)[0-9A-Z]{16}\b');
  static final _jwtRe = RegExp(
    r'\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b',
  );
  static final _authHeaderRe = RegExp(
    r'(Bearer|Basic)\s+[0-9A-Za-z._~+/=-]{12,}',
    caseSensitive: false,
  );
  static final _urlCredRe = RegExp(r'([a-zA-Z][a-zA-Z0-9+.-]*://[^/\s:@]+):([^/\s@]+)@');
  static final _kvSecretRe = RegExp(
    r'((?:api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|secret[_-]?key|password|passwd|x-api-key|x-goog-api-key)\s*[:=]\s*["\x27]?)([^\s"\x27,;]{8,})',
    caseSensitive: false,
  );

  /// Redacts API keys, OAuth tokens, PEM private keys, JWTs, URL credentials,
  /// and bearer/basic headers before export or diagnostic log display.
  static String redactSecrets(String input) {
    if (input.isEmpty) return input;
    return input
        .replaceAll(_pemKeyRe, '[REDACTED_PRIVATE_KEY]')
        .replaceAll(_geminiKeyRe, '[REDACTED_GEMINI_KEY]')
        .replaceAll(_oauthAccessRe, '[REDACTED_OAUTH_TOKEN]')
        .replaceAll(_oauthRefreshRe, '[REDACTED_REFRESH_TOKEN]')
        .replaceAll(_providerKeyRe, '[REDACTED_API_KEY]')
        .replaceAll(_awsKeyRe, '[REDACTED_AWS_KEY]')
        .replaceAll(_jwtRe, '[REDACTED_JWT]')
        .replaceAllMapped(_authHeaderRe, (m) => '${m.group(1)} [REDACTED]')
        .replaceAllMapped(_urlCredRe, (m) => '${m.group(1)}:[REDACTED]@')
        .replaceAllMapped(_kvSecretRe, (m) => '${m.group(1)}[REDACTED]');
  }

  /// Exports a transcript as human-readable Markdown with automatic secret redaction.
  static String toMarkdown(
    ChatTranscript transcript, {
    String? title,
    String? hostLabel,
  }) {
    final buf = StringBuffer();
    buf.writeln(
      '# ${redactSecrets(title ?? transcript.title ?? tr('AGY Go 对话记录', 'AGY Go Transcript'))}',
    );
    if (hostLabel != null) {
      buf.writeln(
        tr(
          '\n> 主机：${redactSecrets(hostLabel)}',
          '\n> Host: ${redactSecrets(hostLabel)}',
        ),
      );
    }
    buf.writeln();

    for (final item in transcript.items) {
      switch (item) {
        case UserTranscriptItem(:final text, :final attachments):
          buf.writeln(tr('## 用户', '## User'));
          buf.writeln();
          if (attachments.isNotEmpty) {
            final labels = attachments.map(
              (a) => switch (a) {
                AcpImageBlock(:final mimeType) =>
                  tr('[图片: $mimeType]', '[Image: $mimeType]'),
                AcpResourceLinkBlock(:final title, :final name) =>
                  tr('[附件: ${title ?? name}]', '[Attachment: ${title ?? name}]'),
                AcpTextBlock(:final text) => text,
              },
            );
            buf.writeln(redactSecrets(labels.join(' ')));
          }
          if (text.isNotEmpty) {
            buf.writeln(redactSecrets(text));
          }
          buf.writeln();
        case AssistantTranscriptItem(:final thought, :final text, :final toolCalls):
          buf.writeln('## Antigravity');
          buf.writeln();
          if (thought.isNotEmpty) {
            buf.writeln(
              tr(
                '<details><summary>思考过程</summary>\n',
                '<details><summary>Thinking</summary>\n',
              ),
            );
            buf.writeln(redactSecrets(thought));
            buf.writeln('\n</details>\n');
          }
          if (toolCalls.isNotEmpty) {
            buf.writeln(
              tr(
                '**工具调用（${toolCalls.length}）**',
                '**Tool Calls (${toolCalls.length})**',
              ),
            );
            for (final tc in toolCalls) {
              buf.writeln('- `${tc.kind.name}` ${redactSecrets(tc.title)} (${tc.status.name})');
            }
            buf.writeln();
          }
          if (text.isNotEmpty) {
            buf.writeln(redactSecrets(text));
            buf.writeln();
          }
      }
    }
    return buf.toString().trimRight();
  }

  /// Serializes a transcript into a portable replay JSON bundle.
  static String toReplayJson(
    ChatTranscript transcript, {
    String? title,
    String? hostLabel,
  }) {
    final payload = <String, Object?>{
      'schema': schemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'title': redactSecrets(title ?? transcript.title ?? 'AGY Go Replay'),
      'host': redactSecrets(hostLabel ?? 'AGY Go'),
      'items': [
        for (final item in transcript.items)
          switch (item) {
            UserTranscriptItem(
              :final id,
              :final timestamp,
              :final text,
              :final attachments,
            ) =>
              {
                'role': 'user',
                'id': id,
                'timestamp': timestamp.toUtc().toIso8601String(),
                'text': redactSecrets([
                  if (attachments.isNotEmpty)
                    attachments
                        .map(
                          (a) => switch (a) {
                            AcpImageBlock(:final mimeType) =>
                              tr('[图片: $mimeType]', '[Image: $mimeType]'),
                            AcpResourceLinkBlock(:final title, :final name) =>
                              tr(
                                '[附件: ${title ?? name}]',
                                '[Attachment: ${title ?? name}]',
                              ),
                            AcpTextBlock(:final text) => text,
                          },
                        )
                        .join(' '),
                  if (text.isNotEmpty) text,
                ].join('\n')),
              },
            AssistantTranscriptItem(
              :final id,
              :final timestamp,
              :final thought,
              :final text,
              :final toolCalls,
            ) =>
              {
                'role': 'assistant',
                'id': id,
                'timestamp': timestamp.toUtc().toIso8601String(),
                'thought': redactSecrets(thought),
                'text': redactSecrets(text),
                'toolCalls': [
                  for (final tc in toolCalls)
                    {
                      'toolCallId': tc.toolCallId,
                      'title': redactSecrets(tc.title),
                      'kind': tc.kind.name,
                      'status': tc.status.name,
                    },
                ],
              },
          },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Parses an exported replay JSON bundle back into an immutable [ChatTranscript].
  static ChatTranscript parseReplayJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException('Invalid replay bundle: expected JSON object');
    }
    final schema = decoded['schema'];
    if (schema != schemaVersion) {
      throw FormatException('Unsupported replay schema: $schema');
    }
    final title = decoded['title'] as String?;
    final rawItems = decoded['items'];
    final items = <TranscriptItem>[];
    if (rawItems is List) {
      for (var i = 0; i < rawItems.length; i++) {
        final raw = rawItems[i];
        if (raw is! Map) continue;
        final role = raw['role'] as String?;
        final id = raw['id'] as String? ?? 'replay_$i';
        final ts = DateTime.tryParse(raw['timestamp'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        if (role == 'user') {
          items.add(
            UserTranscriptItem(
              id: id,
              timestamp: ts,
              text: raw['text'] as String? ?? '',
            ),
          );
        } else if (role == 'assistant') {
          final rawTools = raw['toolCalls'];
          final tools = <AcpToolCall>[];
          if (rawTools is List) {
            for (final t in rawTools.whereType<Map>()) {
              tools.add(AcpToolCall.fromJson(Map<String, Object?>.from(t)));
            }
          }
          items.add(
            AssistantTranscriptItem(
              id: id,
              timestamp: ts,
              thought: raw['thought'] as String? ?? '',
              text: raw['text'] as String? ?? '',
              toolCalls: tools,
            ),
          );
        }
      }
    }
    return ChatTranscript(items: items, title: title);
  }
}
