import 'dart:async';
import 'dart:convert';

import 'package:acp_client/acp_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../state/system_state.dart';
import '../common/brief_notice.dart';
import '../theme/theme.dart';

/// A file explicitly delivered by the agent via the `phone_deliver_file` MCP tool.
class DeliveredFileItem {
  const DeliveredFileItem({
    required this.filename,
    required this.hostPath,
    this.originalPath = '',
    this.downloadPath,
    this.description = '',
    this.sizeBytes = 0,
    this.mimeType = '',
    this.sha256,
  });

  final String filename;
  final String hostPath;
  final String originalPath;
  final String? downloadPath;
  final String description;
  final int sizeBytes;
  final String mimeType;
  final String? sha256;

  String get effectivePath => hostPath.isNotEmpty
      ? hostPath
      : (downloadPath != null && downloadPath!.isNotEmpty)
      ? downloadPath!
      : originalPath;

  String get displayPath =>
      (downloadPath != null && downloadPath!.isNotEmpty)
      ? downloadPath!
      : (originalPath.isNotEmpty ? originalPath : hostPath);

  String get extension {
    final dot = filename.lastIndexOf('.');
    if (dot < 0 || dot == filename.length - 1) return '';
    return filename.substring(dot + 1).toLowerCase();
  }

  bool get isApk =>
      extension == 'apk' ||
      mimeType == 'application/vnd.android.package-archive';

  bool get isImage => const {
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'bmp',
  }.contains(extension);

  bool get isZip => const {'zip', 'jar'}.contains(extension);

  bool get isCsv => const {'csv', 'tsv'}.contains(extension);

  bool get isPreviewable =>
      isImage ||
      isZip ||
      isCsv ||
      const {
        'md',
        'markdown',
        'txt',
        'log',
        'json',
        'yaml',
        'yml',
        'xml',
        'html',
        'htm',
        'dart',
        'kt',
        'py',
        'sh',
        'js',
        'ts',
      }.contains(extension);

  String get badgeLabel {
    if (isApk) return 'APK';
    if (isImage) return 'IMG';
    return switch (extension) {
      'pdf' => 'PDF',
      'zip' || 'gz' || 'tar' || 'tgz' || '7z' || 'rar' => 'ZIP',
      'csv' || 'tsv' => 'CSV',
      'html' || 'htm' => 'HTML',
      'md' || 'markdown' => 'MD',
      'json' || 'yaml' || 'yml' => 'DATA',
      'mp4' || 'mov' || 'mkv' => 'VID',
      'mp3' || 'wav' || 'flac' => 'AUD',
      _ => extension.isEmpty
          ? 'FILE'
          : extension.toUpperCase().substring(0, extension.length.clamp(0, 4)),
    };
  }

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static DeliveredFileItem? tryParseJson(Object? decoded) {
    if (decoded is! Map) return null;
    if (decoded['type'] != 'agy_delivered_file') return null;
    final filename = (decoded['filename'] as String? ?? '').trim();
    final hostPath = (decoded['hostPath'] as String? ?? '').trim();
    final originalPath = (decoded['originalPath'] as String? ?? '').trim();
    if (filename.isEmpty && hostPath.isEmpty && originalPath.isEmpty) {
      return null;
    }
    final resolvedName = filename.isNotEmpty
        ? filename
        : (hostPath.isNotEmpty ? hostPath : originalPath).split('/').last;
    return DeliveredFileItem(
      filename: resolvedName,
      hostPath: hostPath,
      originalPath: originalPath,
      downloadPath: (decoded['downloadPath'] as String?)?.trim(),
      description: (decoded['description'] as String? ?? '').trim(),
      sizeBytes: (decoded['sizeBytes'] as num?)?.toInt() ?? 0,
      mimeType: (decoded['mimeType'] as String? ?? '').trim(),
      sha256: (decoded['sha256'] as String?)?.trim(),
    );
  }
}

/// Extracts deduplicated [DeliveredFileItem]s produced by `phone_deliver_file`
/// tool calls in an assistant turn.
List<DeliveredFileItem> extractDeliveredFiles(List<AcpToolCall> toolCalls) {
  final results = <DeliveredFileItem>[];
  final seen = <String>{};

  void inspectString(String text) {
    final trimmed = text.trim();
    if (!trimmed.contains('agy_delivered_file')) return;
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start < 0 || end <= start) return;
    try {
      final decoded = jsonDecode(trimmed.substring(start, end + 1));
      final item = DeliveredFileItem.tryParseJson(decoded);
      if (item != null && seen.add(item.effectivePath)) {
        results.add(item);
      }
    } catch (_) {
      // Ignore partial or non-JSON text blocks.
    }
  }

  void inspectDynamic(Object? raw) {
    if (raw == null) return;
    if (raw is String) {
      inspectString(raw);
      return;
    }
    if (raw is Map) {
      final direct = DeliveredFileItem.tryParseJson(raw);
      if (direct != null && seen.add(direct.effectivePath)) {
        results.add(direct);
        return;
      }
      for (final value in raw.values) {
        inspectDynamic(value);
      }
      return;
    }
    if (raw is List) {
      for (final elem in raw) {
        inspectDynamic(elem);
      }
    }
  }

  for (final tc in toolCalls) {
    final isDeliverCall =
        tc.title.toLowerCase().contains('deliver_file') ||
        tc.title.contains('交付文件') ||
        (tc.rawInput is Map &&
            ((tc.rawInput as Map)['path'] != null) &&
            tc.rawOutput.toString().contains('agy_delivered_file'));
    if (!isDeliverCall && !tc.rawOutput.toString().contains('agy_delivered_file')) {
      var anyContentMatch = false;
      for (final block in tc.content) {
        if (block is AcpBlockToolContent &&
            block.block is AcpTextBlock &&
            (block.block as AcpTextBlock).text.contains('agy_delivered_file')) {
          anyContentMatch = true;
          break;
        }
      }
      if (!anyContentMatch) continue;
    }
    inspectDynamic(tc.rawOutput);
    for (final block in tc.content) {
      if (block is AcpBlockToolContent && block.block is AcpTextBlock) {
        inspectString((block.block as AcpTextBlock).text);
      }
    }
  }
  return results;
}

/// Interactive Mist Glass delivery card shown inline in chat turns whenever the
/// agent delivers generated artifacts via `phone_deliver_file`.
class DeliveredFilesCard extends ConsumerStatefulWidget {
  const DeliveredFilesCard({
    super.key,
    required this.files,
    required this.onPreviewFile,
  });

  final List<DeliveredFileItem> files;
  final void Function(String path, {String? title}) onPreviewFile;

  @override
  ConsumerState<DeliveredFilesCard> createState() => _DeliveredFilesCardState();
}

class _DeliveredFilesCardState extends ConsumerState<DeliveredFilesCard> {
  final Set<String> _busyKeys = {};
  final Map<String, String> _savedPaths = {};

  Future<void> _runAction(
    String key,
    Future<void> Function() action,
  ) async {
    if (_busyKeys.contains(key)) return;
    setState(() => _busyKeys.add(key));
    try {
      await action();
    } catch (e) {
      if (mounted) showBriefNotice(context, context.tr('操作失败：$e', 'Action failed: $e'));
    } finally {
      if (mounted) setState(() => _busyKeys.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.files.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final scheme = theme.colorScheme;

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(AppIcons.download, size: 16, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                widget.files.length == 1
                    ? context.tr('交付文件', 'Delivered file')
                    : context.tr('交付文件 (${widget.files.length})', 'Delivered files (${widget.files.length})'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < widget.files.length; i++) ...[
            if (i > 0) ...[
              Divider(
                height: 18,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ],
            _buildFileRow(context, widget.files[i], theme, dsh, scheme),
          ],
        ],
      ),
    );
  }

  Widget _buildFileRow(
    BuildContext context,
    DeliveredFileItem file,
    ThemeData theme,
    DshColors dsh,
    ColorScheme scheme,
  ) {
    final badgeTint = switch (file.badgeLabel) {
      'APK' => dsh.success,
      'IMG' => scheme.tertiary,
      'ZIP' => dsh.warning,
      _ => scheme.primary,
    };
    final savedPath = _savedPaths[file.effectivePath] ?? file.downloadPath;
    final busy = _busyKeys.contains(file.effectivePath);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: badgeTint.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: badgeTint.withValues(alpha: 0.35),
                  width: 0.75,
                ),
              ),
              child: Text(
                file.badgeLabel,
                style: AppType.monoSmall(color: badgeTint).copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 10.5,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.filename,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (file.sizeBytes > 0) file.formattedSize,
                      if (file.sha256 != null && file.sha256!.length >= 12)
                        'SHA256 ${file.sha256!.substring(0, 10)}…',
                    ].join(' · '),
                    style: AppType.monoSmall(
                      color: dsh.textTertiary,
                    ).copyWith(fontSize: 11),
                  ),
                  if (file.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      file.description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                  if (savedPath != null && savedPath.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      context.tr('已存至：$savedPath', 'Saved to: $savedPath'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.monoSmall(
                        color: dsh.success,
                      ).copyWith(fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (file.isApk)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                onPressed: busy
                    ? null
                    : () => unawaited(
                        _runAction(file.effectivePath, () async {
                          await ref
                              .read(systemToolsProvider.notifier)
                              .installLocalApk(file.effectivePath);
                        }),
                      ),
                icon: const Icon(AppIcons.download, size: 15),
                label: Text(context.tr('安装 APK', 'Install APK')),
              ),
            if (file.isPreviewable)
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                onPressed: () => widget.onPreviewFile(
                  file.effectivePath,
                  title: file.filename,
                ),
                icon: const Icon(AppIcons.preview, size: 15),
                label: Text(context.tr('预览', 'Preview')),
              ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              onPressed: busy
                  ? null
                  : () => unawaited(
                      _runAction(file.effectivePath, () async {
                        await ref
                            .read(systemToolsProvider.notifier)
                            .openLocalFile(
                              file.effectivePath,
                              mimeType: file.mimeType.isEmpty
                                  ? null
                                  : file.mimeType,
                            );
                      }),
                    ),
              icon: const Icon(AppIcons.openExternal, size: 14),
              label: Text(context.tr('打开', 'Open')),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              onPressed: busy
                  ? null
                  : () => unawaited(
                      _runAction(file.effectivePath, () async {
                        final dst = await ref
                            .read(systemToolsProvider.notifier)
                            .saveFileToDownloads(
                              file.effectivePath,
                              filename: file.filename,
                            );
                        if (mounted && dst != null) {
                          setState(() => _savedPaths[file.effectivePath] = dst);
                        }
                        if (context.mounted && dst != null) {
                          showBriefNotice(
                            context,
                            context.tr('已保存至下载目录', 'Saved to Downloads'),
                          );
                        }
                      }),
                    ),
              icon: const Icon(AppIcons.download, size: 14),
              label: Text(context.tr('存到下载', 'Save')),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              onPressed: busy
                  ? null
                  : () => unawaited(
                      _runAction(file.effectivePath, () async {
                        await ref
                            .read(systemToolsProvider.notifier)
                            .shareLocalFile(
                              file.effectivePath,
                              mimeType: file.mimeType.isEmpty
                                  ? null
                                  : file.mimeType,
                              title: context.tr('分享 ${file.filename}', 'Share ${file.filename}'),
                            );
                      }),
                    ),
              icon: const Icon(AppIcons.share, size: 14),
              label: Text(context.tr('分享', 'Share')),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: file.displayPath));
                showBriefNotice(context, context.tr('已复制路径', 'Path copied'));
              },
              icon: const Icon(AppIcons.copy, size: 14),
              label: Text(context.tr('复制路径', 'Copy path')),
            ),
          ],
        ),
      ],
    );
  }
}
