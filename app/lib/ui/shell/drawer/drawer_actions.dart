// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_strings.dart';
import '../../../state/chat_state.dart';
import '../../../state/drawer_view_state.dart';
import '../../../state/hosts_state.dart';
import '../../../state/sessions_state.dart';
import '../../common/app_dialog.dart';
import '../../common/brief_notice.dart';
import '../../theme/theme.dart';
import '../session_search_page.dart' show showSessionSearch;
import 'folder_sheets.dart';

void _toast(
  ScaffoldMessengerState? messenger,
  String text, {
  String? undoLabel,
  VoidCallback? onUndo,
}) {
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(text),
      persist: false,
      action: onUndo == null
          ? null
          : SnackBarAction(
              label: undoLabel ?? tr('撤销', 'Undo'),
              onPressed: onUndo,
            ),
    ),
  );
}

/// 「对话列表」: the sheet, then what was picked in it.
Future<void> openDrawerViewOptions(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onClose,
}) async {
  final action = await showDrawerViewSheet(context);
  if (!context.mounted || action == null) return;
  switch (action) {
    case DrawerViewAction.archived:
      final sessionId = await showSessionSearch(context, archivedOnly: true);
      if (sessionId == null || !context.mounted) return;
      ref.read(sessionsProvider.notifier).selectSession(sessionId);
      onClose?.call();
    case DrawerViewAction.newFolder:
      await createFolderFlow(context, ref);
    case DrawerViewAction.manageFolders:
      await showManageFolders(
        context,
        onEdit: (folder) => editFolderFlow(context, ref, folder),
      );
    case DrawerViewAction.select:
      ref.read(drawerSelectionProvider.notifier).start();
    case DrawerViewAction.cleanEmpty:
      await cleanEmptySessionsFlow(context, ref);
  }
}

/// Finds and permanently cleans all empty `Untitled Conversation` sessions (0 messages)
/// across both AGY Go's list and on-disk `agy` / official Web UI storage.
Future<int> cleanEmptySessionsFlow(BuildContext context, WidgetRef ref) async {
  final chat = ref.read(chatProvider);
  final busyIds = {
    ...chat.runningSessionIds,
    if (chat.draftSessionId != null) chat.draftSessionId!,
  };
  final messenger = ScaffoldMessenger.maybeOf(context);
  final candidateIds = await ref
      .read(sessionsProvider.notifier)
      .discoverEmptyConversationIds(busyIds: busyIds);
  if (!context.mounted) return 0;
  if (candidateIds.isEmpty) {
    _toast(
      messenger,
      context.tr('没有发现未发消息的空对话', 'No empty chats found'),
    );
    return 0;
  }
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(
        d.tr(
          '清理 ${candidateIds.length} 个空对话？',
          'Clean ${candidateIds.length} empty chats?',
        ),
      ),
      content: Text(
        d.tr(
          '已扫描应用列表与本机 agy / 官方网页版磁盘记录，共发现 ${candidateIds.length} 个未发消息的空会话（Untitled Conversation）。有实际对话内容、置顶或正在运行的会话会被自动跳过保护。',
          'Scanned app list and local agy / Web UI records and found ${candidateIds.length} empty Untitled Conversations. Non-empty, pinned, or running chats are protected.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d, false),
          child: Text(d.tr('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(d, true),
          child: Text(d.tr('立即清理', 'Clean Now')),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return 0;

  final res = await ref
      .read(sessionsProvider.notifier)
      .cleanEmptySessions(busyIds: busyIds, candidateIds: candidateIds);
  if (!context.mounted) return res.cleanedCount;
  if (res.cleanedCount > 0) {
    final skipNote = res.skippedNonEmpty > 0
        ? context.tr(
            '（已自动跳过 ${res.skippedNonEmpty} 个含历史记录的对话）',
            ' (skipped ${res.skippedNonEmpty} with history)',
          )
        : '';
    final rcNote = res.restartedRemoteControl
        ? context.tr('，已自动刷新网页版隧道', ', refreshed web tunnel')
        : '';
    _toast(
      messenger,
      context.tr(
        '已清理 ${res.cleanedCount} 个空对话$skipNote$rcNote',
        'Cleaned ${res.cleanedCount} empty chats$skipNote$rcNote',
      ),
    );
  } else if (res.skippedNonEmpty > 0) {
    _toast(
      messenger,
      context.tr(
        '检测到这些会话包含实际历史记录，已全部保留',
        'These chats contain message history and were all kept',
      ),
    );
  } else {
    _toast(
      messenger,
      context.tr('没有可清理的空对话', 'No empty chats to clean'),
    );
  }
  return res.cleanedCount;
}

/// 新建文件夹, filing [sessionIds] into it. Returns the new folder's id.
Future<String?> createFolderFlow(
  BuildContext context,
  WidgetRef ref, {
  List<String> sessionIds = const [],
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final owner = container.read(hostsProvider).active;
  var retired = false;
  final subscription = container.listen(
    hostsProvider.select((h) => h.active),
    (_, next) {
      if (next != owner) retired = true;
    },
  );
  bool owned() => !retired && !subscription.closed;
  try {
    final view = ref.read(drawerViewProvider.notifier);
    final draft = await showFolderEditor(
      context,
      takenNames: ref.read(drawerViewProvider).folders.map((f) => f.name),
    );
    if (!context.mounted || draft == null || !owned()) return null;
    return await view.createFolder(
      draft.name,
      tint: draft.tint,
      emoji: draft.emoji,
      sessionIds: sessionIds,
      isCurrent: owned,
    );
  } finally {
    subscription.close();
  }
}

/// 编辑 a folder's name and mark.
Future<void> editFolderFlow(
  BuildContext context,
  WidgetRef ref,
  DrawerFolder folder,
) async {
  final view = ref.read(drawerViewProvider.notifier);
  final draft = await showFolderEditor(
    context,
    initial: folder,
    takenNames: ref
        .read(drawerViewProvider)
        .folders
        .where((f) => f.id != folder.id)
        .map((f) => f.name),
  );
  if (draft == null) return;
  await view.updateFolder(
    folder.id,
    name: draft.name,
    tint: () => draft.tint,
    emoji: () => draft.emoji,
  );
}

/// Long press on a folder: start a chat inside it, edit, or delete (with undo).
Future<void> folderActionsFlow(
  BuildContext context,
  WidgetRef ref,
  DrawerFolder folder, {
  VoidCallback? onNewChat,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final owner = container.read(hostsProvider).active;
  var retired = false;
  final subscription = container.listen(
    hostsProvider.select((h) => h.active),
    (_, next) {
      if (next != owner) retired = true;
    },
  );
  bool owned() => !retired && !subscription.closed;
  Future<void>? undo;
  try {
    final action = await showFolderActionSheet(context, folder);
    if (!context.mounted || action == null || !owned()) return;
    switch (action) {
      case FolderAction.newChat:
        if (ref.read(drawerViewProvider).byId(folder.id) == null) return;
        ref.read(pendingSessionFolderProvider.notifier).select(folder.id);
        ref.read(chatProvider.notifier).startNewChat();
        onNewChat?.call();
      case FolderAction.edit:
        await editFolderFlow(context, ref, folder);
      case FolderAction.delete:
        final messenger = ScaffoldMessenger.maybeOf(context);
        final view = ref.read(drawerViewProvider.notifier);
        final removed = await view.deleteFolder(folder.id, isCurrent: owned);
        if (removed == null || !owned() || messenger == null || !messenger.mounted) {
          return;
        }
        final notice = messenger.showUndoNotice(
          tr('已删除文件夹「${folder.name}」', 'Deleted folder "${folder.name}"'),
          undoLabel: tr('撤销', 'Undo'),
          window: const Duration(seconds: 4),
          onUndo: () {
            if (!owned()) return;
            undo = view.restoreFolder(removed.$1, removed.$2, isCurrent: owned);
          },
        );
        await notice.closed;
        await undo;
    }
  } finally {
    subscription.close();
  }
}

/// 移到文件夹 for [ids] (one row, or multi-select). Ends multi-select once moved.
Future<void> moveToFolderFlow(
  BuildContext context,
  WidgetRef ref,
  List<String> ids,
) async {
  if (ids.isEmpty) return;
  final view = ref.read(drawerViewProvider);
  final viewNotifier = ref.read(drawerViewProvider.notifier);
  final selection = ref.read(drawerSelectionProvider.notifier);
  final folderOf = view.folderOf;
  final homes = {for (final id in ids) folderOf[id]};
  final listed = {
    for (final s in ref.read(drawerScopeProvider).sessions) s.sessionId,
  };
  final pick = await showMoveToFolderSheet(
    context,
    folders: view.folders,
    counts: {
      for (final f in view.folders)
        f.id: f.sessionIds.where(listed.contains).length,
    },
    currentFolder: homes.length == 1 ? homes.first : null,
    anyFiled: homes.any((h) => h != null),
  );
  if (!context.mounted || pick == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  String? target;
  switch (pick) {
    case PickFolder(:final folderId):
      target = folderId;
    case PickNoFolder():
      target = null;
    case PickNewFolder():
      final before = {for (final id in ids) id: folderOf[id]};
      final id = await createFolderFlow(context, ref, sessionIds: ids);
      if (id == null) return;
      selection.end();
      final name = ref.read(drawerViewProvider).byId(id)?.name ?? '';
      _toast(
        messenger,
        tr('已移至「$name」', 'Moved to "$name"'),
        onUndo: () => viewNotifier.restoreAssignments(before),
      );
      return;
  }
  final previous = await viewNotifier.moveSessions(ids, target);
  selection.end();
  final name = target == null
      ? null
      : ref.read(drawerViewProvider).byId(target)?.name;
  _toast(
    messenger,
    name == null
        ? tr('已移出文件夹', 'Removed from folder')
        : tr('已移至「$name」', 'Moved to "$name"'),
    onUndo: () => viewNotifier.restoreAssignments(previous),
  );
}

/// Bulk 置顶: pins the chosen conversations, or unpins when all are pinned.
Future<void> pinSelectionFlow(BuildContext context, WidgetRef ref) async {
  final chosen = ref.read(drawerSelectionProvider);
  final ids = chosen?.toList() ?? const <String>[];
  if (ids.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final sessionsNotifier = ref.read(sessionsProvider.notifier);
  final pinned = ref.read(sessionsProvider).pinnedIds.toSet();
  final unpin = ids.every(pinned.contains);
  await sessionsNotifier.batchSetPinned(ids.toSet(), !unpin);
  ref.read(drawerSelectionProvider.notifier).end();
  messenger?.showBriefNotice(
    unpin
        ? tr('已取消置顶 ${ids.length} 个对话', 'Unpinned ${ids.length} chats')
        : tr('已置顶 ${ids.length} 个对话', 'Pinned ${ids.length} chats'),
  );
}

/// Archive one or more conversations with a 4-second undo notice.
Future<void> archiveSessionsFlow(
  BuildContext context,
  WidgetRef ref,
  List<String> ids, {
  String? singleTitle,
}) async {
  if (ids.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final sessionsNotifier = ref.read(sessionsProvider.notifier);
  final idSet = ids.toSet();
  await sessionsNotifier.batchArchive(idSet, true);
  final label = ids.length == 1 && singleTitle != null
      ? tr('已归档「$singleTitle」', 'Archived "$singleTitle"')
      : tr('已归档 ${ids.length} 个对话', 'Archived ${ids.length} chats');
  messenger?.showUndoNotice(
    label,
    undoLabel: tr('撤销', 'Undo'),
    window: const Duration(seconds: 4),
    onUndo: () => unawaited(sessionsNotifier.batchArchive(idSet, false)),
  );
}

/// Bulk 归档 for multi-select.
Future<void> archiveSelectionFlow(BuildContext context, WidgetRef ref) async {
  final ids = ref.read(drawerSelectionProvider)?.toList() ?? const <String>[];
  if (ids.isEmpty) return;
  await archiveSessionsFlow(context, ref, ids);
  ref.read(drawerSelectionProvider.notifier).end();
}

/// Permanent deletion with confirmation dialog (single or multi-select).
Future<bool> deleteSessionsFlow(
  BuildContext context,
  WidgetRef ref,
  List<String> ids, {
  String? singleTitle,
}) async {
  if (ids.isEmpty) return false;
  final title = ids.length == 1 && singleTitle != null
      ? context.tr('删除「$singleTitle」？', 'Delete "$singleTitle"?')
      : context.tr('删除 ${ids.length} 个对话？', 'Delete ${ids.length} chats?');
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: Text(
        d.tr(
          '删除后无法撤销，所选对话将从列表移除。',
          'This cannot be undone. Selected chats will be removed from the list.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d, false),
          child: Text(d.tr('取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: DshColors.of(d).danger,
            foregroundColor: DshColors.of(d).onDanger,
          ),
          onPressed: () => Navigator.pop(d, true),
          child: Text(d.tr('删除', 'Delete')),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final idSet = ids.toSet();
  await ref.read(sessionsProvider.notifier).batchDelete(idSet);
  await ref.read(drawerViewProvider.notifier).forgetSessions(idSet);
  if (context.mounted) {
    showBriefNotice(
      context,
      ids.length == 1
          ? context.tr('已删除对话', 'Chat deleted')
          : context.tr('已删除 ${ids.length} 个对话', 'Deleted ${ids.length} chats'),
    );
  }
  return true;
}

Future<void> deleteSelectionFlow(BuildContext context, WidgetRef ref) async {
  final ids = ref.read(drawerSelectionProvider)?.toList() ?? const <String>[];
  if (ids.isEmpty) return;
  final deleted = await deleteSessionsFlow(context, ref, ids);
  if (deleted) {
    ref.read(drawerSelectionProvider.notifier).end();
  }
}
