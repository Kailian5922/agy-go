// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../state/chat_state.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/liquid_controls.dart';
import '../common/sheet_navigator.dart';
import '../features/agy_extensions_pages.dart';
import '../theme/theme.dart';

/// Shared risk-confirmation dialog before enabling YOLO / unrestricted permissions.
Future<bool> confirmHighRiskAction(
  BuildContext context, {
  required String title,
  required String body,
  String? confirmLabel,
}) async {
  final dsh = DshColors.of(context);
  final resolvedConfirm = confirmLabel ?? context.tr('确认开启', 'Confirm');
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: Icon(AppIcons.riskWarning, color: dsh.danger, size: 28),
      title: Text(title),
      content: Text(
        body,
        style: Theme.of(dialog).textTheme.bodyMedium?.copyWith(height: 1.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(dialog.tr('取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: dsh.danger,
            foregroundColor: Theme.of(dialog).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(resolvedConfirm),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Floating compact status pill above [ComposerBar] showing active non-standard
/// execution mode or elevated tool permission (mirroring DSH Go's PermissionPill).
class PermissionStatusPill extends ConsumerWidget {
  const PermissionStatusPill({super.key, this.inline = false});

  /// When true, renders only the stadium pill without outer full-width padding
  /// so it can share one horizontal row with [ActivityStrip].
  final bool inline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final chat = ref.watch(
      chatProvider.select(
        (c) => (
          mode: c.sessionAgentMode,
          perm: c.sessionToolPermission,
          allowAll: c.allowAllForSession,
          extraDirs: c.additionalDirectories.length,
        ),
      ),
    );
    final effectiveMode = chat.mode ?? settings.agentMode;
    final effectivePerm = chat.perm ?? settings.toolPermission;

    final isYolo = effectivePerm == AgyToolPermission.alwaysProceed;
    final isAllowAllChat = chat.allowAll && !isYolo;
    final isPlan = effectiveMode == AgyAgentMode.plan;
    final isStrict = effectivePerm == AgyToolPermission.strict;
    final isSandbox = effectivePerm == AgyToolPermission.proceedInSandbox;

    if (!isYolo &&
        !isAllowAllChat &&
        !isPlan &&
        !isStrict &&
        !isSandbox &&
        chat.extraDirs == 0) {
      return const SizedBox.shrink();
    }

    final dsh = DshColors.of(context);
    final scheme = Theme.of(context).colorScheme;

    late final IconData icon;
    late final String label;
    late final Color tint;
    VoidCallback? quickReset;

    if (isPlan) {
      icon = AppIcons.planMode;
      label = context.tr('计划模式', 'Plan');
      tint = scheme.primary;
      quickReset = () => unawaited(
        ref.read(chatProvider.notifier).setExecutionMode(AgyAgentMode.standard),
      );
    } else if (isYolo) {
      icon = AppIcons.permissionRisky;
      label = context.tr('完全放行', 'Full Auto');
      tint = dsh.danger;
    } else if (isAllowAllChat) {
      icon = AppIcons.autoApprove;
      label = context.tr('本对话放行', 'Chat Auto');
      tint = dsh.warning;
      quickReset = () =>
          ref.read(chatProvider.notifier).allowAllForCurrentSession(false);
    } else if (isStrict) {
      icon = AppIcons.safeMode;
      label = context.tr('严格确认', 'Strict');
      tint = scheme.onSurfaceVariant;
    } else if (isSandbox) {
      icon = AppIcons.verified;
      label = context.tr('沙箱放行', 'Sandbox');
      tint = dsh.success;
    } else {
      icon = AppIcons.folder;
      label = context.tr('+${chat.extraDirs} 目录', '+${chat.extraDirs} dirs');
      tint = scheme.primary;
    }

    final pill = GlassSurface(
      tier: GlassTier.chrome,
      stadium: true,
      style: DshSurfaces.of(context).chrome.copyWith(
        hairline: tint.withValues(alpha: 0.4),
      ),
      onTap: () => unawaited(showApprovalModeSheet(context, ref)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: tint),
              const SizedBox(width: 5),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: tint,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (!inline &&
                  chat.extraDirs > 0 &&
                  (isYolo || isAllowAllChat || isPlan || isStrict || isSandbox)) ...[
                const SizedBox(width: 5),
                Text(
                  context.tr('· +${chat.extraDirs} 目录', '· +${chat.extraDirs} dirs'),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: dsh.textTertiary),
                ),
              ],
              const SizedBox(width: 3),
              if (quickReset != null)
                GestureDetector(
                  onTap: quickReset,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.all(1),
                    child: Icon(AppIcons.close, size: 13, color: tint),
                  ),
                )
              else
                Icon(AppIcons.disclosure, size: 13, color: tint),
            ],
          ),
        ),
      ),
    );

    if (inline) return pill;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.floatInset,
        0,
        AppSpace.floatInset,
        6,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
          child: Align(alignment: Alignment.centerLeft, child: pill),
        ),
      ),
    );
  }
}

/// Opens the official Antigravity Permission Preset picker bottom sheet.
Future<void> showApprovalModeSheet(BuildContext context, WidgetRef ref) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => const ApprovalModeSheetBody(),
  );
}

/// Official Antigravity 4-tier permission picker (`strict` / `request-review` /
/// `proceed-in-sandbox` / `always-proceed`) + a simple `/plan` read-only toggle.
class ApprovalModeSheetBody extends ConsumerWidget {
  const ApprovalModeSheetBody({super.key, this.onCloseSheet});

  final VoidCallback? onCloseSheet;

  IconData _permIcon(AgyToolPermission perm) => switch (perm) {
    AgyToolPermission.strict => AppIcons.safeMode,
    AgyToolPermission.requestReview => AppIcons.permissions,
    AgyToolPermission.proceedInSandbox => AppIcons.verified,
    AgyToolPermission.alwaysProceed => AppIcons.permissionRisky,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final chat = ref.watch(chatProvider);
    final activeMode = chat.sessionAgentMode ?? settings.agentMode;
    final activePerm = chat.sessionToolPermission ?? settings.toolPermission;
    final isPlan = activeMode == AgyAgentMode.plan;
    final dsh = DshColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final insideNested = SheetNavigator.maybeOf(context)?.canPop ?? false;

    void doneOrPop() {
      if (insideNested) {
        SheetNavigator.of(context).pop();
      } else {
        onCloseSheet?.call();
      }
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(context.tr('权限层级', 'Permissions')),
            SheetGroup(
              title: context.tr('Antigravity 官方权限预设', 'Antigravity permission presets'),
              children: [
                for (final perm in AgyToolPermission.values)
                  ListPageRow(
                    icon: _permIcon(perm),
                    iconColor: perm.isHighRisk
                        ? dsh.danger
                        : (perm == activePerm ? scheme.primary : null),
                    title: perm.label,
                    subtitle: perm.description,
                    subtitleMaxLines: 2,
                    danger: perm.isHighRisk && perm == activePerm,
                    trailing: perm == activePerm
                        ? Icon(
                            AppIcons.radioOn,
                            size: 20,
                            color: perm.isHighRisk ? dsh.danger : scheme.primary,
                          )
                        : Icon(
                            AppIcons.radioOff,
                            size: 20,
                            color: dsh.textTertiary,
                          ),
                    chevron: false,
                    onTap: () async {
                      if (perm.isHighRisk && activePerm != perm) {
                        final confirmed = await confirmHighRiskAction(
                          context,
                          title: context.tr('开启「完全放行」？', 'Enable Full Auto?'),
                          body: context.tr('开启后 Antigravity CLI 将跳过命令执行、文件修改与工具调用的逐次确认（等同 --dangerously-skip-permissions）。仅建议在受控工作区内使用；手机操控的支付安全闸门仍独立拦截。', 'Antigravity CLI will skip per-action prompts for commands, edits, and tools (same as --dangerously-skip-permissions). Use only in trusted workspaces; phone payment safety gates remain active.'),
                          confirmLabel: context.tr('确认放行', 'Enable'),
                        );
                        if (!confirmed) return;
                      }
                      await ref
                          .read(chatProvider.notifier)
                          .setSessionToolPermission(perm);
                      if (context.mounted) {
                        showBriefNotice(
                          context,
                          context.tr('权限已切换为「${perm.label}」', 'Permission set to "${perm.label}"'),
                        );
                      }
                    },
                  ),
              ],
            ),
            SheetGroup(
              title: context.tr('快捷选项', 'Quick options'),
              children: [
                ListPageRow(
                  icon: AppIcons.planMode,
                  iconColor: isPlan ? scheme.primary : null,
                  title: context.tr('计划模式（/plan）', 'Plan mode (/plan)'),
                  subtitle: context.tr('只读调研并先输出方案，经你同意后再修改代码', 'Read-only research and plan before editing code'),
                  trailing: LiquidToggle(
                    value: isPlan,
                    onChanged: (v) async {
                      await ref
                          .read(chatProvider.notifier)
                          .setExecutionMode(
                            v ? AgyAgentMode.plan : AgyAgentMode.standard,
                          );
                    },
                  ),
                  chevron: false,
                  onTap: () async {
                    await ref
                        .read(chatProvider.notifier)
                        .setExecutionMode(
                          isPlan ? AgyAgentMode.standard : AgyAgentMode.plan,
                        );
                  },
                ),
                ListPageRow(
                  icon: AppIcons.setDefault,
                  title: context.tr('将「${activePerm.label}」设为全局默认', 'Set "${activePerm.label}" as default'),
                  subtitle: context.tr('同步写入 ~/.gemini/antigravity-cli/settings.json', 'Writes to ~/.gemini/antigravity-cli/settings.json'),
                  chevron: false,
                  onTap: () async {
                    if (activePerm.isHighRisk &&
                        settings.toolPermission !=
                            AgyToolPermission.alwaysProceed) {
                      final confirmed = await confirmHighRiskAction(
                        context,
                        title: context.tr('将「完全放行」设为全局默认？', 'Set Full Auto as global default?'),
                        body: context.tr('这会写入 settings.json，之后每次新建会话与重启引擎都会自动放行工具调用。', 'Writes to settings.json so all new chats and engine restarts auto-approve tool calls.'),
                        confirmLabel: context.tr('设为默认', 'Set default'),
                      );
                      if (!confirmed) return;
                    }
                    await ref
                        .read(settingsProvider.notifier)
                        .setToolPermission(activePerm);
                    if (context.mounted) {
                      showBriefNotice(
                        context,
                        context.tr('已保存为新对话默认权限', 'Saved as default for new chats'),
                      );
                      doneOrPop();
                    }
                  },
                ),
                ListPageRow(
                  icon: AppIcons.configure,
                  title: context.tr('高级规则（allow / ask / deny）', 'Advanced rules (allow / ask / deny)'),
                  subtitle: context.tr('按命令、路径与 MCP 服务器精细配置 settings.json', 'Fine-tune settings.json by command, path, and MCP server'),
                  onTap: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AgyEngineParamsPage(),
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
