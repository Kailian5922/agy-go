// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import '../../l10n/app_strings.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:acp_client/acp_client.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/chat_state.dart';
import '../../state/hosts_state.dart';
import '../../state/quota_state.dart';
import '../../state/runtime_state.dart';
import '../../state/workspaces_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'quota_card.dart';
import 'tool_format.dart';

/// Concise preview header strip for message action sheets (mirroring DSH Go's MenuTextPreview).
class MenuTextPreview extends StatelessWidget {
  MenuTextPreview({
    super.key,
    required this.text,
    this.label,
  });

  final String text;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label ?? context.tr('消息内容', 'Message'),
            style: theme.textTheme.labelSmall?.copyWith(
              color: dsh.textTertiary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            singleLine.isEmpty ? tr('（空内容）', '(empty)') : singleLine,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen free text selection page (自由选字), mirroring DSH Go's SelectTextPage.
class SelectTextPage extends StatelessWidget {
  SelectTextPage({
    super.key,
    required this.text,
    this.title,
  });

  final String text;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppPage.list(
      title: title ?? context.tr('自由选字', 'Select Text'),
      subtitle: Text(tr('长按或拖动可自由选择局部片段复制', 'Long-press or drag to select and copy part of the text')),
      actions: [
        GlassIconButton(
          icon: AppIcons.copy,
          tooltip: tr('复制全文', 'Copy all'),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            showBriefNotice(context, tr('已复制全部文字', 'Copied all text'));
          },
        ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(18),
            child: SelectableText(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 16.5,
                height: 1.7,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

const int _kMaxViewerLineChars = 2000;
const int _kIsolateParseThresholdChars = 32 * 1024;

String _capDisplayLine(String raw) {
  if (raw.isEmpty) return ' ';
  if (raw.length <= _kMaxViewerLineChars) return raw;
  return tr('${raw.substring(0, _kMaxViewerLineChars)}…（该行共 ${raw.length} 字符）', '${raw.substring(0, _kMaxViewerLineChars)}… (line has ${raw.length} chars)');
}

({List<String> lines, int maxChars}) _splitOutputText(String raw) {
  final source = raw.isEmpty ? tr('（无输出内容）', '(no output)') : raw;
  final normalized = source.contains('\r')
      ? source.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
      : source;
  final lines = normalized.split('\n');
  var maxChars = 0;
  for (final l in lines) {
    if (l.length > maxChars) {
      maxChars = l.length;
      if (maxChars >= _kMaxViewerLineChars) {
        maxChars = _kMaxViewerLineChars;
        break;
      }
    }
  }
  return (lines: lines, maxChars: maxChars);
}

/// Full-screen virtualized monospace output viewer with line-wrap toggle and copy button.
class OutputViewerPage extends StatefulWidget {
  const OutputViewerPage({
    super.key,
    required this.title,
    required this.output,
    this.subtitle,
  });

  final String title;
  final String output;
  final String? subtitle;

  @override
  State<OutputViewerPage> createState() => _OutputViewerPageState();
}

class _OutputViewerPageState extends State<OutputViewerPage> {
  bool _wrap = true;
  List<String>? _lines;
  int _maxChars = 40;
  int _parseToken = 0;

  @override
  void initState() {
    super.initState();
    _prepareLines();
  }

  @override
  void didUpdateWidget(covariant OutputViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.output != widget.output) {
      _prepareLines();
    }
  }

  void _prepareLines() {
    final token = ++_parseToken;
    final raw = widget.output;
    if (!kIsWeb && raw.length > _kIsolateParseThresholdChars) {
      _lines = null;
      unawaited(
        compute(_splitOutputText, raw).then((res) {
          if (!mounted || token != _parseToken) return;
          setState(() {
            _lines = res.lines;
            _maxChars = res.maxChars;
          });
        }),
      );
    } else {
      final res = _splitOutputText(raw);
      _lines = res.lines;
      _maxChars = res.maxChars;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final lines = _lines;
    final lineStyle = AppType.monoSmall(
      color: dsh.codeWellFg,
    ).copyWith(fontSize: 12.5, height: 1.55);
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final canvasWidth = math.max(
      viewportWidth - 32,
      _maxChars.clamp(24, _kMaxViewerLineChars) * 7.8 + 32,
    );

    Widget buildRow(int index) {
      final text = _capDisplayLine(lines![index]);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 1),
        child: _wrap
            ? Text(text, style: lineStyle)
            : Text(
                text,
                softWrap: false,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: lineStyle,
              ),
      );
    }

    return AppPage(
      title: widget.title,
      subtitle: widget.subtitle != null ? Text(widget.subtitle!) : null,
      selectableBody: lines != null && _wrap,
      actions: [
        GlassIconButton(
          icon: AppIcons.wrapLines,
          tooltip: _wrap ? tr('关闭自动换行', 'Disable word wrap') : tr('开启自动换行', 'Enable word wrap'),
          onPressed: () => setState(() => _wrap = !_wrap),
        ),
        GlassIconButton(
          icon: AppIcons.copy,
          tooltip: tr('复制输出', 'Copy output'),
          onPressed: widget.output.isEmpty
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: widget.output));
                  showBriefNotice(context, tr('已复制输出', 'Output copied'));
                },
        ),
      ],
      slivers: [
        if (lines == null)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator.adaptive()),
          )
        else if (_wrap)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            sliver: DecoratedSliver(
              decoration: ShapeDecoration(
                color: dsh.codeWellBg,
                shape: AppShape.outlined(dsh.codeWellBorder, radius: 16),
              ),
              sliver: SliverPadding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                sliver: SliverList.builder(
                  itemCount: lines.length,
                  itemBuilder: (_, index) => buildRow(index),
                ),
              ),
            ),
          )
        else
          SliverFillRemaining(
            hasScrollBody: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: dsh.codeWellBg,
                  shape: AppShape.outlined(dsh.codeWellBorder, radius: 16),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: canvasWidth,
                      child: SelectionArea(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          itemCount: lines.length,
                          itemBuilder: (_, index) => buildRow(index),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Counts logical lines in a diff side without double-counting a single trailing
/// newline and without allocating intermediate string arrays.
int countDiffLines(String? text) {
  if (text == null || text.isEmpty) return 0;
  var end = text.length;
  if (end > 0 && text.codeUnitAt(end - 1) == 0x0A) {
    end--;
    if (end > 0 && text.codeUnitAt(end - 1) == 0x0D) {
      end--;
    }
  }
  if (end == 0) return 1;
  var lines = 1;
  for (var i = 0; i < end; i++) {
    if (text.codeUnitAt(i) == 0x0A) lines++;
  }
  return lines;
}

/// Returns at most [maxLines] leading lines from [text] without splitting the
/// whole string (prevents allocating tens of thousands of strings for big diffs).
List<String> takeFirstLines(String? text, int maxLines) {
  if (text == null || text.isEmpty || maxLines <= 0) return const <String>[];
  final out = <String>[];
  var start = 0;
  final len = text.length;
  while (out.length < maxLines && start < len) {
    final nl = text.indexOf('\n', start);
    if (nl < 0) {
      final end = (len > start && text.codeUnitAt(len - 1) == 0x0D)
          ? len - 1
          : len;
      out.add(text.substring(start, end));
      break;
    }
    final end = (nl > start && text.codeUnitAt(nl - 1) == 0x0D) ? nl - 1 : nl;
    out.add(text.substring(start, end));
    start = nl + 1;
  }
  return out;
}

/// Computes actual added/removed line counts between [oldText] and [newText]
/// using O(n) common prefix/suffix trimming + line-multiset delta so whole-file
/// ACP diff payloads report real edit sizes instead of full file lengths.
({int added, int removed}) computeChangedLineCounts(
  String? oldText,
  String newText,
) {
  final oldLines = (oldText == null || oldText.isEmpty)
      ? const <String>[]
      : oldText.split('\n');
  final newLines = newText.isEmpty ? const <String>[] : newText.split('\n');
  if (oldLines.isEmpty) return (added: newLines.length, removed: 0);
  if (newLines.isEmpty) return (added: 0, removed: oldLines.length);

  var prefix = 0;
  final minLen =
      oldLines.length < newLines.length ? oldLines.length : newLines.length;
  while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
    prefix++;
  }
  if (prefix == oldLines.length && prefix == newLines.length) {
    return (added: 0, removed: 0);
  }

  var oldEnd = oldLines.length;
  var newEnd = newLines.length;
  while (oldEnd > prefix &&
      newEnd > prefix &&
      oldLines[oldEnd - 1] == newLines[newEnd - 1]) {
    oldEnd--;
    newEnd--;
  }

  final oldSliceLen = oldEnd - prefix;
  final newSliceLen = newEnd - prefix;
  if (oldSliceLen == 0) return (added: newSliceLen, removed: 0);
  if (newSliceLen == 0) return (added: 0, removed: oldSliceLen);

  // Use a line-frequency multiset for the trimmed middle region so moved or
  // unchanged interior lines don't inflate the counter.
  final counts = <String, int>{};
  for (var i = prefix; i < oldEnd; i++) {
    final l = oldLines[i];
    counts[l] = (counts[l] ?? 0) + 1;
  }
  var common = 0;
  for (var i = prefix; i < newEnd; i++) {
    final l = newLines[i];
    final c = counts[l];
    if (c != null && c > 0) {
      common++;
      counts[l] = c - 1;
    }
  }
  return (
    added: newSliceLen - common,
    removed: oldSliceLen - common,
  );
}

/// A collected file diff item shown in [DiffViewerPage].
class DiffEntry {
  const DiffEntry({
    required this.path,
    required this.newText,
    this.oldText,
    this.toolTitle,
  });

  final String path;
  final String? oldText;
  final String newText;
  final String? toolTitle;

  int get addedLines => computeChangedLineCounts(oldText, newText).added;
  int get removedLines => computeChangedLineCounts(oldText, newText).removed;

  String toUnifiedText() {
    final buf = StringBuffer()
      ..writeln('--- a/$path')
      ..writeln('+++ b/$path');
    if (oldText != null && oldText!.isNotEmpty) {
      for (final l in oldText!.split('\n')) {
        buf.writeln('-$l');
      }
    }
    if (newText.isNotEmpty) {
      for (final l in newText.split('\n')) {
        buf.writeln('+$l');
      }
    }
    return buf.toString();
  }
}

/// Collects all [DiffEntry] records produced by tool calls in [transcript].
List<DiffEntry> collectTranscriptDiffs(
  ChatTranscript transcript, {
  String? workspaceCwd,
}) {
  final out = <DiffEntry>[];
  for (final item in transcript.items) {
    if (item is! AssistantTranscriptItem) continue;
    for (final tc in item.toolCalls) {
      for (final block in tc.effectiveDiffs) {
        final rawPath = block.path.isNotEmpty
            ? block.path
            : (tc.locations.isNotEmpty ? tc.locations.first.path : tc.title);
        out.add(
          DiffEntry(
            path: displayToolPath(rawPath, workspaceCwd: workspaceCwd),
            oldText: block.oldText,
            newText: block.newText,
            toolTitle: formatToolSummary(
              tc,
              workspaceCwd: workspaceCwd,
              compact: false,
            ),
          ),
        );
      }
    }
  }
  return out;
}

sealed class _DiffDisplayRow {
  const _DiffDisplayRow();
}

class _DiffHeaderDisplayRow extends _DiffDisplayRow {
  const _DiffHeaderDisplayRow({
    required this.entryIndex,
    required this.path,
    required this.addedLines,
    required this.removedLines,
  });

  final int entryIndex;
  final String path;
  final int addedLines;
  final int removedLines;
}

class _DiffLineDisplayRow extends _DiffDisplayRow {
  const _DiffLineDisplayRow({
    required this.lineNumber,
    required this.text,
    required this.isAdded,
    required this.isLastOfEntry,
  });

  final int lineNumber;
  final String text;
  final bool isAdded;
  final bool isLastOfEntry;
}

class _DiffSpacerDisplayRow extends _DiffDisplayRow {
  const _DiffSpacerDisplayRow();
}

class _PreparedDiffPayload {
  const _PreparedDiffPayload({
    required this.rows,
    required this.totalAdd,
    required this.totalDel,
    required this.maxLineChars,
    required this.gutterDigits,
  });

  final List<_DiffDisplayRow> rows;
  final int totalAdd;
  final int totalDel;
  final int maxLineChars;
  final int gutterDigits;
}

_PreparedDiffPayload _flattenDiffEntries(
  List<({String path, String? oldText, String newText})> rawEntries,
) {
  final rows = <_DiffDisplayRow>[];
  var totalAdd = 0;
  var totalDel = 0;
  var maxLineChars = 0;
  var maxLineNumber = 1;

  for (var idx = 0; idx < rawEntries.length; idx++) {
    final e = rawEntries[idx];
    final oldRaw = e.oldText ?? '';
    final oldLines = oldRaw.isEmpty
        ? const <String>[]
        : (oldRaw.contains('\r')
            ? oldRaw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')
            : oldRaw.split('\n'));
    final newRaw = e.newText;
    final newLines = newRaw.isEmpty
        ? const <String>[]
        : (newRaw.contains('\r')
            ? newRaw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')
            : newRaw.split('\n'));
    final addCount = countDiffLines(newRaw);
    final delCount = countDiffLines(oldRaw);
    totalAdd += addCount;
    totalDel += delCount;
    if (oldLines.length > maxLineNumber) maxLineNumber = oldLines.length;
    if (newLines.length > maxLineNumber) maxLineNumber = newLines.length;

    if (idx > 0) {
      rows.add(const _DiffSpacerDisplayRow());
    }
    rows.add(
      _DiffHeaderDisplayRow(
        entryIndex: idx,
        path: e.path,
        addedLines: addCount,
        removedLines: delCount,
      ),
    );
    for (var i = 0; i < oldLines.length; i++) {
      final line = oldLines[i];
      if (line.length > maxLineChars) {
        maxLineChars = math.min(line.length, _kMaxViewerLineChars);
      }
      rows.add(
        _DiffLineDisplayRow(
          lineNumber: i + 1,
          text: line,
          isAdded: false,
          isLastOfEntry: newLines.isEmpty && i == oldLines.length - 1,
        ),
      );
    }
    for (var i = 0; i < newLines.length; i++) {
      final line = newLines[i];
      if (line.length > maxLineChars) {
        maxLineChars = math.min(line.length, _kMaxViewerLineChars);
      }
      rows.add(
        _DiffLineDisplayRow(
          lineNumber: i + 1,
          text: line,
          isAdded: true,
          isLastOfEntry: i == newLines.length - 1,
        ),
      );
    }
  }

  return _PreparedDiffPayload(
    rows: rows,
    totalAdd: totalAdd,
    totalDel: totalDel,
    maxLineChars: maxLineChars,
    gutterDigits: maxLineNumber.toString().length.clamp(2, 5),
  );
}

/// Full-screen virtualized file Diff viewer (`/diff` or per-tool diff expansion).
/// Flattens entries off the UI isolate for large diffs and renders only the
/// visible viewport lines so 20k+ line diffs open and scroll without jank.
class DiffViewerPage extends StatefulWidget {
  DiffViewerPage({
    super.key,
    required this.entries,
    String? title,
  }) : title = title ?? tr('变更 Diff', 'Changes Diff');

  factory DiffViewerPage.fromToolCall(
    AcpToolCall tc, {
    String? workspaceCwd,
  }) {
    final entries = <DiffEntry>[
      for (final block in tc.effectiveDiffs)
        DiffEntry(
          path: displayToolPath(
            block.path.isNotEmpty
                ? block.path
                : (tc.locations.isNotEmpty ? tc.locations.first.path : tc.title),
            workspaceCwd: workspaceCwd,
          ),
          oldText: block.oldText,
          newText: block.newText,
          toolTitle: formatToolSummary(
            tc,
            workspaceCwd: workspaceCwd,
            compact: false,
          ),
        ),
    ];
    final cleanTitle = formatToolSummary(
      tc,
      workspaceCwd: workspaceCwd,
      compact: false,
    );
    return DiffViewerPage(
      entries: entries,
      title: cleanTitle.isNotEmpty ? cleanTitle : tr('文件变更', 'File changes'),
    );
  }

  factory DiffViewerPage.fromTranscript(
    ChatTranscript transcript, {
    String? workspaceCwd,
  }) {
    return DiffViewerPage(
      entries: collectTranscriptDiffs(transcript, workspaceCwd: workspaceCwd),
      title: tr('本对话变更 Diff', 'Chat diff'),
    );
  }

  final List<DiffEntry> entries;
  final String title;

  @override
  State<DiffViewerPage> createState() => _DiffViewerPageState();
}

class _DiffViewerPageState extends State<DiffViewerPage> {
  bool _wrap = true;
  _PreparedDiffPayload? _payload;
  int _parseToken = 0;

  @override
  void initState() {
    super.initState();
    _prepareDiff();
  }

  @override
  void didUpdateWidget(covariant DiffViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entries != widget.entries) {
      _prepareDiff();
    }
  }

  void _prepareDiff() {
    final token = ++_parseToken;
    if (widget.entries.isEmpty) {
      _payload = const _PreparedDiffPayload(
        rows: [],
        totalAdd: 0,
        totalDel: 0,
        maxLineChars: 0,
        gutterDigits: 2,
      );
      return;
    }

    var totalChars = 0;
    final raw = <({String path, String? oldText, String newText})>[];
    for (final e in widget.entries) {
      totalChars += (e.oldText?.length ?? 0) + e.newText.length;
      raw.add((path: e.path, oldText: e.oldText, newText: e.newText));
    }

    if (!kIsWeb && totalChars > _kIsolateParseThresholdChars) {
      _payload = null;
      unawaited(
        compute(_flattenDiffEntries, raw).then((res) {
          if (!mounted || token != _parseToken) return;
          setState(() => _payload = res);
        }),
      );
    } else {
      _payload = _flattenDiffEntries(raw);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final payload = _payload;
    final totalAdd =
        payload?.totalAdd ??
        widget.entries.fold<int>(0, (s, e) => s + e.addedLines);
    final totalDel =
        payload?.totalDel ??
        widget.entries.fold<int>(0, (s, e) => s + e.removedLines);

    final gutterWidth = ((payload?.gutterDigits ?? 3) * 7.5 + 12);
    final addStyle = AppType.monoSmall(
      color: dsh.diffAddFg,
    ).copyWith(fontSize: 12, height: 1.45);
    final delStyle = AppType.monoSmall(
      color: dsh.diffDelFg,
    ).copyWith(fontSize: 12, height: 1.45);
    final addGutterStyle = AppType.monoSmall(
      color: dsh.diffAddFg.withValues(alpha: 0.55),
    ).copyWith(fontSize: 11);
    final delGutterStyle = AppType.monoSmall(
      color: dsh.diffDelFg.withValues(alpha: 0.55),
    ).copyWith(fontSize: 11);
    final addPrefixStyle = AppType.monoSmall(
      color: dsh.diffAddFg,
    ).copyWith(fontSize: 12, fontWeight: FontWeight.w700);
    final delPrefixStyle = AppType.monoSmall(
      color: dsh.diffDelFg,
    ).copyWith(fontSize: 12, fontWeight: FontWeight.w700);

    Widget buildDiffRow(_DiffDisplayRow row) {
      switch (row) {
        case _DiffSpacerDisplayRow():
          return const SizedBox(height: 14);
        case _DiffHeaderDisplayRow(
            :final entryIndex,
            :final path,
            :final addedLines,
            :final removedLines,
          ):
          return SelectionContainer.disabled(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: dsh.codeWellBg,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                border: Border(
                  top: BorderSide(color: dsh.codeWellBorder),
                  left: BorderSide(color: dsh.codeWellBorder),
                  right: BorderSide(color: dsh.codeWellBorder),
                ),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.04),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(15),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      AppIcons.diff,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.monoLabel(
                          color: scheme.onSurface,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (addedLines > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '+$addedLines',
                        style: AppType.monoLabel(color: dsh.success),
                      ),
                    ],
                    if (removedLines > 0) ...[
                      const SizedBox(width: 4),
                      Text(
                        '−$removedLines',
                        style: AppType.monoLabel(color: dsh.danger),
                      ),
                    ],
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        final entry = widget.entries[entryIndex];
                        Clipboard.setData(
                          ClipboardData(text: entry.toUnifiedText()),
                        );
                        showBriefNotice(context, tr('已复制 ${entry.path} 的 Diff', 'Copied diff for ${entry.path}'));
                      },
                      child: Icon(
                        AppIcons.copy,
                        size: 15,
                        color: dsh.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        case _DiffLineDisplayRow(
            :final lineNumber,
            :final text,
            :final isAdded,
            :final isLastOfEntry,
          ):
          final bg = isAdded ? dsh.diffAddBg : dsh.diffDelBg;
          final borderRadius = isLastOfEntry
              ? const BorderRadius.vertical(bottom: Radius.circular(16))
              : BorderRadius.zero;
          final display = _capDisplayLine(text);
          return DecoratedBox(
            decoration: BoxDecoration(
              color: dsh.codeWellBg,
              borderRadius: borderRadius,
              border: Border(
                left: BorderSide(color: dsh.codeWellBorder),
                right: BorderSide(color: dsh.codeWellBorder),
                bottom: isLastOfEntry
                    ? BorderSide(color: dsh.codeWellBorder)
                    : BorderSide.none,
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: isLastOfEntry
                    ? const BorderRadius.vertical(bottom: Radius.circular(15))
                    : BorderRadius.zero,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectionContainer.disabled(
                    child: SizedBox(
                      width: gutterWidth,
                      child: Text(
                        '$lineNumber',
                        textAlign: TextAlign.right,
                        style: isAdded ? addGutterStyle : delGutterStyle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SelectionContainer.disabled(
                    child: Text(
                      isAdded ? '+' : '-',
                      style: isAdded ? addPrefixStyle : delPrefixStyle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _wrap
                        ? Text(
                            display,
                            style: isAdded ? addStyle : delStyle,
                          )
                        : Text(
                            display,
                            softWrap: false,
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            style: isAdded ? addStyle : delStyle,
                          ),
                  ),
                ],
              ),
            ),
          );
      }
    }

    final viewportWidth = MediaQuery.sizeOf(context).width;
    final noWrapCanvasWidth = math.max(
      viewportWidth - 32,
      gutterWidth +
          44 +
          (payload?.maxLineChars ?? 40).clamp(24, _kMaxViewerLineChars) * 7.6 +
          24,
    );

    return AppPage(
      title: widget.title,
      selectableBody: payload != null && payload.rows.isNotEmpty && _wrap,
      subtitle: widget.entries.isEmpty
          ? Text(tr('当前对话暂未记录文件 Diff', 'No file diffs recorded in this chat yet'))
          : Text(
              tr('${widget.entries.length} 处文件变更  +$totalAdd / −$totalDel', '${widget.entries.length} file changes  +$totalAdd / −$totalDel'),
              style: AppType.monoLabel(color: dsh.textTertiary),
            ),
      actions: [
        GlassIconButton(
          icon: AppIcons.wrapLines,
          tooltip: _wrap ? tr('关闭自动换行', 'Disable word wrap') : tr('开启自动换行', 'Enable word wrap'),
          onPressed: () => setState(() => _wrap = !_wrap),
        ),
        GlassIconButton(
          icon: AppIcons.copy,
          tooltip: tr('复制全部 Diff', 'Copy all diffs'),
          onPressed: widget.entries.isEmpty
              ? null
              : () {
                  final text = widget.entries
                      .map((e) => e.toUnifiedText())
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: text));
                  showBriefNotice(context, tr('已复制 Diff 文本', 'Diff text copied'));
                },
        ),
      ],
      slivers: [
        if (widget.entries.isEmpty)
          SliverToBoxAdapter(
            child: EmptyView(
              icon: AppIcons.diff,
              title: tr('还没有文件变更', 'No file changes yet'),
              message: tr('当 Antigravity 修改或创建工作区文件时，所有差异会自动汇总到这里。', 'When Antigravity edits or creates workspace files, all differences are collected here automatically.'),
            ),
          )
        else if (payload == null)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator.adaptive()),
          )
        else if (_wrap)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            sliver: SliverList.builder(
              itemCount: payload.rows.length,
              itemBuilder: (_, index) => buildDiffRow(payload.rows[index]),
            ),
          )
        else
          SliverFillRemaining(
            hasScrollBody: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: noWrapCanvasWidth,
                  child: SelectionArea(
                    child: ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: payload.rows.length,
                      itemBuilder: (_, index) =>
                          buildDiffRow(payload.rows[index]),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Formats token counts cleanly (`999` / `8.4K` / `128K` / `1.05M`), matching DSH Go.
String formatContextTokens(int n) {
  String trimZeros(String text) {
    if (!text.contains('.')) return text;
    var end = text.length;
    while (text[end - 1] == '0') {
      end--;
    }
    if (text[end - 1] == '.') end--;
    return text.substring(0, end);
  }

  final sign = n < 0 ? '-' : '';
  final value = n.abs();
  if (value < 1000) return '$sign$value';
  if (value < 1000000) {
    final k = value / 1000;
    final text = trimZeros(k >= 100 ? k.toStringAsFixed(0) : k.toStringAsFixed(1));
    if (text != '1000') return '$sign${text}K';
  }
  return '$sign${trimZeros((value / 1000000).toStringAsFixed(2))}M';
}

/// Formats context fill ratio (`<1%` when >0 and <1%, otherwise `12%`).
String formatContextPercent(double fraction) {
  if (fraction > 0 && fraction < 0.01) return '<1%';
  return '${(fraction * 100).round()}%';
}

/// Context usage color: <60% primary, 60–85% warning, >85% danger.
Color contextUsageTone(BuildContext context, double fraction) {
  final dsh = DshColors.of(context);
  if (fraction > 0.85) return dsh.danger;
  if (fraction >= 0.6) return dsh.warning;
  return Theme.of(context).colorScheme.primary;
}

/// Compact DSH Go-style context usage ring + percentage rendered beside the
/// send button in [ComposerBar]. Tapping opens [showContextUsageSheet].
class ContextRing extends StatelessWidget {
  const ContextRing({super.key, required this.fraction, this.onTap});

  final double fraction;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tone = contextUsageTone(context, fraction);
    final pct = formatContextPercent(fraction);
    return Tooltip(
      message: tr('上下文已用 $pct，点击查看详情', 'Context $pct used, tap for details'),
      child: Semantics(
        button: onTap != null,
        label: tr('上下文已用 $pct，查看用量', 'Context $pct used, view usage'),
        excludeSemantics: true,
        onTap: onTap,
        child: InkResponse(
          onTap: onTap,
          radius: 26,
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: const Size.square(15),
                    painter: _ContextRingPainter(
                      fraction: fraction,
                      track: colors.onSurface.withValues(alpha: 0.12),
                      fill: tone,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    pct,
                    style: AppType.monoLabel(
                      color: fraction >= 0.6
                          ? tone
                          : DshColors.of(context).textTertiary,
                      weight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ContextRingPainter extends CustomPainter {
  const _ContextRingPainter({
    required this.fraction,
    required this.track,
    required this.fill,
  });

  final double fraction;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.2;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 6.283185307179586, false, paint..color = track);
    final clamped = fraction.clamp(0.0, 1.0);
    final sweep = (clamped < 0.02 ? 0.02 : clamped) * 6.283185307179586;
    canvas.drawArc(rect, -1.5707963267948966, sweep, false, paint..color = fill);
  }

  @override
  bool shouldRepaint(_ContextRingPainter old) =>
      old.fraction != fraction || old.track != track || old.fill != fill;
}

/// Context, Subscription Quota & Token Usage sheet (`/context`, `/usage`, `/quota`) with 1-tap `/compact`.
Future<void> showContextUsageSheet(BuildContext context, WidgetRef ref) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => const _ContextUsageSheetBody(),
  );
}

class _ContextUsageSheetBody extends ConsumerStatefulWidget {
  const _ContextUsageSheetBody();

  @override
  ConsumerState<_ContextUsageSheetBody> createState() =>
      _ContextUsageSheetBodyState();
}

class _ContextUsageSheetBodyState
    extends ConsumerState<_ContextUsageSheetBody> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(quotaProvider.notifier).ensureLoaded());
    });
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatProvider);
    final hosts = ref.watch(hostsProvider);
    final runtime = ref.watch(localRuntimeProvider).status;
    final usage = chat.transcript.usage;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);

    final used = usage?.effectiveUsedTokens;
    final limit = usage?.sizeTokens;
    final ratio = (used != null && limit != null && limit > 0)
        ? (used / limit).clamp(0.0, 1.0)
        : null;
    final toolCount = chat.transcript.items
        .whereType<AssistantTranscriptItem>()
        .fold<int>(0, (s, item) => s + item.toolCalls.length);
    final diffCount = collectTranscriptDiffs(chat.transcript).length;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(tr('额度与上下文', 'Quota & context')),
            const QuotaOverviewSection(),
            const SizedBox(height: 12),
            if (ratio != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          tr('上下文窗口占用', 'Context window usage'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: dsh.textTertiary,
                          ),
                        ),
                        Text(
                          '${formatContextTokens(used!)} / ${formatContextTokens(limit!)} (${formatContextPercent(ratio)})',
                          style: AppType.monoLabel(
                            color: contextUsageTone(context, ratio),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: ratio,
                        minHeight: 7,
                        backgroundColor: scheme.onSurface.withValues(
                          alpha: 0.08,
                        ),
                        color: contextUsageTone(context, ratio),
                      ),
                    ),
                  ],
                ),
              ),
            SheetGroup(
              title: tr('会话统计', 'Session stats'),
              children: [
                InfoRow(
                  label: tr('消息 / 工具调用', 'Messages / tool calls'),
                  value: tr('${chat.transcript.items.length} 条 · $toolCount 次工具', '${chat.transcript.items.length} items · $toolCount tool calls'),
                ),
                if (used != null)
                  InfoRow(
                    label: tr('已用上下文', 'Context used'),
                    value: limit != null && limit > 0
                        ? '${formatContextTokens(used)} / ${formatContextTokens(limit)}'
                        : formatContextTokens(used),
                    mono: true,
                  )
                else
                  InfoRow(
                    label: tr('上下文用量', 'Context usage'),
                    value: tr('等待引擎返回用量数据', 'Waiting for the engine to return usage data'),
                  ),
                if (usage?.inputTokens != null)
                  InfoRow(
                    label: tr('本轮输入', 'Input this turn'),
                    value: formatContextTokens(usage!.inputTokens!),
                    mono: true,
                  ),
                if (usage?.outputTokens != null)
                  InfoRow(
                    label: tr('本轮输出', 'Output this turn'),
                    value: formatContextTokens(usage!.outputTokens!),
                    mono: true,
                  ),
                if (usage?.thoughtTokens != null && usage!.thoughtTokens! > 0)
                  InfoRow(
                    label: tr('本轮思考', 'Thinking this turn'),
                    value: formatContextTokens(usage.thoughtTokens!),
                    mono: true,
                  ),
                if (usage?.cachedReadTokens != null &&
                    usage!.cachedReadTokens! > 0)
                  InfoRow(
                    label: tr('缓存命中', 'Cache hits'),
                    value: formatContextTokens(usage.cachedReadTokens!),
                    mono: true,
                  ),
                if (usage?.costAmount != null)
                  InfoRow(
                    label: tr('估算费用', 'Estimated cost'),
                    value:
                        '${usage!.costAmount!.toStringAsFixed(4)} ${usage.costCurrency ?? ''}'
                            .trim(),
                    mono: true,
                  ),
                InfoRow(
                  label: tr('工作区目录', 'Workspace folders'),
                  value: displayWorkspacePath(
                    chat.sessionCwd ?? ref.read(effectiveWorkingDirProvider),
                    local: hosts.active.isLocal,
                    homePath: runtime.homePath,
                    storageRoot: runtime.phoneStoragePath,
                  ),
                  mono: true,
                ),
                if (chat.additionalDirectories.isNotEmpty)
                  InfoRow(
                    label: tr('额外挂载目录', 'Extra mounted folders'),
                    value: tr('${chat.additionalDirectories.length} 个', '${chat.additionalDirectories.length}'),
                  ),
              ],
            ),
            SheetGroup(
              title: tr('快捷操作', 'Quick actions'),
              children: [
                ListPageRow(
                  icon: AppIcons.compact,
                  title: tr('立即压缩上下文 (/compact)', 'Compact context now (/compact)'),
                  subtitle: tr('让 Antigravity 总结前文以释放上下文空间', 'Have Antigravity summarize earlier text to free context space'),
                  onTap: chat.sessionId == null
                      ? null
                      : () {
                          Navigator.of(context).pop();
                          unawaited(
                            ref.read(chatProvider.notifier).send('/compact'),
                          );
                        },
                ),
                if (diffCount > 0)
                  ListPageRow(
                    icon: AppIcons.diff,
                    title: tr('查看本对话变更 Diff', 'View this chat\'s diff'),
                    value: tr('$diffCount 处', '$diffCount'),
                    onTap: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => DiffViewerPage.fromTranscript(
                            chat.transcript,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
