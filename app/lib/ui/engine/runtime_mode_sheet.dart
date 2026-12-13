// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../runtime/runtime_models.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/status_chip.dart';
import '../theme/theme.dart';

/// Displays a Mist Glass sheet to choose among Appine Debian 13 (default),
/// Native Android Bionic, and PRoot Ubuntu 24.04 execution modes.
///
/// Shown automatically on first launch on Android devices (`isFirstLaunch = true`)
/// and available anytime from Settings or the Local Engine screen.
Future<LocalRuntimeMode?> showRuntimeModePickerSheet(
  BuildContext context,
  WidgetRef ref, {
  bool isFirstLaunch = false,
}) async {
  final initialSettings = ref.read(settingsProvider);
  final initialStatus = ref.read(localRuntimeProvider).status;
  var selected = initialSettings.localRuntimeMode;
  // Fall back gracefully when the preferred mode is unsupported on this device/ABI.
  if (selected == LocalRuntimeMode.appine && !initialStatus.appineSupported) {
    if (initialStatus.nativeSupported) {
      selected = LocalRuntimeMode.nativeBionic;
    } else if (initialStatus.prootSupported) {
      selected = LocalRuntimeMode.proot;
    }
  } else if (selected == LocalRuntimeMode.nativeBionic &&
      !initialStatus.nativeSupported) {
    if (initialStatus.appineSupported) {
      selected = LocalRuntimeMode.appine;
    } else if (initialStatus.prootSupported) {
      selected = LocalRuntimeMode.proot;
    }
  } else if (selected == LocalRuntimeMode.proot &&
      !initialStatus.prootSupported) {
    if (initialStatus.appineSupported) {
      selected = LocalRuntimeMode.appine;
    } else if (initialStatus.nativeSupported) {
      selected = LocalRuntimeMode.nativeBionic;
    }
  }

  var confirmed = false;
  var wantAutoInstall = false;

  final picked = await showAppSheet<LocalRuntimeMode>(
    context,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setState) {
        final theme = Theme.of(sheet);
        final dsh = DshColors.of(sheet);
        final status = ref.read(localRuntimeProvider).status;
        final isSelectedInstalled = switch (selected) {
          LocalRuntimeMode.appine => status.appineInstalled,
          LocalRuntimeMode.nativeBionic => status.nativeInstalled,
          LocalRuntimeMode.proot => status.prootInstalled,
        };
        final isBusy = status.phase.isBusy;

        final primaryLabel = isSelectedInstalled
            ? (isFirstLaunch
                  ? '使用${selected.label}并启动'
                  : '切换至${selected.label}')
            : switch (selected) {
                LocalRuntimeMode.appine => '选择并安装 Appine Debian 13 + agy',
                LocalRuntimeMode.nativeBionic => '选择并安装官方原生 agy',
                LocalRuntimeMode.proot => '选择并下载 PRoot Ubuntu + agy',
              };

        final anyOtherForAppine =
            status.nativeSupported || status.prootSupported;
        final anyOtherForNative =
            status.appineSupported || status.prootSupported;
        final anyOtherForProot =
            status.appineSupported || status.nativeSupported;

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(isFirstLaunch ? '选择本机运行方式' : '本机运行模式'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: Text(
                    '三种模式共享同一套 Google 登录态、工作区与 MCP / Skills / Agents / Hooks 配置，后续随时可在「设置 › 本机运行模式」中切换。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: dsh.textTertiary,
                      height: 1.45,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _RuntimeModeOptionCard(
                        icon: AppIcons.engine,
                        tintColor: theme.colorScheme.primary,
                        title: 'Appine Linux（Debian 13）',
                        badgeLabel: status.appineInstalled
                            ? '已安装${status.appineVersion != null ? ' v${status.appineVersion}' : ''}'
                            : '推荐 · 默认',
                        badgeTone: status.appineInstalled
                            ? StatusTone.ok
                            : StatusTone.busy,
                        bullets: const [
                          '应用内用户态 Linux 内核，免 Root、零 ptrace 开销，比 PRoot 更流畅省电',
                          '完整 Debian 13 (trixie) + GNU bash / apt，可直接装 git / python3 / node / Stdio MCP',
                          '宿主机 FUSE 直通挂载 ~/.gemini 与工作区；若遇兼容问题可一键切回 PRoot',
                        ],
                        selected: selected == LocalRuntimeMode.appine,
                        enabled: status.appineSupported || !anyOtherForAppine,
                        disabledHint: !status.appineSupported && anyOtherForAppine
                            ? '当前设备 (${status.abi}) 暂不支持 Appine（需 Android 11+ 与 arm64-v8a）'
                            : null,
                        onTap: () =>
                            setState(() => selected = LocalRuntimeMode.appine),
                      ),
                      const SizedBox(height: 12),
                      _RuntimeModeOptionCard(
                        icon: AppIcons.thisPhone,
                        tintColor: theme.colorScheme.secondary,
                        title: '原生运行（Android Bionic）',
                        badgeLabel: status.nativeInstalled
                            ? '已安装${status.nativeVersion != null ? ' v${status.nativeVersion}' : ''}'
                            : '最轻体积',
                        badgeTone: status.nativeInstalled
                            ? StatusTone.ok
                            : StatusTone.idle,
                        bullets: const [
                          '内核直跑、零翻译与容器层，启动最快、占用空间最小',
                          '直接访问手机存储路径，切换工作区免重启',
                          '仅内置 POSIX sh + toybox，无 git / python3 / node（重度开发建议用 Appine / PRoot / SSH）',
                        ],
                        selected: selected == LocalRuntimeMode.nativeBionic,
                        enabled: status.nativeSupported || !anyOtherForNative,
                        disabledHint: !status.nativeSupported && anyOtherForNative
                            ? '当前设备架构 (${status.abi}) 不支持原生 Android 包，请使用 Appine 或 PRoot'
                            : null,
                        onTap: () => setState(
                          () => selected = LocalRuntimeMode.nativeBionic,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _RuntimeModeOptionCard(
                        icon: AppIcons.terminal,
                        tintColor: dsh.success,
                        title: 'PRoot Linux（Ubuntu 24.04）',
                        badgeLabel: status.prootInstalled
                            ? '已安装${status.prootVersion != null ? ' v${status.prootVersion}' : ''}'
                            : status.prootBundled
                            ? '已内置镜像 · 兜底'
                            : '兜底方案',
                        badgeTone: status.prootInstalled
                            ? StatusTone.ok
                            : StatusTone.idle,
                        bullets: const [
                          '经典 PRoot + Ubuntu 24.04 + GNU bash / apt，完整保留作为稳定兜底',
                          '支持在手机本地直接跑 Stdio MCP、Shell Hooks 与各类脚本工具',
                          '采用 ptrace 路径重定向，磁盘占用与开销高于 Appine，可随时零重登切换',
                        ],
                        selected: selected == LocalRuntimeMode.proot,
                        enabled: status.prootSupported || !anyOtherForProot,
                        disabledHint: !status.prootSupported && anyOtherForProot
                            ? '当前设备架构 (${status.abi}) 暂不支持 PRoot 容器'
                            : null,
                        onTap: () =>
                            setState(() => selected = LocalRuntimeMode.proot),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 46),
                        ),
                        onPressed: isBusy
                            ? null
                            : () {
                                confirmed = true;
                                wantAutoInstall = !isSelectedInstalled;
                                Navigator.of(sheet).pop(selected);
                              },
                        icon: Icon(
                          isSelectedInstalled
                              ? AppIcons.play
                              : AppIcons.download,
                          size: 18,
                        ),
                        label: Text(primaryLabel),
                      ),
                      if (!isSelectedInstalled) ...[
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: isBusy
                              ? null
                              : () {
                                  confirmed = true;
                                  wantAutoInstall = false;
                                  Navigator.of(sheet).pop(selected);
                                },
                          child: const Text('仅保存此模式，稍后再安装'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  if (picked != null && confirmed) {
    await ref.read(localRuntimeProvider.notifier).switchRuntimeMode(
          picked,
          autoInstall: wantAutoInstall,
          autoStartIfInstalled: true,
        );
    if (context.mounted && !isFirstLaunch) {
      showBriefNotice(
        context,
        wantAutoInstall
            ? '已切换至${picked.label}，正在准备运行环境…'
            : '已切换至${picked.label}',
      );
    }
    return picked;
  }

  if (isFirstLaunch) {
    await ref.read(settingsProvider.notifier).markRuntimeModeChosen();
    final st = ref.read(localRuntimeProvider).status;
    if (ref.read(settingsProvider).autoStartLocalEngine &&
        st.phase == RuntimePhase.installed) {
      unawaited(ref.read(localRuntimeProvider.notifier).start());
    }
  }
  return null;
}

class _RuntimeModeOptionCard extends StatelessWidget {
  const _RuntimeModeOptionCard({
    required this.icon,
    required this.tintColor,
    required this.title,
    required this.badgeLabel,
    required this.badgeTone,
    required this.bullets,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.disabledHint,
  });

  final IconData icon;
  final Color tintColor;
  final String title;
  final String badgeLabel;
  final StatusTone badgeTone;
  final List<String> bullets;
  final bool selected;
  final bool enabled;
  final String? disabledHint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final borderColor = selected
        ? scheme.primary
        : (dark
              ? Colors.white.withValues(alpha: 0.1)
              : scheme.onSurface.withValues(alpha: 0.08));
    final fillColor = selected
        ? scheme.primary.withValues(alpha: dark ? 0.14 : 0.08)
        : (dark
              ? Colors.white.withValues(alpha: 0.04)
              : scheme.onSurface.withValues(alpha: 0.03));

    final shape = SquircleBorder(
      borderRadius: AppShape.radiusLg,
      side: BorderSide(color: borderColor, width: selected ? 1.5 : 0.75),
    );

    return Opacity(
      opacity: enabled ? 1.0 : 0.5,
      child: Material(
        color: fillColor,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: tintColor.withValues(alpha: 0.14),
                        shape: const SquircleBorder(
                          borderRadius: AppShape.radiusSm,
                        ),
                      ),
                      child: SizedBox.square(
                        dimension: 34,
                        child: Icon(icon, size: 18, color: tintColor),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: scheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          StatusChip(tone: badgeTone, label: badgeLabel),
                        ],
                      ),
                    ),
                    Icon(
                      selected ? AppIcons.radioOn : AppIcons.radioOff,
                      size: 20,
                      color: selected ? scheme.primary : dsh.textTertiary,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (final b in bullets)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.primary
                                  : dsh.textTertiary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            b,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (disabledHint != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    disabledHint!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: dsh.warning,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
