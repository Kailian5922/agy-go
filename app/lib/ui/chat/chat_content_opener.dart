import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/hosts_state.dart';
import '../../state/runtime_state.dart';
import '../../state/system_state.dart';
import '../../state/workspace_state.dart';
import '../../state/workspaces_state.dart';
import '../common/brief_notice.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import '../workspace/workspace_screen.dart';
import 'tool_format.dart';

enum ChatLinkKind {
  webUrl,
  mailto,
  tel,
  imageDataUri,
  imageFile,
  localFile,
  unsupported,
}

class ParsedChatTarget {
  const ParsedChatTarget({
    required this.kind,
    required this.raw,
    this.uri,
    this.resolvedPath,
    this.line,
    this.endLine,
    this.displayName = '',
  });

  final ChatLinkKind kind;
  final String raw;
  final Uri? uri;
  final String? resolvedPath;
  final int? line;
  final int? endLine;
  final String displayName;
}

const _kImageExtensions = <String>{
  'png',
  'jpg',
  'jpeg',
  'webp',
  'gif',
  'bmp',
  'heic',
  'heif',
  'avif',
};

const _kBinaryExtensions = <String>{
  'pdf',
  'apk',
  'zip',
  'tar',
  'gz',
  'tgz',
  'bz2',
  'xz',
  '7z',
  'rar',
  'mp4',
  'mov',
  'mkv',
  'avi',
  'webm',
  'mp3',
  'wav',
  'flac',
  'm4a',
  'ogg',
  'aac',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'epub',
  'so',
  'dex',
  'jar',
  'wasm',
  'exe',
  'dmg',
  'iso',
  'bin',
  'db',
  'sqlite',
  'ttf',
  'otf',
  'woff',
  'woff2',
};

const _kMarkdownExtensions = <String>{'md', 'markdown', 'mdx'};

final _kSchemeRe = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):');
final _kLineFragmentRe = RegExp(
  r'#L?(\d+)(?:-L?(\d+))?$',
  caseSensitive: false,
);
final _kColonLineRe = RegExp(r':(\d+)(?:-(\d+))?$');

String _extensionOf(String path) {
  final stripped = path.split('?').first.split('#').first;
  final name = stripped.split('/').last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

bool isImageFilePath(String path) =>
    _kImageExtensions.contains(_extensionOf(path));

bool isLikelyBinaryFilePath(String path) =>
    _kBinaryExtensions.contains(_extensionOf(path));

bool isMarkdownFilePath(String path) =>
    _kMarkdownExtensions.contains(_extensionOf(path));

String _basenameOf(String path) {
  final trimmed = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  final idx = trimmed.lastIndexOf('/');
  return idx >= 0 ? trimmed.substring(idx + 1) : trimmed;
}

/// Parses a chat link, file URI, or workspace path into a structured target.
ParsedChatTarget parseChatTarget(
  String rawTarget, {
  String? workspaceCwd,
  String? homePath,
}) {
  var raw = rawTarget.trim();
  if (raw.length >= 2 &&
      ((raw.startsWith('<') && raw.endsWith('>')) ||
          (raw.startsWith('"') && raw.endsWith('"')) ||
          (raw.startsWith("'") && raw.endsWith("'")) ||
          (raw.startsWith('`') && raw.endsWith('`')))) {
    raw = raw.substring(1, raw.length - 1).trim();
  }
  if (raw.isEmpty) {
    return ParsedChatTarget(kind: ChatLinkKind.unsupported, raw: rawTarget);
  }

  // Handle data:image/... URIs (e.g. inline agent images).
  if (raw.toLowerCase().startsWith('data:image/')) {
    return ParsedChatTarget(
      kind: ChatLinkKind.imageDataUri,
      raw: raw,
      displayName: '图片',
    );
  }

  // Handle bare www.* domains as https web links.
  if (raw.toLowerCase().startsWith('www.')) {
    final parsed = Uri.tryParse('https://$raw');
    if (parsed != null && parsed.host.isNotEmpty) {
      return ParsedChatTarget(
        kind: ChatLinkKind.webUrl,
        raw: raw,
        uri: parsed,
        displayName: parsed.host,
      );
    }
  }

  final schemeMatch = _kSchemeRe.firstMatch(raw);
  if (schemeMatch != null) {
    final scheme = schemeMatch.group(1)!.toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      final parsed = Uri.tryParse(raw);
      if (parsed != null && parsed.hasAuthority) {
        return ParsedChatTarget(
          kind: ChatLinkKind.webUrl,
          raw: raw,
          uri: parsed,
          displayName: parsed.host,
        );
      }
      return ParsedChatTarget(kind: ChatLinkKind.unsupported, raw: raw);
    }
    if (scheme == 'mailto') {
      final parsed = Uri.tryParse(raw);
      return parsed != null
          ? ParsedChatTarget(
              kind: ChatLinkKind.mailto,
              raw: raw,
              uri: parsed,
              displayName: parsed.path,
            )
          : ParsedChatTarget(kind: ChatLinkKind.unsupported, raw: raw);
    }
    if (scheme == 'tel') {
      final parsed = Uri.tryParse(raw);
      return parsed != null
          ? ParsedChatTarget(
              kind: ChatLinkKind.tel,
              raw: raw,
              uri: parsed,
              displayName: parsed.path,
            )
          : ParsedChatTarget(kind: ChatLinkKind.unsupported, raw: raw);
    }
    if (scheme != 'file') {
      const unsafeSchemes = <String>{
        'javascript',
        'vbscript',
        'data',
        'intent',
        'content',
        'blob',
        'about',
      };
      // Filenames with `:line` / `:start-end` suffixes (e.g. `README.md:42`,
      // `pubspec.yaml:15-20`) match RFC 3986 scheme syntax because `.` is valid
      // in scheme names; let them fall through to the file path parser.
      if (!unsafeSchemes.contains(scheme) && _kColonLineRe.hasMatch(raw)) {
        // Fall through to file path parsing below.
      } else {
        // Reject potentially unsafe schemes (javascript:, intent:, content:, etc.).
        return ParsedChatTarget(kind: ChatLinkKind.unsupported, raw: raw);
      }
    }
  }

  // File URI or local/workspace file path (optional #L10-L20 or :10-20 suffix).
  var pathPart = raw;
  int? line;
  int? endLine;

  final hashMatch = _kLineFragmentRe.firstMatch(pathPart);
  if (hashMatch != null) {
    line = int.tryParse(hashMatch.group(1) ?? '');
    endLine = int.tryParse(hashMatch.group(2) ?? '');
    pathPart = pathPart.substring(0, hashMatch.start);
  } else {
    final hashIdx = pathPart.indexOf('#');
    if (hashIdx > 0) {
      pathPart = pathPart.substring(0, hashIdx);
    }
  }

  if (pathPart.toLowerCase().startsWith('file://')) {
    pathPart = pathPart.substring('file://'.length);
    if (pathPart.toLowerCase().startsWith('localhost/')) {
      pathPart = pathPart.substring('localhost'.length);
    }
    try {
      pathPart = Uri.decodeFull(pathPart);
    } catch (_) {}
  }

  if (line == null) {
    final colonMatch = _kColonLineRe.firstMatch(pathPart);
    if (colonMatch != null) {
      line = int.tryParse(colonMatch.group(1) ?? '');
      endLine = int.tryParse(colonMatch.group(2) ?? '');
      pathPart = pathPart.substring(0, colonMatch.start);
    }
  }

  if (pathPart == '~' && homePath != null && homePath.isNotEmpty) {
    pathPart = homePath;
  } else if (pathPart.startsWith('~/') &&
      homePath != null &&
      homePath.isNotEmpty) {
    final cleanHome = homePath.endsWith('/')
        ? homePath.substring(0, homePath.length - 1)
        : homePath;
    pathPart = '$cleanHome${pathPart.substring(1)}';
  }

  var resolved = normalizeToolPath(pathPart, baseCwd: workspaceCwd);
  if (!resolved.startsWith('/') &&
      workspaceCwd != null &&
      workspaceCwd.trim().isNotEmpty) {
    resolved = normalizeToolPath(
      '${workspaceCwd.trim()}/$resolved',
      baseCwd: workspaceCwd,
    );
  }
  if (resolved.startsWith('/sdcard/')) {
    resolved = '/storage/emulated/0${resolved.substring('/sdcard'.length)}';
  } else if (resolved == '/sdcard') {
    resolved = '/storage/emulated/0';
  }

  if (resolved.isEmpty) {
    return ParsedChatTarget(kind: ChatLinkKind.unsupported, raw: raw);
  }

  final kind = isImageFilePath(resolved)
      ? ChatLinkKind.imageFile
      : ChatLinkKind.localFile;

  return ParsedChatTarget(
    kind: kind,
    raw: raw,
    resolvedPath: resolved,
    line: line,
    endLine: endLine,
    displayName: _basenameOf(resolved),
  );
}

Uint8List? decodeDataImageUri(String dataUri) {
  final comma = dataUri.indexOf(',');
  if (comma <= 0 || comma >= dataUri.length - 1) return null;
  final header = dataUri.substring(0, comma).toLowerCase();
  if (!header.startsWith('data:image/') || !header.contains(';base64')) {
    return null;
  }
  try {
    final bytes = base64Decode(dataUri.substring(comma + 1).trim());
    return bytes.isNotEmpty ? bytes : null;
  } catch (_) {
    return null;
  }
}

/// Opens any link, image, or workspace/local file tapped inside chat messages
/// or tool call cards.
Future<void> openChatTarget(
  BuildContext context,
  WidgetRef ref,
  String rawTarget, {
  String? title,
  String? workspaceCwd,
  int? line,
}) async {
  final effectiveCwd =
      workspaceCwd ?? ref.read(effectiveWorkingDirProvider);
  final homePath = ref.read(localRuntimeProvider).status.homePath;
  final target = parseChatTarget(
    rawTarget,
    workspaceCwd: effectiveCwd,
    homePath: homePath,
  );
  final effectiveLine = line ?? target.line;

  switch (target.kind) {
    case ChatLinkKind.unsupported:
      showBriefNotice(context, '暂不支持打开此链接');
      return;

    case ChatLinkKind.webUrl:
    case ChatLinkKind.mailto:
    case ChatLinkKind.tel:
      final uri = target.uri!;
      var launched = false;
      try {
        launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {}
      if (!launched) {
        try {
          launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
        } catch (_) {}
      }
      if (!launched && context.mounted) {
        await Clipboard.setData(ClipboardData(text: uri.toString()));
        if (context.mounted) {
          showBriefNotice(context, '无法调用浏览器，已复制链接');
        }
      }
      return;

    case ChatLinkKind.imageDataUri:
      final bytes = decodeDataImageUri(target.raw);
      if (bytes == null) {
        showBriefNotice(context, '图片数据无法解码');
        return;
      }
      await openChatImageBytes(
        context,
        bytes,
        title: title?.trim().isNotEmpty == true ? title : '图片预览',
      );
      return;

    case ChatLinkKind.imageFile:
      final path = target.resolvedPath!;
      final isRemote = !ref.read(hostsProvider).active.isLocal;
      if (!isRemote) {
        if (!File(path).existsSync()) {
          showBriefNotice(context, '未找到图片：${target.displayName}');
          return;
        }
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ChatImageViewerPage.file(
              filePath: path,
              title: title?.trim().isNotEmpty == true
                  ? title!
                  : target.displayName,
            ),
          ),
        );
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ChatImageViewerPage.asyncBytes(
              title: title?.trim().isNotEmpty == true
                  ? title!
                  : target.displayName,
              subtitle: path,
              loader: () =>
                  ref.read(workspaceProvider.notifier).readFileBytes(path),
            ),
          ),
        );
      }
      return;

    case ChatLinkKind.localFile:
      final path = target.resolvedPath!;
      final isRemote = !ref.read(hostsProvider).active.isLocal;
      final label = (title != null && title.trim().isNotEmpty && title != rawTarget)
          ? title.trim()
          : target.displayName;

      if (!isRemote) {
        if (Directory(path).existsSync()) {
          unawaited(ref.read(workspaceProvider.notifier).openDirectory(path));
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const WorkspaceScreen()),
          );
          return;
        }
        if (!File(path).existsSync()) {
          showBriefNotice(context, '未找到文件：${target.displayName}');
          return;
        }
        if (isLikelyBinaryFilePath(path)) {
          await _openLocalExternal(context, ref, path);
          return;
        }
      } else if (isLikelyBinaryFilePath(path)) {
        showBriefNotice(context, '远程二进制文件暂不支持内置预览：${target.displayName}');
        return;
      }

      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatFileViewerPage(
            filePath: path,
            title: label.isNotEmpty ? label : path,
            workspaceCwd: effectiveCwd,
            highlightLine: effectiveLine,
            isRemote: isRemote,
          ),
        ),
      );
      return;
  }
}

Future<void> _openLocalExternal(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    showBriefNotice(context, '当前平台不支持调用外部应用打开');
    return;
  }
  try {
    await ref.read(systemToolsProvider.notifier).openLocalFile(path);
  } on PlatformException catch (e) {
    if (context.mounted) {
      showBriefNotice(context, e.message ?? '无法调用外部应用打开此文件');
    }
  } catch (e) {
    if (context.mounted) {
      showBriefNotice(context, '打开失败：$e');
    }
  }
}

Future<void> openChatImageBytes(
  BuildContext context,
  Uint8List bytes, {
  String? title,
  String? mimeType,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChatImageViewerPage.bytes(
        bytes: bytes,
        title: title?.trim().isNotEmpty == true ? title! : '图片预览',
        mimeType: mimeType ?? 'image/png',
      ),
    ),
  );
}

Future<void> openChatImageUrl(
  BuildContext context,
  String url, {
  String? title,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChatImageViewerPage.network(
        imageUrl: url,
        title: title?.trim().isNotEmpty == true ? title! : '图片预览',
      ),
    ),
  );
}

/// Interactive rounded image widget for [GptMarkdown.imageBuilder].
///
/// Supports `https://`/`http://`, `data:image/...;base64,...`, `file://...`,
/// local workspace paths, and remote SSH SFTP image paths — and opens the
/// fullscreen zoomable [ChatImageViewerPage] on tap.
class ChatMarkdownImage extends ConsumerStatefulWidget {
  const ChatMarkdownImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.workspaceCwd,
  });

  final String imageUrl;
  final double? width;
  final double? height;
  final String? workspaceCwd;

  @override
  ConsumerState<ChatMarkdownImage> createState() => _ChatMarkdownImageState();
}

class _ChatMarkdownImageState extends ConsumerState<ChatMarkdownImage> {
  Future<Uint8List>? _remoteFuture;
  (bool, String)? _remoteKey;
  Uint8List? _cachedDataBytes;

  @override
  void initState() {
    super.initState();
    _prepareSource();
  }

  @override
  void didUpdateWidget(covariant ChatMarkdownImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.workspaceCwd != widget.workspaceCwd) {
      _prepareSource();
    }
  }

  void _prepareSource() {
    _cachedDataBytes = null;
    _remoteFuture = null;
    _remoteKey = null;
    final raw = widget.imageUrl.trim();
    if (raw.toLowerCase().startsWith('data:image/')) {
      _cachedDataBytes = decodeDataImageUri(raw);
      return;
    }
    final target = parseChatTarget(
      raw,
      workspaceCwd: widget.workspaceCwd ?? ref.read(effectiveWorkingDirProvider),
      homePath: ref.read(localRuntimeProvider).status.homePath,
    );
    _syncRemoteFuture(
      target: target,
      isRemote: !ref.read(hostsProvider).active.isLocal,
    );
  }

  void _syncRemoteFuture({
    required ParsedChatTarget target,
    required bool isRemote,
  }) {
    final resolved = target.resolvedPath;
    final shouldLoadRemote =
        isRemote &&
        resolved != null &&
        (target.kind == ChatLinkKind.imageFile ||
            target.kind == ChatLinkKind.localFile);
    if (!shouldLoadRemote) {
      _remoteKey = null;
      _remoteFuture = null;
      return;
    }
    final key = (isRemote, resolved);
    if (_remoteKey == key && _remoteFuture != null) return;
    _remoteKey = key;
    _remoteFuture = ref
        .read(workspaceProvider.notifier)
        .readFileBytes(resolved);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final cwd = widget.workspaceCwd ?? ref.watch(effectiveWorkingDirProvider);
    final homePath = ref.watch(localRuntimeProvider.select((s) => s.status.homePath));
    final isRemote = !ref.watch(hostsProvider.select((h) => h.active.isLocal));
    final target = parseChatTarget(
      widget.imageUrl,
      workspaceCwd: cwd,
      homePath: homePath,
    );
    _syncRemoteFuture(target: target, isRemote: isRemote);

    Widget buildFallback(String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.imageBroken, size: 16, color: dsh.textTertiary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.monoLabel(color: dsh.textTertiary),
            ),
          ),
        ],
      ),
    );

    Widget wrapInteractive(Widget child, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: 72,
                minHeight: 48,
                maxWidth: widget.width ?? double.infinity,
                maxHeight: widget.height ?? 280,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  child,
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.48),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Icon(
                          AppIcons.preview,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (target.kind == ChatLinkKind.imageDataUri) {
      final bytes = _cachedDataBytes;
      if (bytes == null) return buildFallback('图片数据无法解码');
      return wrapInteractive(
        Image.memory(
          bytes,
          width: widget.width,
          height: widget.height,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => buildFallback('图片无法显示'),
        ),
        () => unawaited(openChatImageBytes(context, bytes, title: '图片预览')),
      );
    }

    if (target.kind == ChatLinkKind.webUrl && target.uri != null) {
      final url = target.uri.toString();
      return wrapInteractive(
        Image.network(
          url,
          width: widget.width,
          height: widget.height,
          fit: BoxFit.contain,
          loadingBuilder: (ctx, child, progress) {
            if (progress == null) return child;
            return Container(
              height: 140,
              width: 220,
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              child: const Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          },
          errorBuilder: (_, _, _) => buildFallback(target.displayName),
        ),
        () => unawaited(openChatImageUrl(context, url, title: target.displayName)),
      );
    }

    if (target.resolvedPath case final path?) {
      if (!isRemote) {
        final file = File(path);
        if (!file.existsSync()) {
          return buildFallback('图片不存在：${target.displayName}');
        }
        return wrapInteractive(
          Image.file(
            file,
            width: widget.width,
            height: widget.height,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => buildFallback(target.displayName),
          ),
          () => unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatImageViewerPage.file(
                  filePath: path,
                  title: target.displayName,
                ),
              ),
            ),
          ),
        );
      }

      return FutureBuilder<Uint8List>(
        future: _remoteFuture,
        builder: (ctx, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Container(
              height: 120,
              width: 200,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          final bytes = snap.data;
          if (bytes == null || bytes.isEmpty) {
            return buildFallback(target.displayName);
          }
          return wrapInteractive(
            Image.memory(
              bytes,
              width: widget.width,
              height: widget.height,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => buildFallback(target.displayName),
            ),
            () => unawaited(
              openChatImageBytes(context, bytes, title: target.displayName),
            ),
          );
        },
      );
    }

    return buildFallback(widget.imageUrl);
  }
}

/// Full-screen zoomable lightbox viewer for chat images, tool screenshots,
/// and user image attachments.
class ChatImageViewerPage extends StatefulWidget {
  const ChatImageViewerPage._({
    required this.title,
    this.subtitle,
    this.bytes,
    this.filePath,
    this.imageUrl,
    this.loader,
    this.mimeType = 'image/png',
  });

  factory ChatImageViewerPage.bytes({
    required Uint8List bytes,
    String title = '图片预览',
    String mimeType = 'image/png',
  }) => ChatImageViewerPage._(
    title: title,
    bytes: bytes,
    mimeType: mimeType,
  );

  factory ChatImageViewerPage.file({
    required String filePath,
    String? title,
  }) => ChatImageViewerPage._(
    title: title ?? _basenameOf(filePath),
    subtitle: filePath,
    filePath: filePath,
  );

  factory ChatImageViewerPage.network({
    required String imageUrl,
    String title = '图片预览',
  }) => ChatImageViewerPage._(
    title: title,
    subtitle: imageUrl,
    imageUrl: imageUrl,
  );

  factory ChatImageViewerPage.asyncBytes({
    required Future<Uint8List> Function() loader,
    String title = '图片预览',
    String? subtitle,
  }) => ChatImageViewerPage._(
    title: title,
    subtitle: subtitle,
    loader: loader,
  );

  final String title;
  final String? subtitle;
  final Uint8List? bytes;
  final String? filePath;
  final String? imageUrl;
  final Future<Uint8List> Function()? loader;
  final String mimeType;

  @override
  State<ChatImageViewerPage> createState() => _ChatImageViewerPageState();
}

class _ChatImageViewerPageState extends State<ChatImageViewerPage> {
  final _transformCtrl = TransformationController();
  bool _chromeVisible = true;
  Uint8List? _loadedBytes;
  String? _loadError;
  bool _loading = false;
  TapDownDetails? _lastDoubleTapDetails;

  @override
  void initState() {
    super.initState();
    _loadedBytes = widget.bytes;
    if (widget.loader != null && _loadedBytes == null) {
      _loading = true;
      unawaited(_loadRemote());
    }
  }

  Future<void> _loadRemote() async {
    try {
      final data = await widget.loader!();
      if (!mounted) return;
      setState(() {
        _loadedBytes = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = '$e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    super.dispose();
  }

  void _toggleDoubleTapZoom(TapDownDetails details) {
    final currentScale = _transformCtrl.value.getMaxScaleOnAxis();
    if (currentScale > 1.2) {
      _transformCtrl.value = Matrix4.identity();
      return;
    }
    const targetScale = 2.6;
    final pos = details.localPosition;
    final matrix = Matrix4.identity();
    matrix.setEntry(0, 0, targetScale);
    matrix.setEntry(1, 1, targetScale);
    matrix.setEntry(0, 3, -pos.dx * (targetScale - 1));
    matrix.setEntry(1, 3, -pos.dy * (targetScale - 1));
    _transformCtrl.value = matrix;
  }

  Future<void> _shareCurrent() async {
    try {
      Uint8List? data = _loadedBytes;
      if (data == null && widget.filePath != null) {
        data = await File(widget.filePath!).readAsBytes();
      }
      if (data == null || data.isEmpty) {
        if (widget.imageUrl != null && mounted) {
          await Clipboard.setData(ClipboardData(text: widget.imageUrl!));
          if (mounted) showBriefNotice(context, '已复制图片链接');
        }
        return;
      }
      if (!mounted) return;
      final container = ProviderScope.containerOf(context, listen: false);
      final name = widget.title.contains('.')
          ? widget.title
          : '${widget.title}.png';
      await container.read(systemToolsProvider.notifier).shareBytes(
            bytes: data,
            filename: name,
            mimeType: widget.mimeType,
            title: '分享图片',
          );
    } catch (e) {
      if (mounted) showBriefNotice(context, '分享失败：$e');
    }
  }

  Future<void> _openExternal() async {
    if (widget.imageUrl != null) {
      final uri = Uri.tryParse(widget.imageUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }
    if (widget.filePath != null) {
      try {
        final container = ProviderScope.containerOf(context, listen: false);
        await container
            .read(systemToolsProvider.notifier)
            .openLocalFile(widget.filePath!);
      } catch (e) {
        if (mounted) showBriefNotice(context, '无法调用外部应用：$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top > 8 ? padding.top : 8.0;

    Widget imageBody;
    if (_loading) {
      imageBody = const Center(
        child: CircularProgressIndicator.adaptive(),
      );
    } else if (_loadError != null) {
      imageBody = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '无法加载图片：$_loadError',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    } else if (_loadedBytes != null) {
      imageBody = Image.memory(
        _loadedBytes!,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Center(
          child: Text('图片数据损坏', style: TextStyle(color: Colors.white70)),
        ),
      );
    } else if (widget.filePath != null) {
      imageBody = Image.file(
        File(widget.filePath!),
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Center(
          child: Text('无法读取图片文件', style: TextStyle(color: Colors.white70)),
        ),
      );
    } else if (widget.imageUrl != null) {
      imageBody = Image.network(
        widget.imageUrl!,
        fit: BoxFit.contain,
        loadingBuilder: (ctx, child, progress) =>
            progress == null ? child : const Center(child: CircularProgressIndicator.adaptive()),
        errorBuilder: (_, _, _) => const Center(
          child: Text('网络图片加载失败', style: TextStyle(color: Colors.white70)),
        ),
      );
    } else {
      imageBody = const SizedBox.shrink();
    }

    final canShare = _loadedBytes != null ||
        widget.filePath != null ||
        widget.imageUrl != null;
    final canOpenExternal =
        widget.imageUrl != null ||
        (widget.filePath != null &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _chromeVisible = !_chromeVisible),
              onDoubleTapDown: (d) => _lastDoubleTapDetails = d,
              onDoubleTap: () {
                final details = _lastDoubleTapDetails;
                if (details != null) {
                  _toggleDoubleTapZoom(details);
                }
              },
              child: InteractiveViewer(
                transformationController: _transformCtrl,
                minScale: 0.6,
                maxScale: 6.0,
                child: Center(child: imageBody),
              ),
            ),
            if (_chromeVisible)
              Positioned(
                top: top,
                left: 12,
                right: 12,
                height: 52,
                child: Row(
                  children: [
                    _DarkOverlayIconButton(
                      icon: AppIcons.back,
                      tooltip: '返回',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.54),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (canOpenExternal) ...[
                      const SizedBox(width: 8),
                      _DarkOverlayIconButton(
                        icon: AppIcons.openExternal,
                        tooltip: '用外部应用打开',
                        onTap: () => unawaited(_openExternal()),
                      ),
                    ],
                    if (canShare) ...[
                      const SizedBox(width: 8),
                      _DarkOverlayIconButton(
                        icon: AppIcons.share,
                        tooltip: '分享',
                        onTap: () => unawaited(_shareCurrent()),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DarkOverlayIconButton extends StatelessWidget {
  const _DarkOverlayIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.54),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: 42,
            child: Icon(icon, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// In-app previewer for text, code, and markdown files tapped from chat links
/// or tool call rows. Supports line-number highlighting (`#L123`), Markdown
/// toggle, word wrap, copy, and Android external-app handoff.
class ChatFileViewerPage extends ConsumerStatefulWidget {
  const ChatFileViewerPage({
    super.key,
    required this.filePath,
    required this.title,
    this.workspaceCwd,
    this.highlightLine,
    this.isRemote = false,
  });

  final String filePath;
  final String title;
  final String? workspaceCwd;
  final int? highlightLine;
  final bool isRemote;

  @override
  ConsumerState<ChatFileViewerPage> createState() => _ChatFileViewerPageState();
}

class _ChatFileViewerPageState extends ConsumerState<ChatFileViewerPage> {
  String? _content;
  String? _error;
  bool _loading = true;
  bool _wrapLines = true;
  late bool _renderMarkdown = isMarkdownFilePath(widget.filePath);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  static const int _maxLocalPreviewBytes = 2 * 1024 * 1024;

  Future<void> _load() async {
    try {
      final String text;
      if (widget.isRemote) {
        text = await ref
            .read(workspaceProvider.notifier)
            .readTextFile(widget.filePath);
      } else {
        final file = File(widget.filePath);
        final size = await file.length();
        if (size > _maxLocalPreviewBytes) {
          throw StateError(
            '文件过大（${(size / (1024 * 1024)).toStringAsFixed(1)} MB），内置预览最大支持 2 MB',
          );
        }
        final bytes = await file.readAsBytes();
        text = utf8.decode(bytes, allowMalformed: true);
      }
      if (!mounted) return;
      setState(() {
        _content = text;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final scheme = theme.colorScheme;
    final shownPath = displayToolPath(
      widget.filePath,
      workspaceCwd: widget.workspaceCwd,
    );
    final isMd = isMarkdownFilePath(widget.filePath);
    final canOpenExternal = !widget.isRemote &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;

    return AppPage(
      title: widget.title,
      showLargeTitle: false,
      subtitle: GestureDetector(
        onTap: () {
          Clipboard.setData(ClipboardData(text: widget.filePath));
          showBriefNotice(context, '已复制路径');
        },
        child: Text(
          widget.highlightLine != null
              ? '$shownPath:${widget.highlightLine}'
              : shownPath,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.monoLabel(color: dsh.textTertiary),
        ),
      ),
      actions: [
        if (isMd && _content != null)
          GlassIconButton(
            icon: _renderMarkdown ? AppIcons.code : AppIcons.preview,
            tooltip: _renderMarkdown ? '查看源码' : '渲染预览',
            onPressed: () =>
                setState(() => _renderMarkdown = !_renderMarkdown),
          ),
        if (!_renderMarkdown && _content != null)
          GlassIconButton(
            icon: AppIcons.wrapLines,
            tooltip: _wrapLines ? '取消自动换行' : '开启自动换行',
            onPressed: () => setState(() => _wrapLines = !_wrapLines),
          ),
        if (_content != null)
          GlassIconButton(
            icon: AppIcons.copy,
            tooltip: '复制全文',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _content!));
              showBriefNotice(context, '已复制文件内容');
            },
          ),
        if (canOpenExternal)
          GlassIconButton(
            icon: AppIcons.openExternal,
            tooltip: '用其他应用打开',
            onPressed: () =>
                unawaited(_openLocalExternal(context, ref, widget.filePath)),
          ),
      ],
      slivers: [
        if (_loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator.adaptive()),
          )
        else if (_error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.error, size: 32, color: dsh.danger),
                    const SizedBox(height: 10),
                    Text(
                      '无法预览此文件',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: dsh.textTertiary,
                      ),
                    ),
                    if (canOpenExternal) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () => unawaited(
                          _openLocalExternal(context, ref, widget.filePath),
                        ),
                        icon: const Icon(AppIcons.openExternal, size: 16),
                        label: const Text('用系统应用打开'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else if (_renderMarkdown && _content != null) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            sliver: SliverToBoxAdapter(
              child: GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: widget.filePath));
                  showBriefNotice(context, '已复制路径');
                },
                child: Text(
                  widget.highlightLine != null
                      ? '$shownPath:${widget.highlightLine}'
                      : shownPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.monoLabel(color: dsh.textTertiary),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            sliver: SliverToBoxAdapter(
              child: GlassSurface(
                tier: GlassTier.card,
                borderRadius: AppShape.radiusLg,
                padding: const EdgeInsets.all(16),
                child: SelectionArea(
                  child: GptMarkdown(
                    _content!,
                    style: AppType.chatBody(context, color: scheme.onSurface),
                    onLinkTap: (url, title) => unawaited(
                      openChatTarget(
                        context,
                        ref,
                        url,
                        title: title,
                        workspaceCwd: File(widget.filePath).parent.path,
                      ),
                    ),
                    imageBuilder: (ctx, imageUrl, w, h) => ChatMarkdownImage(
                      imageUrl: imageUrl,
                      width: w,
                      height: h,
                      workspaceCwd: File(widget.filePath).parent.path,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ] else ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            sliver: SliverToBoxAdapter(
              child: GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: widget.filePath));
                  showBriefNotice(context, '已复制路径');
                },
                child: Text(
                  widget.highlightLine != null
                      ? '$shownPath:${widget.highlightLine}'
                      : shownPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.monoLabel(color: dsh.textTertiary),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 32),
            sliver: SliverToBoxAdapter(
              child: _CodeLinesView(
                content: _content ?? '',
                wrapLines: _wrapLines,
                highlightLine: widget.highlightLine,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CodeLinesView extends StatelessWidget {
  const _CodeLinesView({
    required this.content,
    required this.wrapLines,
    this.highlightLine,
  });

  final String content;
  final bool wrapLines;
  final int? highlightLine;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final lines = content.split('\n');
    final gutterDigits = lines.length.toString().length.clamp(2, 5);

    Widget body = SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lines.length; i++)
            Container(
              color: highlightLine == i + 1
                  ? scheme.primary.withValues(alpha: 0.14)
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1.5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: gutterDigits * 8.5 + 10,
                    child: Text(
                      '${i + 1}',
                      textAlign: TextAlign.right,
                      style: AppType.monoSmall(
                        color: highlightLine == i + 1
                            ? scheme.primary
                            : dsh.textTertiary.withValues(alpha: 0.65),
                      ).copyWith(fontSize: 11.5),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (wrapLines)
                    Expanded(
                      child: Text(
                        lines[i].isEmpty ? ' ' : lines[i],
                        style: AppType.monoSmall(
                          color: dsh.codeWellFg,
                        ).copyWith(fontSize: 12.5, height: 1.5),
                      ),
                    )
                  else
                    Text(
                      lines[i].isEmpty ? ' ' : lines[i],
                      softWrap: false,
                      style: AppType.monoSmall(
                        color: dsh.codeWellFg,
                      ).copyWith(fontSize: 12.5, height: 1.5),
                    ),
                ],
              ),
            ),
        ],
      ),
    );

    if (!wrapLines) {
      body = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: IntrinsicWidth(child: body),
      );
    }

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: dsh.codeWellBg,
        shape: AppShape.outlined(dsh.codeWellBorder, radius: AppShape.md),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: body,
      ),
    );
  }
}
