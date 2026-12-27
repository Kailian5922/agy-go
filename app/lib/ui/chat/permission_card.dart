// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'package:acp_client/acp_client.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../common/app_haptics.dart';
import '../theme/theme.dart';
import 'tool_format.dart';

/// Approval card mirroring DSH Go's ApprovalCard:
/// 1px warning hairline, shield header, monospace command/path well,
/// equal-width Decline / Allow Once buttons, and low-emphasis Allow All link.
class PermissionCard extends StatelessWidget {
  const PermissionCard({
    super.key,
    required this.pending,
    required this.onSelect,
    required this.onCancel,
    this.onAllowAllForChat,
  });

  final PendingPermission pending;
  final void Function(String optionId) onSelect;
  final VoidCallback onCancel;
  final void Function(String allowOptionId)? onAllowAllForChat;

  String _title(BuildContext context, AcpToolCall tc) => switch (tc.kind) {
    AcpToolKind.execute => context.tr('允许运行这条命令？', 'Allow running this command?'),
    AcpToolKind.edit => context.tr('允许修改这个文件？', 'Allow editing this file?'),
    AcpToolKind.delete => context.tr('允许删除文件？', 'Allow deleting this file?'),
    AcpToolKind.fetch => context.tr('允许访问外部网络？', 'Allow network access?'),
    _ => context.tr('允许执行此操作？', 'Allow this action?'),
  };

  @override
  Widget build(BuildContext context) {
    final req = pending.request;
    final tc = req.toolCall;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);

    final allowOpt = req.options.where((o) => o.kind.isAllow).firstOrNull;
    final rejectOpt = req.options.where((o) => !o.kind.isAllow).firstOrNull;
    final formatted = formatToolSummary(tc, compact: false);
    final codeSummary = formatted.isNotEmpty
        ? formatted
        : (tc.name ?? context.tr('执行工具调用', 'Run tool call'));

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      style: surfaces.card.copyWith(
        hairline: dsh.warning.withValues(alpha: 0.55),
        hairlineWidth: 1.0,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(AppIcons.approval, size: 18, color: dsh.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _title(context, tc),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onSurface,
                    ),
                  ),
                ),
                Text(
                  tc.kind.name,
                  style: AppType.monoLabel(color: dsh.textTertiary),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DecoratedBox(
              decoration: ShapeDecoration(
                color: dsh.codeWellBg,
                shape: AppShape.outlined(dsh.codeWellBorder, radius: 12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Text(
                  tc.kind == AcpToolKind.execute ? '\$ $codeSummary' : codeSummary,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.monoSmall(color: dsh.codeWellFg).copyWith(
                    fontSize: 12.5,
                  ),
                ),
              ),
            ),
            if (tc.locations.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                tc.locations.map((l) => displayToolPath(l.path)).join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppType.monoLabel(color: dsh.textTertiary),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      AppHaptics.tap();
                      if (rejectOpt != null) {
                        onSelect(rejectOpt.optionId);
                      } else {
                        onCancel();
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      side: BorderSide(
                        color: colors.outline.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      rejectOpt?.name ?? context.tr('拒绝', 'Decline'),
                    ),
                  ),
                ),
                if (allowOpt != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        AppHaptics.confirm();
                        onSelect(allowOpt.optionId);
                      },
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(allowOpt.name),
                    ),
                  ),
                ],
              ],
            ),
            if (allowOpt != null && onAllowAllForChat != null) ...[
              const SizedBox(height: 4),
              Center(
                child: TextButton(
                  onPressed: () {
                    AppHaptics.confirm();
                    onAllowAllForChat!(allowOpt.optionId);
                  },
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    foregroundColor: dsh.textTertiary,
                    textStyle: theme.textTheme.labelMedium,
                  ),
                  child: Text(context.tr('本对话都允许', 'Allow all in chat')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
