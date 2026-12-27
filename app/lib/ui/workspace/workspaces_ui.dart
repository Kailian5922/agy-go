// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../runtime/runtime_models.dart';
import '../../state/chat_state.dart';
import '../../state/connection_state.dart';
import '../../state/drawer_view_state.dart';
import '../../state/hosts_state.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../../state/workspace_state.dart';
import '../../state/workspaces_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/breadcrumb_row.dart';
import '../common/brief_notice.dart';
import '../common/empty_view.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../common/liquid_controls.dart';
import '../common/row_marks.dart';
import '../common/sheet_navigator.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'workspace_screen.dart';

/// Prompts the user for a single line of text (rename workspace, new folder, manual path).
Future<String?> showTextPromptDialog(
  BuildContext context, {
  required String title,
  String? caption,
  String initial = '',
  String? hint,
  String? confirmLabel,
  bool mono = false,
  String? Function(String)? validate,
}) {
  return showAppDialog<String>(
    context: context,
    builder: (_) => _TextPromptDialog(
      title: title,
      caption: caption,
      initial: initial,
      hint: hint,
      confirmLabel: confirmLabel ?? context.tr('确定', 'OK'),
      mono: mono,
      validate: validate,
    ),
  );
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    this.caption,
    required this.initial,
    this.hint,
    required this.confirmLabel,
    required this.mono,
    this.validate,
  });

  final String title;
  final String? caption;
  final String initial;
  final String? hint;
  final String confirmLabel;
  final bool mono;
  final String? Function(String)? validate;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _ctrl.text.trim();
    final err = widget.validate?.call(v);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.caption != null) ...[
            Text(
              widget.caption!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: DshColors.of(context).textTertiary,
              ),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _ctrl,
            autofocus: true,
            style: widget.mono ? AppType.mono(size: 13.5) : null,
            decoration: InputDecoration(
              hintText: widget.hint,
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

IconData _iconForStoragePreset(PhoneStoragePreset preset) => switch (preset.id) {
  'phone-storage' => AppIcons.phoneStorage,
  _ => AppIcons.folder,
};

/// Ensures Android shared storage permission is granted and phone storage mounting is on.
///
/// Mirrors DSH Go's permission flow: requests classic READ/WRITE_EXTERNAL_STORAGE first
/// (honoured under targetSdk 28 legacy mode), and falls back to Android 11+ "All files
/// access" settings if the OEM restricts legacy storage.
Future<bool> ensurePhoneStorageMounted(
  BuildContext context,
  WidgetRef ref,
) async {
  final runtimeNotifier = ref.read(localRuntimeProvider.notifier);
  await runtimeNotifier.refreshStorage();
  var storage = ref.read(localRuntimeProvider).storage;
  if (!storage.granted) {
    storage = await runtimeNotifier.requestStorage();
  }
  if (!storage.granted &&
      (storage.needsAllFilesFallback || storage.supportsAllFilesAccess)) {
    final opened = await runtimeNotifier.openAllFilesAccess();
    if (context.mounted) {
      showBriefNotice(
        context,
        opened
            ? context.tr(
                '请在系统设置开启「所有文件访问权限」后返回，将自动完成挂载',
                'Enable "All files access" in Settings and return to mount',
              )
            : context.tr(
                '请先在系统设置中授予手机存储访问权限',
                'Grant storage permission in Settings first',
              ),
      );
    }
    return false;
  }
  if (!storage.granted) {
    if (context.mounted) {
      showBriefNotice(
        context,
        context.tr(
          '未获取手机存储权限，无法挂载本机目录',
          'Storage permission denied; cannot mount directory',
        ),
      );
    }
    return false;
  }
  if (!ref.read(settingsProvider).phoneStorage) {
    await runtimeNotifier.setPhoneStorage(true);
  }
  return true;
}

/// Opens the DSH Go-style 2-step folder picker (Locations sheet -> Directory browser)
/// and registers the chosen folder as a mounted workspace on the active host.
Future<WorkspaceItem?> addWorkspaceFlow(BuildContext context, WidgetRef ref) async {
  final path = await showDirectoryPicker(
    context,
    title: context.tr('添加工作区', 'Add workspace'),
    confirmLabel: context.tr('添加', 'Add'),
  );
  if (path == null || !context.mounted) return null;
  final ws = await ref.read(workspacesProvider.notifier).add(path);
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showBriefNotice(
      context.tr(
        '已添加工作区「${ws.displayTitle}」',
        'Added workspace "${ws.displayTitle}"',
      ),
    );
  }
  return ws;
}

Future<String?> showDirectoryPicker(
  BuildContext context, {
  String? title,
  String? confirmLabel,
}) {
  return showAppSheet<String>(
    context,
    isScrollControlled: true,
    builder: (_) => _DirectoryLocationsSheet(
      title: title ?? context.tr('选择文件夹', 'Choose folder'),
      confirmLabel: confirmLabel ?? context.tr('选择', 'Select'),
    ),
  );
}

class _DirectoryLocationsSheet extends ConsumerStatefulWidget {
  const _DirectoryLocationsSheet({
    required this.title,
    required this.confirmLabel,
  });

  final String title;
  final String confirmLabel;

  @override
  ConsumerState<_DirectoryLocationsSheet> createState() =>
      _DirectoryLocationsSheetState();
}

class _DirectoryLocationsSheetState
    extends ConsumerState<_DirectoryLocationsSheet> {
  late final AppLifecycleListener _lifecycle;
  String? _pendingBrowsePath;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_handleResume()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(localRuntimeProvider.notifier).refreshStorage());
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _handleResume() async {
    await ref.read(localRuntimeProvider.notifier).refreshStorage();
    if (!mounted) return;
    final pending = _pendingBrowsePath;
    if (pending != null && ref.read(localRuntimeProvider).storage.granted) {
      _pendingBrowsePath = null;
      if (!ref.read(settingsProvider).phoneStorage) {
        await ref.read(localRuntimeProvider.notifier).setPhoneStorage(true);
      }
      if (mounted) await _browse(pending);
    }
  }

  Future<void> _browse(String startPath) async {
    final navigator = Navigator.of(context);
    final picked = await navigator.push<String>(
      MaterialPageRoute<String>(
        builder: (_) => DirectoryBrowserPage(
          startPath: startPath,
          confirmLabel: widget.confirmLabel,
        ),
      ),
    );
    if (picked != null && navigator.mounted) {
      navigator.pop(picked);
    }
  }

  Future<void> _openPhoneStoragePath(String path) async {
    final phoneStorage = ref.read(settingsProvider).phoneStorage;
    final granted = ref.read(localRuntimeProvider).storage.granted ||
        ref.read(localRuntimeProvider).status.phoneStorageGranted;
    if (phoneStorage && granted) {
      await _browse(path);
      return;
    }
    _pendingBrowsePath = path;
    final ok = await ensurePhoneStorageMounted(context, ref);
    if (!mounted) return;
    if (ok) {
      _pendingBrowsePath = null;
      await _browse(path);
    }
  }

  Future<void> _enterPath(String defaultDir) async {
    final typed = await showTextPromptDialog(
      context,
      title: context.tr('输入文件夹路径', 'Enter folder path'),
      hint: defaultDir,
      confirmLabel: context.tr('前往', 'Go'),
      mono: true,
      validate: (v) => v.startsWith('/')
          ? null
          : context.tr('请输入以 / 开头的绝对路径', 'Enter an absolute path starting with /'),
    );
    if (typed == null || !mounted) return;
    await _browse(typed);
  }

  Future<void> _pickSafDirectory() async {
    try {
      final mount =
          await ref.read(localRuntimeProvider.notifier).pickSafDirectory();
      if (mount == null || !mounted) return;
      await _browse(mount.guestPath);
    } on PlatformException catch (e) {
      if (!mounted) return;
      final unavailable =
          e.code == 'SAF_PICKER_UNAVAILABLE' ||
          (e.message?.toLowerCase().contains('activitynotfound') ?? false) ||
          (e.message?.toLowerCase().contains('no activity found') ?? false);
      if (unavailable) {
        showBriefNotice(
          context,
          context.tr(
            '当前系统未提供目录选择器，已切换为手动输入路径',
            'System folder picker unavailable; enter path manually',
          ),
        );
        final fallbackDir =
            ref.read(localRuntimeProvider).status.phoneStoragePath;
        await _enterPath(fallbackDir);
        return;
      }
      showBriefNotice(
        context,
        e.message ?? context.tr('添加外部应用目录失败', 'Failed to add external folder'),
      );
    } catch (e) {
      if (!mounted) return;
      showBriefNotice(
        context,
        context.tr('添加外部应用目录失败：$e', 'Failed to add external folder: $e'),
      );
    }
  }

  Future<void> _confirmRemoveSafMount(SafMountInfo mount) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('移除外部目录挂载？', 'Remove external mount?')),
        content: Text(
          ctx.tr(
            '将解除「${mount.displayName}」（${mount.guestPath}）的 SAF 挂载授权，不会删除原应用中的任何文件。',
            'Revoke SAF access for "${mount.displayName}" (${mount.guestPath})? Original files will not be deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('移除', 'Remove')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final removed =
        await ref.read(localRuntimeProvider.notifier).removeSafMount(mount.id);
    if (mounted && removed) {
      showBriefNotice(
        context,
        context.tr(
          '已移除外部目录「${mount.displayName}」',
          'Removed "${mount.displayName}"',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(hostsProvider.select((h) => h.active));
    final local = host.isLocal;
    final runtimeState = ref.watch(localRuntimeProvider);
    final runtime = runtimeState.status;
    final conn = ref.watch(activeConnectionProvider).value;
    final phoneStorage = ref.watch(settingsProvider.select((s) => s.phoneStorage));
    final recent = ref.watch(workspacesProvider.select((w) => w.recentPaths));
    final storageRoot = runtime.phoneStoragePath;
    final storageGranted =
        runtimeState.storage.granted || runtime.phoneStorageGranted;
    final storageReady = phoneStorage && storageGranted;
    final homePath = runtime.homePath;
    final safMounts = runtime.safMounts;
    final isAppine = runtime.executionMode == 'appine';
    final defaultDir = local
        ? (runtime.workspacePath ?? conn?.defaultCwd ?? '/data/local/tmp')
        : (conn?.defaultCwd ?? '/root');

    final baseShortcuts = <(IconData, String, String, String?)>[
      if (local) ...[
        (AppIcons.defaultFolder, context.tr('默认工作区', 'Default workspace'), defaultDir, '~/workspace'),
        if (homePath != null) (AppIcons.home, context.tr('主目录', 'Home'), homePath, '~'),
      ] else ...[
        (AppIcons.defaultFolder, context.tr('远程默认目录', 'Remote default'), defaultDir, defaultDir),
        (AppIcons.home, context.tr('根目录 /', 'Root /'), '/', '/'),
      ],
    ];

    const margin = EdgeInsets.fromLTRB(
      SheetTitleBar.inset,
      0,
      SheetTitleBar.inset,
      12,
    );

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(widget.title),
              SheetGroup(
                title: context.tr('位置', 'Locations'),
                margin: margin,
                children: [
                  for (final (icon, label, path, sub) in baseShortcuts)
                    ListPageRow(
                      icon: icon,
                      title: label,
                      subtitle: sub,
                      onTap: () => unawaited(_browse(path)),
                    ),
                ],
              ),
              if (local)
                SheetGroup(
                  title: storageReady
                      ? context.tr('手机存储（已挂载）', 'Phone Storage (Mounted)')
                      : context.tr('手机存储（点击授权挂载）', 'Phone Storage (Tap to grant)'),
                  margin: margin,
                  children: [
                    for (final preset in phoneStoragePresets)
                      ListPageRow(
                        icon: _iconForStoragePreset(preset),
                        title: preset.relativePath.isEmpty
                            ? preset.title
                            : '${preset.title} (${preset.relativePath})',
                        subtitle: storageReady
                            ? preset.subtitle
                            : context.tr(
                                '${preset.subtitle} · 需授予手机文件访问权限',
                                '${preset.subtitle} · Storage access required',
                              ),
                        onTap: () => unawaited(
                          _openPhoneStoragePath(preset.pathFor(storageRoot)),
                        ),
                      ),
                  ],
                ),
              if (local)
                SheetGroup(
                  title: isAppine
                      ? context.tr('外部应用目录（SAF 零拷贝直挂）', 'External Folders (SAF Direct)')
                      : context.tr(
                          '外部应用目录（SAF · 建议切至 Appine 引擎）',
                          'External Folders (SAF · Appine recommended)',
                        ),
                  margin: margin,
                  children: [
                    for (final mount in safMounts)
                      ListPageRow(
                        icon: AppIcons.sharedStorage,
                        title: mount.displayName,
                        titleNote: mount.readOnly ? context.tr('只读', 'Read-only') : null,
                        subtitle: isAppine
                            ? mount.guestPath
                            : context.tr(
                                '${mount.guestPath} · 浏览可用，agy/终端直挂需 Appine',
                                '${mount.guestPath} · Browse ok; direct mount needs Appine',
                              ),
                        trailing: IconButton(
                          icon: const Icon(AppIcons.remove, size: 18),
                          tooltip: context.tr('移除外部目录挂载', 'Remove mount'),
                          onPressed: () =>
                              unawaited(_confirmRemoveSafMount(mount)),
                        ),
                        onTap: () => unawaited(_browse(mount.guestPath)),
                      ),
                    ListPageRow(
                      icon: AppIcons.add,
                      title: context.tr('从系统侧边栏添加目录（SAF）', 'Add folder via SAF'),
                      subtitle: context.tr(
                        '挂载 /0 之外的应用目录（如 DroidDeck、Haven、Surfboard、云盘/U盘）',
                        'Mount external app, cloud, or USB directories',
                      ),
                      subtitleMaxLines: 2,
                      onTap: () => unawaited(_pickSafDirectory()),
                    ),
                  ],
                ),
              if (recent.isNotEmpty)
                SheetGroup(
                  title: context.tr('最近访问', 'Recent'),
                  margin: margin,
                  children: [
                    for (final p in recent)
                      ListPageRow(
                        icon: AppIcons.history,
                        title: p.split('/').where((s) => s.isNotEmpty).lastOrNull ?? p,
                        subtitle: displayWorkspacePath(
                          p,
                          local: local,
                          homePath: homePath,
                          storageRoot: storageRoot,
                        ),
                        onTap: () => unawaited(_browse(p)),
                      ),
                  ],
                ),
              SheetGroup(
                margin: margin,
                children: [
                  ListPageRow(
                    icon: AppIcons.enterPath,
                    title: context.tr('手动输入路径', 'Enter path manually'),
                    chevron: false,
                    onTap: () => unawaited(_enterPath(defaultDir)),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-page directory browser mirroring DSH Go's DirectoryBrowserPage.
class DirectoryBrowserPage extends ConsumerStatefulWidget {
  const DirectoryBrowserPage({
    super.key,
    required this.startPath,
    this.confirmLabel,
  });

  final String startPath;
  final String? confirmLabel;

  @override
  ConsumerState<DirectoryBrowserPage> createState() =>
      _DirectoryBrowserPageState();
}

class _DirectoryBrowserPageState extends ConsumerState<DirectoryBrowserPage> {
  late String _currentPath = widget.startPath;
  List<WorkspaceEntry> _dirs = const [];
  Object? _error;
  bool _loading = true;
  bool _showHidden = false;
  int _loadGen = 0;
  final List<String> _history = [];

  @override
  void initState() {
    super.initState();
    unawaited(_load(_currentPath, recordHistory: false));
  }

  Future<void> _load(String path, {bool recordHistory = true}) async {
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ref
          .read(workspaceProvider.notifier)
          .listSubdirectories(path);
      if (!mounted || gen != _loadGen) return;
      setState(() {
        if (recordHistory && _currentPath != path) _history.add(_currentPath);
        _currentPath = path;
        _dirs = list;
        _loading = false;
        _showHidden = false;
      });
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _newFolder() async {
    final name = await showTextPromptDialog(
      context,
      title: context.tr('新建文件夹', 'New folder'),
      caption: context.tr('位于 $_currentPath', 'In $_currentPath'),
      hint: context.tr('文件夹名称', 'Folder name'),
      confirmLabel: context.tr('创建', 'Create'),
      validate: (v) {
        if (v.isEmpty) return context.tr('请输入名称', 'Enter a name');
        if (v.contains('/')) return context.tr('名称不能包含 /', 'Name cannot contain /');
        return null;
      },
    );
    if (name == null || !mounted) return;
    try {
      final created = await ref
          .read(workspaceProvider.notifier)
          .createSubdirectoryAt(_currentPath, name);
      if (!mounted) return;
      await _load(created);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(context.tr('创建失败：$e', 'Create failed: $e'))),
      );
    }
  }

  List<({String label, String path})> _crumbs(
    bool local,
    String storageRoot,
    List<SafMountInfo> safMounts,
  ) {
    final parts = _currentPath.split('/').where((s) => s.isNotEmpty).toList();
    final raw = <({String label, String path})>[
      (label: '/', path: '/'),
    ];
    var acc = '';
    for (final p in parts) {
      acc = '$acc/$p';
      raw.add((label: p, path: acc));
    }
    if (local) {
      final safIdx = raw.indexWhere((c) => c.path == '/mnt/saf');
      if (safIdx >= 0) {
        final tail = raw.sublist(safIdx + 1).map((c) {
          for (final m in safMounts) {
            if (m.guestPath == c.path) {
              return (label: m.displayName, path: c.path);
            }
          }
          return c;
        }).toList();
        return [(label: 'SAF', path: '/mnt/saf'), ...tail];
      }
      final storageIdx = raw.indexWhere((c) => c.path == storageRoot);
      if (storageIdx >= 0) {
        return [
          (label: context.tr('手机存储', 'Storage'), path: storageRoot),
          ...raw.sublist(storageIdx + 1),
        ];
      }
    }
    return raw;
  }

  @override
  Widget build(BuildContext context) {
    final local = ref.watch(hostsProvider.select((h) => h.active.isLocal));
    final runtime = ref.watch(localRuntimeProvider).status;
    final storageRoot = runtime.phoneStoragePath;
    final safMounts = runtime.safMounts;
    final crumbs = _crumbs(local, storageRoot, safMounts);
    final isVirtualSafRoot = local && _currentPath == '/mnt/saf';
    final title = crumbs.isEmpty ? _currentPath : crumbs.last.label;
    final hiddenCount = _dirs.where((d) => d.hidden).length;
    final shown = [
      for (final d in _dirs)
        if (_showHidden || !d.hidden) d,
    ];
    final colors = DshColors.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: _history.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _history.isNotEmpty) {
          unawaited(_load(_history.removeLast(), recordHistory: false));
        }
      },
      child: Stack(
        children: [
          AppPage(
            key: ValueKey(_currentPath),
            title: title,
            actions: [
              GlassIconButton(
                icon: AppIcons.newFolder,
                tooltip: context.tr('新建文件夹', 'New folder'),
                onPressed: _loading || isVirtualSafRoot ? null : _newFolder,
              ),
            ],
            slivers: [
              SliverList.list(
                children: [
                  BreadcrumbRow(
                    crumbs: crumbs,
                    onTap: (p) {
                      if (p != _currentPath) unawaited(_load(p));
                    },
                  ),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null)
                    EmptyView(
                      icon: AppIcons.noFolder,
                      title: context.tr('无法读取目录', 'Cannot read directory'),
                      message: '$_error',
                      actionLabel: context.tr('重试', 'Retry'),
                      onAction: () => unawaited(_load(_currentPath, recordHistory: false)),
                    )
                  else if (shown.isEmpty)
                    EmptyView(
                      icon: AppIcons.folderOpen,
                      title: context.tr('没有子文件夹', 'No subfolders'),
                      message: context.tr(
                        '可以直接选择当前目录作为工作区，或点击右上角新建文件夹。',
                        'Select this folder directly or tap + to create a subfolder.',
                      ),
                    )
                  else
                    ListPageCard(
                      children: [
                        for (final (i, dir) in shown.indexed)
                          FadeSlideIn(
                            index: i,
                            child: ListPageRow(
                              icon: AppIcons.folder,
                              iconColor: dir.hidden ? colors.textTertiary : null,
                              title: dir.name,
                              onTap: () => unawaited(_load(dir.path)),
                            ),
                          ),
                      ],
                    ),
                  if (hiddenCount > 0)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                        child: TextButton(
                          onPressed: () =>
                              setState(() => _showHidden = !_showHidden),
                          child: Text(
                            _showHidden
                                ? context.tr('隐藏点文件夹', 'Hide dotfiles')
                                : context.tr(
                                    '显示 $hiddenCount 个隐藏文件夹',
                                    'Show $hiddenCount hidden',
                                  ),
                          ),
                        ),
                      ),
                    ),
                  SizedBox(height: bottomPad + 92),
                ],
              ),
            ],
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: bottomPad + 16,
            child: GlassSurface(
              tier: GlassTier.chrome,
              borderRadius: AppShape.radiusLg,
              padding: const EdgeInsets.all(10),
              child: FilledButton(
                onPressed: _loading || isVirtualSafRoot
                    ? null
                    : () => Navigator.of(context).pop(_currentPath),
                child: Text(
                  isVirtualSafRoot
                      ? context.tr('请先点进已挂载的外部目录', 'Open a mounted folder first')
                      : '${widget.confirmLabel ?? context.tr('选择', 'Select')}「$title」',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Drawer workspace switcher row + sheet mirroring DSH Go's WorkspaceSwitcher.
class WorkspaceSwitcher extends ConsumerWidget {
  const WorkspaceSwitcher({super.key, required this.onManage});

  final VoidCallback onManage;
  static const height = 36.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedWorkspaceProvider);
    final theme = Theme.of(context);
    final tertiary = DshColors.of(context).textTertiary;
    final label = selected == null
        ? context.tr('全部对话', 'All chats')
        : selected.displayTitle;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          onTap: () => showWorkspaceSheet(context, ref, onManage: onManage),
          customBorder: Squircle.border(AppShape.md),
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected == null
                        ? AppIcons.conversations
                        : AppIcons.workspace,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(AppIcons.expand, size: 18, color: tertiary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _WsSheetAction { add, manage }

Future<void> showWorkspaceSheet(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onManage,
}) async {
  final action = await showAppSheet<_WsSheetAction>(
    context,
    isScrollControlled: true,
    builder: (_) => const _WorkspaceSheet(),
  );
  if (!context.mounted) return;
  switch (action) {
    case _WsSheetAction.add:
      await addWorkspaceFlow(context, ref);
    case _WsSheetAction.manage:
      if (onManage != null) {
        onManage();
      } else {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()),
        );
      }
    case null:
      break;
  }
}

class _WorkspaceSheet extends ConsumerWidget {
  const _WorkspaceSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wsState = ref.watch(workspacesProvider);
    final counts = ref.watch(workspaceCountsProvider);
    final total = ref.watch(visibleSessionTotalProvider);
    final local = ref.watch(hostsProvider.select((h) => h.active.isLocal));
    final runtime = ref.watch(localRuntimeProvider).status;

    void pick(String? id) {
      unawaited(ref.read(workspacesProvider.notifier).select(id));
      Navigator.of(context).pop();
    }

    const margin = EdgeInsets.fromLTRB(
      SheetTitleBar.inset,
      0,
      SheetTitleBar.inset,
      12,
    );

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(context.tr('工作区', 'Workspaces')),
              SheetGroup(
                margin: margin,
                children: [
                  ListPageRow(
                    icon: AppIcons.conversations,
                    title: context.tr('全部对话', 'All chats'),
                    meta: total == 0 ? null : '$total',
                    trailing: RowCheck(visible: wsState.selectedId == null),
                    onTap: () => pick(null),
                  ),
                ],
              ),
              for (final section in wsState.sections)
                SheetGroup(
                  title: section.title,
                  margin: margin,
                  children: [
                    for (final w in section.items)
                      ListPageRow(
                        icon: AppIcons.workspace,
                        title: w.displayTitle,
                        subtitle: displayWorkspacePath(
                          w.path,
                          local: local,
                          homePath: runtime.homePath,
                          storageRoot: runtime.phoneStoragePath,
                        ),
                        meta: (counts[w.id] ?? 0) == 0
                            ? null
                            : '${counts[w.id]}',
                        trailing: RowCheck(visible: wsState.selectedId == w.id),
                        onTap: () => pick(w.id),
                        onLongPress: () =>
                            showWorkspaceActionsSheet(context, ref, w),
                      ),
                  ],
                ),
              SheetGroup(
                margin: margin,
                children: [
                  ListPageRow(
                    icon: AppIcons.newFolder,
                    title: context.tr('添加工作区', 'Add workspace'),
                    chevron: false,
                    onTap: () => Navigator.of(context).pop(_WsSheetAction.add),
                  ),
                  ListPageRow(
                    icon: AppIcons.configure,
                    title: context.tr('管理工作区', 'Manage workspaces'),
                    onTap: () =>
                        Navigator.of(context).pop(_WsSheetAction.manage),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Per-workspace action sheet (new chat here, browse files, rename, pin, group, remove).
Future<void> showWorkspaceActionsSheet(
  BuildContext context,
  WidgetRef ref,
  WorkspaceItem workspace, {
  VoidCallback? onNewChat,
}) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => SheetNavigator(
      root: (_) => _WorkspaceActionsBody(
        workspaceId: workspace.id,
        onClose: () => Navigator.of(sheet).pop(),
        onNewChat: onNewChat,
      ),
    ),
  );
}

class _WorkspaceActionsBody extends ConsumerWidget {
  const _WorkspaceActionsBody({
    required this.workspaceId,
    required this.onClose,
    this.onNewChat,
  });

  final String workspaceId;
  final VoidCallback onClose;
  final VoidCallback? onNewChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wsState = ref.watch(workspacesProvider);
    final w = wsState.byId(workspaceId);
    final local = ref.watch(hostsProvider.select((h) => h.active.isLocal));
    final runtime = ref.watch(localRuntimeProvider).status;
    if (w == null) {
      return SafeArea(
        top: false,
        child: SheetTitleBar(context.tr('工作区', 'Workspace')),
      );
    }
    final pinned = wsState.pinnedIds.contains(w.id);
    final group = wsState.groups[w.id];
    const margin = EdgeInsets.fromLTRB(
      SheetTitleBar.inset,
      0,
      SheetTitleBar.inset,
      12,
    );

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(w.displayTitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                SheetTitleBar.inset,
                0,
                SheetTitleBar.inset,
                14,
              ),
              child: Text(
                displayWorkspacePath(
                  w.path,
                  local: local,
                  homePath: runtime.homePath,
                  storageRoot: runtime.phoneStoragePath,
                ),
                style: AppType.monoLabel(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            SheetGroup(
              margin: margin,
              children: [
                ListPageRow(
                  icon: AppIcons.newChat,
                  title: context.tr('在此开始新对话', 'New chat here'),
                  chevron: false,
                  onTap: () {
                    unawaited(ref.read(workspacesProvider.notifier).select(w.id));
                    ref.read(pendingSessionFolderProvider.notifier).select(null);
                    ref.read(chatProvider.notifier).startNewChat();
                    onClose();
                    onNewChat?.call();
                  },
                ),
                ListPageRow(
                  icon: AppIcons.files,
                  title: context.tr('浏览工作区文件', 'Browse files'),
                  chevron: false,
                  onTap: () {
                    unawaited(ref.read(workspacesProvider.notifier).select(w.id));
                    onClose();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const WorkspaceScreen(),
                      ),
                    );
                  },
                ),
                ListPageRow(
                  icon: AppIcons.rename,
                  title: context.tr('重命名', 'Rename'),
                  chevron: false,
                  onTap: () async {
                    final wsCtrl = ref.read(workspacesProvider.notifier);
                    onClose();
                    final next = await showTextPromptDialog(
                      context,
                      title: context.tr('重命名工作区', 'Rename workspace'),
                      initial: w.displayTitle,
                      hint: context.tr('工作区名称', 'Workspace name'),
                      validate: (v) =>
                          v.isEmpty ? context.tr('请输入名称', 'Enter a name') : null,
                    );
                    if (next != null && next.isNotEmpty) {
                      await wsCtrl.rename(w.id, next);
                    }
                  },
                ),
                ListPageRow(
                  icon: pinned ? AppIcons.pinActive : AppIcons.pin,
                  title: pinned
                      ? context.tr('取消置顶', 'Unpin')
                      : context.tr('置顶', 'Pin'),
                  chevron: false,
                  onTap: () => unawaited(
                    ref.read(workspacesProvider.notifier).setPinned(w.id, !pinned),
                  ),
                ),
                ListPageRow(
                  icon: AppIcons.workspaceGroup,
                  title: context.tr('分组', 'Group'),
                  value: group ?? context.tr('未分组', 'Ungrouped'),
                  onTap: () => SheetNavigator.of(context).push(
                    (_) => _WorkspaceGroupPicker(workspaceId: w.id),
                  ),
                ),
              ],
            ),
            SheetGroup(
              margin: margin,
              children: [
                ListPageRow(
                  icon: AppIcons.remove,
                  title: context.tr('移出工作区列表', 'Remove from list'),
                  subtitle: context.tr(
                    '保留原有对话，不会删除手机或服务器上的原文件',
                    'Keeps chats and never deletes files on disk',
                  ),
                  danger: true,
                  chevron: false,
                  onTap: () async {
                    final wsCtrl = ref.read(workspacesProvider.notifier);
                    final ok = await showAppDialog<bool>(
                      context: context,
                      builder: (d) => AlertDialog(
                        title: Text(
                          d.tr(
                            '移出「${w.displayTitle}」？',
                            'Remove "${w.displayTitle}"?',
                          ),
                        ),
                        content: Text(
                          d.tr(
                            '仅从工作区列表移出，原有对话保留在「全部对话」中，不会删除手机或服务器上的文件。',
                            'Removes from this list only. Existing chats stay in All Chats and files are untouched.',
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
                            child: Text(d.tr('移出', 'Remove')),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    onClose();
                    await wsCtrl.remove(w.id);
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceGroupPicker extends ConsumerWidget {
  const _WorkspaceGroupPicker({required this.workspaceId});

  final String workspaceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wsState = ref.watch(workspacesProvider);
    final groups = wsState.groupNames;
    final current = wsState.groups[workspaceId];
    final sheet = SheetNavigator.of(context);
    const margin = EdgeInsets.fromLTRB(
      SheetTitleBar.inset,
      0,
      SheetTitleBar.inset,
      12,
    );

    Future<void> pick(String? name) async {
      await ref.read(workspacesProvider.notifier).setGroup(workspaceId, name);
      if (sheet.mounted) sheet.pop();
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(context.tr('分组', 'Group')),
            SheetGroup(
              margin: margin,
              children: [
                ListPageRow(
                  icon: AppIcons.workspace,
                  title: context.tr('未分组', 'Ungrouped'),
                  trailing: RowCheck(visible: current == null),
                  onTap: () => unawaited(pick(null)),
                ),
                for (final g in groups)
                  ListPageRow(
                    icon: AppIcons.workspaceGroup,
                    title: g,
                    trailing: RowCheck(visible: current == g),
                    onTap: () => unawaited(pick(g)),
                  ),
              ],
            ),
            SheetGroup(
              margin: margin,
              children: [
                ListPageRow(
                  icon: AppIcons.add,
                  title: context.tr('新建分组', 'New group'),
                  chevron: false,
                  onTap: () async {
                    final name = await showTextPromptDialog(
                      context,
                      title: context.tr('新建分组', 'New group'),
                      hint: context.tr('例如：工作项目 / 学习', 'e.g. Work / Study'),
                      confirmLabel: context.tr('创建', 'Create'),
                      validate: (v) =>
                          v.isEmpty ? context.tr('请输入分组名', 'Enter a group name') : null,
                    );
                    if (name != null && name.isNotEmpty) {
                      await pick(name);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

/// Workspaces management page mirroring DSH Go's WorkspacesPage, with direct
/// Android shared-storage authorization and one-tap 手机存储 mounting.
class WorkspacesPage extends ConsumerStatefulWidget {
  const WorkspacesPage({super.key});

  @override
  ConsumerState<WorkspacesPage> createState() => _WorkspacesPageState();
}

class _WorkspacesPageState extends ConsumerState<WorkspacesPage> {
  late final AppLifecycleListener _lifecycle;
  PhoneStoragePreset? _pendingMountPreset;
  bool _pendingBrowseStorage = false;
  bool _pendingEnableStorage = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_handleResume()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(localRuntimeProvider.notifier).refreshStorage());
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _handleResume() async {
    await ref.read(localRuntimeProvider.notifier).refreshStorage();
    if (!mounted) return;
    final granted = ref.read(localRuntimeProvider).storage.granted ||
        ref.read(localRuntimeProvider).status.phoneStorageGranted;
    if (!granted) return;

    if (_pendingEnableStorage ||
        _pendingMountPreset != null ||
        _pendingBrowseStorage) {
      if (!ref.read(settingsProvider).phoneStorage) {
        await ref.read(localRuntimeProvider.notifier).setPhoneStorage(true);
      }
    }
    if (!mounted) return;

    final preset = _pendingMountPreset;
    final browse = _pendingBrowseStorage;
    final enableOnly = _pendingEnableStorage;
    _pendingMountPreset = null;
    _pendingBrowseStorage = false;
    _pendingEnableStorage = false;

    if (preset != null) {
      await _mountPresetDirect(preset);
    } else if (browse) {
      await _browsePhoneStorageDirect();
    } else if (enableOnly) {
      showBriefNotice(
        context,
        context.tr('已授权并开启手机存储挂载', 'Phone storage access granted & mounted'),
      );
    }
  }

  Future<void> _togglePhoneStorage(bool enabled) async {
    if (!enabled) {
      _pendingEnableStorage = false;
      await ref.read(localRuntimeProvider.notifier).setPhoneStorage(false);
      if (mounted) {
        showBriefNotice(
          context,
          context.tr('已关闭手机存储挂载', 'Phone storage unmounted'),
        );
      }
      return;
    }
    _pendingEnableStorage = true;
    final ok = await ensurePhoneStorageMounted(context, ref);
    if (!mounted) return;
    if (ok) {
      _pendingEnableStorage = false;
      showBriefNotice(
        context,
        context.tr('已开启手机存储挂载（~/手机存储）', 'Phone storage mounted (~/手机存储)'),
      );
    }
  }

  Future<void> _mountPresetDirect(PhoneStoragePreset preset) async {
    final storageRoot = ref.read(localRuntimeProvider).status.phoneStoragePath;
    final path = preset.pathFor(storageRoot);
    final ws = await ref
        .read(workspacesProvider.notifier)
        .add(path, title: preset.title);
    if (mounted) {
      showBriefNotice(
        context,
        context.tr(
          '已挂载工作区「${ws.displayTitle}」',
          'Mounted "${ws.displayTitle}"',
        ),
      );
    }
  }

  Future<void> _onTapPreset(
    PhoneStoragePreset preset,
    WorkspaceItem? existing,
  ) async {
    if (existing != null) {
      await showWorkspaceActionsSheet(
        context,
        ref,
        existing,
        onNewChat: () =>
            Navigator.of(context).popUntil((route) => route.isFirst),
      );
      return;
    }
    final phoneStorage = ref.read(settingsProvider).phoneStorage;
    final granted = ref.read(localRuntimeProvider).storage.granted ||
        ref.read(localRuntimeProvider).status.phoneStorageGranted;
    if (phoneStorage && granted) {
      await _mountPresetDirect(preset);
      return;
    }
    _pendingMountPreset = preset;
    final ok = await ensurePhoneStorageMounted(context, ref);
    if (!mounted) return;
    if (ok) {
      _pendingMountPreset = null;
      await _mountPresetDirect(preset);
    }
  }

  Future<void> _browsePhoneStorageDirect() async {
    final storageRoot = ref.read(localRuntimeProvider).status.phoneStoragePath;
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => DirectoryBrowserPage(
          startPath: storageRoot,
          confirmLabel: context.tr('挂载', 'Mount'),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final ws = await ref.read(workspacesProvider.notifier).add(picked);
    if (mounted) {
      showBriefNotice(
        context,
        context.tr(
          '已挂载工作区「${ws.displayTitle}」',
          'Mounted "${ws.displayTitle}"',
        ),
      );
    }
  }

  Future<void> _onTapBrowsePhoneStorage() async {
    final phoneStorage = ref.read(settingsProvider).phoneStorage;
    final granted = ref.read(localRuntimeProvider).storage.granted ||
        ref.read(localRuntimeProvider).status.phoneStorageGranted;
    if (phoneStorage && granted) {
      await _browsePhoneStorageDirect();
      return;
    }
    _pendingBrowseStorage = true;
    final ok = await ensurePhoneStorageMounted(context, ref);
    if (!mounted) return;
    if (ok) {
      _pendingBrowseStorage = false;
      await _browsePhoneStorageDirect();
    }
  }

  WorkspaceItem? _findMountedPreset(
    WorkspacesState wsState,
    PhoneStoragePreset preset,
    String storageRoot,
  ) {
    final target = preset.pathFor(storageRoot);
    final guestTarget = preset.pathFor('/sdcard');
    for (final w in wsState.workspaces) {
      if (w.path == target || w.path == guestTarget) return w;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final wsState = ref.watch(workspacesProvider);
    final local = ref.watch(hostsProvider.select((h) => h.active.isLocal));
    final runtimeState = ref.watch(localRuntimeProvider);
    final runtime = runtimeState.status;
    final phoneStorage = ref.watch(
      settingsProvider.select((s) => s.phoneStorage),
    );
    final storageRoot = runtime.phoneStoragePath;
    final storageGranted =
        runtimeState.storage.granted || runtime.phoneStorageGranted;
    final storageMounted = phoneStorage && storageGranted;
    final sections = wsState.sections;

    return AppPage.list(
      title: context.tr('工作区', 'Workspaces'),
      subtitle: Text(
        context.tr(
          '${wsState.workspaces.length} 个已挂载目录 · 新对话将自动进入所选工作区',
          '${wsState.workspaces.length} mounted · New chats open in active workspace',
        ),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.add,
          tooltip: context.tr('添加工作区', 'Add workspace'),
          onPressed: () => unawaited(addWorkspaceFlow(context, ref)),
        ),
      ],
      children: [
        for (final section in sections)
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: ListPageCard(
              title: section.title,
              children: [
                for (final (idx, w) in section.items.indexed)
                  FadeSlideIn(
                    index: idx,
                    child: ListPageRow(
                      icon: AppIcons.workspace,
                      title: w.displayTitle,
                      subtitle: displayWorkspacePath(
                        w.path,
                        local: local,
                        homePath: runtime.homePath,
                        storageRoot: storageRoot,
                      ),
                      trailing: wsState.selectedId == w.id
                          ? const RowCheck(visible: true)
                          : null,
                      onTap: () => showWorkspaceActionsSheet(
                        context,
                        ref,
                        w,
                        onNewChat: () => Navigator.of(context)
                            .popUntil((route) => route.isFirst),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (local)
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: ListPageCard(
              title: context.tr('手机存储与快捷挂载', 'Phone Storage & Quick Mount'),
              children: [
                ListPageRow(
                  icon: AppIcons.fileAccess,
                  title: context.tr('允许 agy 访问手机存储', 'Allow agy storage access'),
                  subtitle: storageMounted
                      ? context.tr(
                          '已挂载 $storageRoot · 快捷入口 ~/手机存储',
                          'Mounted $storageRoot · shortcut ~/手机存储',
                        )
                      : storageGranted
                      ? context.tr(
                          '系统权限已就绪，开启即可挂载手机存储',
                          'Permission granted; toggle on to mount',
                        )
                      : context.tr('点击授权并挂载手机存储', 'Tap to grant and mount'),
                  chevron: false,
                  trailing: LiquidToggle(
                    value: storageMounted,
                    onChanged: (v) => unawaited(_togglePhoneStorage(v)),
                  ),
                  onTap: () => unawaited(_togglePhoneStorage(!storageMounted)),
                ),
                for (final preset in phoneStoragePresets)
                  Builder(
                    builder: (context) {
                      final mountedItem = _findMountedPreset(
                        wsState,
                        preset,
                        storageRoot,
                      );
                      final isMounted = mountedItem != null;
                      return ListPageRow(
                        icon: _iconForStoragePreset(preset),
                        title: preset.relativePath.isEmpty
                            ? preset.title
                            : '${preset.title} (${preset.relativePath})',
                        subtitle: preset.subtitle,
                        value: isMounted
                            ? context.tr('已挂载', 'Mounted')
                            : (storageMounted
                                  ? context.tr('点击挂载', 'Tap to mount')
                                  : context.tr('授权并挂载', 'Grant & mount')),
                        trailing: isMounted
                            ? const RowCheck(visible: true)
                            : null,
                        chevron: !isMounted,
                        onTap: () =>
                            unawaited(_onTapPreset(preset, mountedItem)),
                      );
                    },
                  ),
                ListPageRow(
                  icon: AppIcons.folderOpen,
                  title: context.tr('浏览手机存储选择其他目录', 'Browse phone storage'),
                  subtitle: context.tr(
                    '进入 $storageRoot 浏览并挂载任意子文件夹',
                    'Open $storageRoot to mount any subfolder',
                  ),
                  onTap: () => unawaited(_onTapBrowsePhoneStorage()),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
