// Adapted from iamr0s/Ruto-GLM (Apache-2.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/phone_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/search_capsule.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';

/// Live hardware-accelerated preview & manual touch-takeover screen for a
/// Shizuku-backed background [PhoneVirtualDisplay].
class VirtualDisplayPreviewPage extends ConsumerStatefulWidget {
  const VirtualDisplayPreviewPage({super.key, required this.display});

  final PhoneVirtualDisplay display;

  @override
  ConsumerState<VirtualDisplayPreviewPage> createState() =>
      _VirtualDisplayPreviewPageState();
}

class _VirtualDisplayPreviewPageState
    extends ConsumerState<VirtualDisplayPreviewPage> {
  String? _activeAppLabel;
  bool _releasing = false;

  Future<void> _pickAndLaunchApp() async {
    final apps = await ref
        .read(phoneControlProvider.notifier)
        .listInstalledApps();
    if (!mounted) return;
    final chosen = await showAppSheet<PhoneInstalledApp>(
      context,
      heightFactor: 0.72,
      builder: (sheetCtx) => _VirtualDisplayAppPicker(apps: apps),
    );
    if (!mounted || chosen == null) return;
    final res = await ref
        .read(phoneControlProvider.notifier)
        .launchAppOnDisplay(chosen.packageName, widget.display.displayId);
    if (!mounted) return;
    if (res.ok) {
      setState(() => _activeAppLabel = res.label ?? chosen.label);
      showBriefNotice(
        context,
        '已在虚拟屏 #${widget.display.displayId} 启动 ${res.label ?? chosen.label}',
      );
    } else {
      showBriefNotice(context, '启动 ${chosen.label} 失败，请确认 Shizuku 正常');
    }
  }

  Future<void> _promptInputText() async {
    final controller = TextEditingController();
    final clearNotifier = ValueNotifier<bool>(false);
    try {
      final submitted = await showAppDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: Text('向虚拟屏 #${widget.display.displayId} 输入文本'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(
                  hintText: '输入中英文内容（自动切换辅助输入法提交）',
                ),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<bool>(
                valueListenable: clearNotifier,
                builder: (_, clear, _) => CheckboxListTile(
                  value: clear,
                  onChanged: (v) => clearNotifier.value = v ?? false,
                  title: const Text('输入前清空原内容'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('发送'),
            ),
          ],
        ),
      );
      if (submitted != true || !mounted) return;
      final ok = await ref
          .read(phoneControlProvider.notifier)
          .inputTextOnDisplay(
            widget.display.displayId,
            controller.text,
            clear: clearNotifier.value,
          );
      if (mounted) {
        showBriefNotice(
          context,
          ok ? '文本已提交到虚拟屏输入框' : '未能提交文本（请先点击虚拟屏中的输入框聚焦）',
        );
      }
    } finally {
      controller.dispose();
      clearNotifier.dispose();
    }
  }

  Future<void> _releaseAndClose() async {
    if (_releasing) return;
    setState(() => _releasing = true);
    final ok = await ref
        .read(phoneControlProvider.notifier)
        .releaseDisplay(widget.display.displayId);
    if (!mounted) return;
    showBriefNotice(
      context,
      ok ? '已销毁虚拟屏 #${widget.display.displayId}' : '销毁虚拟屏失败',
    );
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top > 8 ? padding.top : 8.0;
    final d = widget.display;
    final ratio = (d.width > 0 && d.height > 0) ? d.width / d.height : 9 / 19.5;
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(theme.brightness),
      child: AppBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Centered hardware-accelerated live virtual display canvas
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  top + 64,
                  16,
                  padding.bottom + 88,
                ),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: ratio.clamp(0.35, 1.5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: AppShape.radiusXl,
                        border: Border.all(
                          color: surfaces.chrome.rim.withValues(alpha: 0.72),
                          width: 1.0,
                        ),
                        boxShadow: surfaces.sheet.shadows,
                      ),
                      child: ClipRRect(
                        borderRadius: AppShape.radiusXl,
                        child: isAndroid
                            ? AndroidView(
                                viewType: 'agy/virtual_display_view',
                                creationParams: <String, Object>{
                                  'displayId': d.displayId,
                                  'width': d.width,
                                  'height': d.height,
                                },
                                creationParamsCodec:
                                    const StandardMessageCodec(),
                              )
                            : ColoredBox(
                                color: theme.colorScheme.surfaceContainerHigh,
                                child: Center(
                                  child: Text(
                                    '虚拟屏 #${d.displayId} (${d.width}×${d.height})\n仅 Android 真机渲染画面',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: dsh.textTertiary,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              // Floating Liquid Glass top bar
              Positioned(
                top: top,
                left: 12,
                right: 12,
                height: 56,
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: AppIcons.back,
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: GlassSurface(
                          tier: GlassTier.chrome,
                          stadium: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '虚拟屏 #${d.displayId} · ${d.name}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(
                                _activeAppLabel != null
                                    ? '${d.width}×${d.height} · $_activeAppLabel'
                                    : '${d.width}×${d.height} · 可直接触控接管',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: dsh.textTertiary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GlassIconButton(
                      icon: AppIcons.delete,
                      tooltip: '销毁虚拟屏',
                      onPressed: _releasing ? null : _releaseAndClose,
                    ),
                  ],
                ),
              ),
              // Floating Liquid Glass bottom control dock
              Positioned(
                left: 16,
                right: 16,
                bottom: padding.bottom + 14,
                child: Center(
                  child: GlassSurface(
                    tier: GlassTier.chrome,
                    stadium: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _DockAction(
                          icon: AppIcons.back,
                          label: '返回',
                          onTap: () => unawaited(
                            ref
                                .read(phoneControlProvider.notifier)
                                .pressKeyOnDisplay(d.displayId, 'back'),
                          ),
                        ),
                        _DockAction(
                          icon: AppIcons.phoneControl,
                          label: '主页',
                          onTap: () => unawaited(
                            ref
                                .read(phoneControlProvider.notifier)
                                .pressKeyOnDisplay(d.displayId, 'home'),
                          ),
                        ),
                        _DockAction(
                          icon: AppIcons.allFeatures,
                          label: '启动应用',
                          onTap: _pickAndLaunchApp,
                        ),
                        _DockAction(
                          icon: AppIcons.edit,
                          label: '输入文字',
                          onTap: _promptInputText,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockAction extends StatelessWidget {
  const _DockAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: AppShape.radiusLg,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: theme.colorScheme.onSurface),
            const SizedBox(height: 2),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _VirtualDisplayAppPicker extends StatefulWidget {
  const _VirtualDisplayAppPicker({required this.apps});

  final List<PhoneInstalledApp> apps;

  @override
  State<_VirtualDisplayAppPicker> createState() =>
      _VirtualDisplayAppPickerState();
}

class _VirtualDisplayAppPickerState extends State<_VirtualDisplayAppPicker> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.apps
        : widget.apps
              .where(
                (a) =>
                    a.label.toLowerCase().contains(q) ||
                    a.packageName.toLowerCase().contains(q),
              )
              .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: Text('选择要在此虚拟屏启动的应用', style: theme.textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SearchCapsule(
            controller: _searchCtrl,
            hint: '搜索应用名或包名（如 微信、设置）…',
            onChanged: (v) => setState(() => _query = v),
            onClear: () {
              _searchCtrl.clear();
              setState(() => _query = '');
            },
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    '未找到匹配的可启动应用',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: dsh.textTertiary,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final app = filtered[index];
                    return ListTile(
                      leading: Icon(
                        AppIcons.openExternal,
                        size: 20,
                        color: theme.colorScheme.primary,
                      ),
                      title: Text(
                        app.label.isNotEmpty ? app.label : app.packageName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        app.packageName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.monoLabel(color: dsh.textTertiary),
                      ),
                      onTap: () => Navigator.of(context).pop(app),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
