// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../state/chat_state.dart';
import '../../state/pet_state.dart';
import '../../state/phone_scripts_state.dart';
import '../../state/phone_state.dart';
import '../../state/runtime_state.dart';
import '../common/app_haptics.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/overview_card.dart';
import '../common/settings_widgets.dart';
import '../common/status_dot.dart';
import '../pet/starling_pet.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'virtual_display_preview_page.dart';

/// Inline SafetyGate approval card matching DSH Go's ApprovalCard visual hierarchy.
class PhoneApprovalCard extends StatelessWidget {
  const PhoneApprovalCard({
    super.key,
    required this.prompt,
    required this.onApprove,
    required this.onDeny,
  });

  final PhoneApprovalPrompt prompt;
  final VoidCallback onApprove;
  final VoidCallback onDeny;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final accent = prompt.isHighRisk ? dsh.danger : dsh.warning;

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      style: surfaces.card.copyWith(
        hairline: accent.withValues(alpha: 0.6),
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
                Icon(
                  prompt.isHighRisk
                      ? AppIcons.securityWarning
                      : AppIcons.phoneControl,
                  size: 18,
                  color: accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    prompt.isHighRisk
                        ? context.tr('高风险手机操作确认', 'High-Risk Phone Action')
                        : context.tr('手机操控确认', 'Phone Control Confirmation'),
                    style: theme.textTheme.titleSmall?.copyWith(color: accent),
                  ),
                ),
                Text(
                  prompt.tool,
                  style: AppType.monoLabel(color: dsh.textTertiary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              prompt.summary,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              prompt.reason,
              style: theme.textTheme.bodySmall?.copyWith(
                color: dsh.textTertiary,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      foregroundColor: dsh.danger,
                      side: BorderSide(color: dsh.danger.withValues(alpha: 0.5)),
                    ),
                    onPressed: () {
                      AppHaptics.tap();
                      onDeny();
                    },
                    child: Text(context.tr('拒绝', 'Deny')),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: () {
                      AppHaptics.confirm();
                      onApprove();
                    },
                    child: Text(context.tr('允许执行', 'Allow')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class PhoneControlScreen extends ConsumerWidget {
  const PhoneControlScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(phoneControlProvider);
    final pet = ref.watch(petSettingsProvider);
    final runtime = ref.watch(localRuntimeProvider).status;
    final hasActiveChat = ref.watch(
      chatProvider.select((c) => c.hasAnyRunningSession),
    );
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    final fullyReady = phone.enabled && phone.backendReady;

    final String overviewTitle;
    if (fullyReady && phone.mcpClientConnected) {
      overviewTitle = context.tr(
        '手机操控已完全就绪（${phone.activeBackendLabel}）',
        'Phone Control Ready (${phone.activeBackendLabel})',
      );
    } else if (fullyReady) {
      overviewTitle = context.tr(
        '手机操控已就绪（${phone.activeBackendLabel}）',
        'Phone Control Ready (${phone.activeBackendLabel})',
      );
    } else if (phone.enabled &&
        phone.backendMode == PhoneBackendMode.shizuku &&
        !phone.shizukuReady) {
      overviewTitle = phone.shizukuRunning
          ? context.tr('还差一步：授权 Shizuku', 'One step left: Authorize Shizuku')
          : context.tr('请先激活 Shizuku 服务', 'Start Shizuku service first');
    } else if (phone.enabled && phone.accessibilityStuckInSettings) {
      overviewTitle = context.tr(
        '无障碍服务未绑定，请重开一次或授权 Shizuku',
        'Accessibility unbound; toggle off/on or authorize Shizuku',
      );
    } else if (phone.enabled && phone.likelyBlockedByRestrictedSettings) {
      overviewTitle = context.tr(
        '需授权 Shizuku 或解除「受限设置」',
        'Authorize Shizuku or allow Restricted Settings',
      );
    } else if (phone.enabled) {
      overviewTitle = context.tr(
        '还差一步：授权 Shizuku 或开启无障碍',
        'One step left: Shizuku or Accessibility',
      );
    } else {
      overviewTitle = context.tr('手机操控未开启', 'Phone Control is Off');
    }

    final String overviewSubtitle;
    if (phone.mcpUrl != null) {
      final clientPart = phone.mcpClientConnected
          ? context.tr('agy 已接入 · 14 个工具', 'agy connected · 14 tools')
          : (runtime.isRunning
                ? context.tr(
                    '已写入 mcp_config.json · 等待新会话或重载引擎接入',
                    'Saved to mcp_config.json · Restart engine or start new chat',
                  )
                : context.tr('已写入 mcp_config.json', 'Saved to mcp_config.json'));
      overviewSubtitle = '${phone.mcpUrl}（$clientPart）';
    } else {
      overviewSubtitle = context.tr(
        '开启后将自动写入 ~/.gemini/config/mcp_config.json 并挂载给本机 agy',
        'Writes ~/.gemini/config/mcp_config.json for local agy when enabled',
      );
    }

    final String shizukuStatusLabel;
    if (phone.shizukuReady && phone.shizukuServiceConnected) {
      shizukuStatusLabel = context.tr(
        '已连接（UID ${phone.shizukuUid ?? 2000}）',
        'Connected (UID ${phone.shizukuUid ?? 2000})',
      );
    } else if (phone.shizukuReady) {
      shizukuStatusLabel = context.tr('已授权', 'Authorized');
    } else if (phone.shizukuRunning) {
      shizukuStatusLabel = context.tr('待授权', 'Pending');
    } else if (phone.shizukuInstalled) {
      shizukuStatusLabel = context.tr('未启动', 'Stopped');
    } else {
      shizukuStatusLabel = context.tr('未安装', 'Not Installed');
    }

    final String footerText = context.tr(
      '当前引擎：${phone.activeBackendLabel} · Shizuku：$shizukuStatusLabel · 无障碍：${phone.accessibilityConnected ? "已连接" : tr("未开启", 'Off')}',
      'Engine: ${phone.activeBackendLabel} · Shizuku: $shizukuStatusLabel · Accessibility: ${phone.accessibilityConnected ? "Connected" : "Off"}',
    );

    final selfCheck = phone.lastSelfCheck;

    return AppPage.list(
      title: context.tr('手机操控', 'Phone Control'),
      subtitle: Text(
        context.tr(
          'Shizuku 特权引擎（Ruto 虚拟屏方案）+ 无障碍双模，通过 MCP 让 agy 安全操控手机',
          'Dual-mode Shizuku (Ruto virtual display) + Accessibility MCP control',
        ),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('刷新状态', 'Refresh status'),
          onPressed: () => ref.read(phoneControlProvider.notifier).refresh(),
        ),
      ],
      children: [
        OverviewCard(
          leading: OverviewGlyph(
            AppIcons.phoneControl,
            tint: fullyReady ? 4 : 3,
          ),
          title: Text(overviewTitle),
          subtitle: Text(overviewSubtitle),
          footer: OverviewFooter(
            tone: fullyReady
                ? StatusTone.ok
                : phone.enabled
                ? StatusTone.warn
                : StatusTone.idle,
            text: footerText,
          ),
        ),
        if (phone.pendingApprovals.isNotEmpty)
          for (final prompt in phone.pendingApprovals)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: PhoneApprovalCard(
                prompt: prompt,
                onApprove: () => ref
                    .read(phoneControlProvider.notifier)
                    .resolveApproval(prompt.id, approved: true),
                onDeny: () => ref
                    .read(phoneControlProvider.notifier)
                    .resolveApproval(prompt.id, approved: false),
              ),
            ),
        SettingsSection(
          title: context.tr('总开关与操控引擎（Ruto-GLM 融合方案）', 'Control Switch & Engine (Ruto-GLM)'),
          footer: Text(phone.backendMode.description),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.phoneControl,
              tint: 3,
              title: context.tr('启用 MCP 手机操控', 'Enable MCP Phone Control'),
              subtitle: context.tr(
                '启动常驻本机 HTTP MCP（支持点击/双击/长按/缓动滑动/辅助输入法/后台虚拟屏）',
                'Run local HTTP MCP (tap, swipe, IME input & virtual display)',
              ),
              value: phone.enabled,
              onChanged: (v) async {
                await ref.read(phoneControlProvider.notifier).setEnabled(v);
                if (!context.mounted) return;
                if (v && runtime.isRunning && hasActiveChat) {
                  showBriefNotice(
                    context,
                    context.tr(
                      '已启用；当前对话完成后点击「重载本机引擎」即可接入',
                      'Enabled; reload local engine after this chat finishes',
                    ),
                  );
                }
              },
            ),
            SettingsSegmentTile<PhoneBackendMode>(
              icon: AppIcons.configure,
              tint: 4,
              title: context.tr('底层操控引擎', 'Backend Engine'),
              segments: [
                PillSegment(PhoneBackendMode.auto, context.tr('自动优先', 'Auto')),
                PillSegment(PhoneBackendMode.shizuku, context.tr('仅 Shizuku', 'Shizuku')),
                PillSegment(PhoneBackendMode.accessibility, context.tr('仅无障碍', 'Accessibility')),
              ],
              selected: phone.backendMode,
              onChanged: (mode) => unawaited(
                ref.read(phoneControlProvider.notifier).setBackendMode(mode),
              ),
            ),
            SettingsTile(
              icon: AppIcons.power,
              tint: 4,
              title: phone.shizukuReady
                  ? context.tr('Shizuku 特权引擎已授权', 'Shizuku Authorized')
                  : phone.shizukuRunning
                  ? context.tr('请求 Shizuku 授权（推荐）', 'Authorize Shizuku (Recommended)')
                  : phone.shizukuInstalled
                  ? context.tr('打开 Shizuku 并启动服务', 'Open Shizuku & Start Service')
                  : context.tr('未检测到 Shizuku', 'Shizuku Not Detected'),
              subtitle: phone.shizukuReady
                  ? context.tr(
                      '支持系统级输入注入、稳定截屏、辅助中文输入法与后台虚拟屏操控',
                      'Enables system input, screenshots, IME & virtual display',
                    )
                  : phone.shizukuRunning
                  ? context.tr(
                      'Shizuku 正在运行，点此一键弹出系统授权框',
                      'Shizuku is running; tap to request permission',
                    )
                  : phone.shizukuInstalled
                  ? context.tr(
                      '请通过无线调试启动 Shizuku 后返回授权',
                      'Start Shizuku via Wireless Debugging, then return',
                    )
                  : context.tr(
                      '安装并激活 Shizuku 后可解锁后台虚拟屏、免受限设置与更强点击/中文输入',
                      'Install Shizuku for virtual displays & enhanced input',
                    ),
              value: Text(
                shizukuStatusLabel,
                style: TextStyle(
                  color: phone.shizukuReady ? dsh.success : dsh.warning,
                ),
              ),
              onTap: () async {
                final ctrl = ref.read(phoneControlProvider.notifier);
                if (phone.shizukuRunning) {
                  final ok = await ctrl.requestShizukuPermission();
                  if (!context.mounted) return;
                  final ready = ref.read(phoneControlProvider).shizukuReady;
                  if (ready) {
                    showBriefNotice(
                      context,
                      context.tr('Shizuku 特权引擎已就绪', 'Shizuku engine is ready'),
                    );
                  } else if (!ok) {
                    showBriefNotice(
                      context,
                      context.tr(
                        '未能拉起 Shizuku 授权，请确认 Shizuku 版本 ≥ v11',
                        'Could not prompt Shizuku permission (requires v11+)',
                      ),
                    );
                  }
                } else if (phone.shizukuInstalled) {
                  final opened = await ctrl.openShizukuApp();
                  if (!opened && context.mounted) {
                    showBriefNotice(
                      context,
                      context.tr('无法打开 Shizuku 应用', 'Could not open Shizuku app'),
                    );
                  }
                } else {
                  showBriefNotice(
                    context,
                    context.tr(
                      '请先安装并激活 Shizuku（shizuku.rikka.app）',
                      'Install & start Shizuku first (shizuku.rikka.app)',
                    ),
                  );
                }
              },
            ),
            SettingsTile(
              icon: AppIcons.accessibility,
              tint: 4,
              title: context.tr('系统无障碍设置（免 Shizuku 回退）', 'Accessibility Settings (Fallback)'),
              subtitle: phone.accessibilityStuckInSettings
                  ? context.tr(
                      '系统已启用但未绑定，请关闭后再重新打开「AGY Go 手机操控」',
                      'Enabled but unbound; toggle AGY Go Phone Control off/on',
                    )
                  : context.tr(
                      '在已下载的应用中找到「AGY Go 手机操控」并开启；与 Shizuku 同时开启可加速读屏',
                      'Enable "AGY Go Phone Control" in Downloaded apps',
                    ),
              value: Text(
                phone.accessibilityConnected
                    ? context.tr('已连接', 'Connected')
                    : phone.accessibilityStuckInSettings
                    ? context.tr('需重开', 'Re-toggle')
                    : context.tr('去开启', 'Enable'),
                style: TextStyle(
                  color: phone.accessibilityConnected
                      ? dsh.success
                      : dsh.warning,
                ),
              ),
              onTap: () => ref
                  .read(phoneControlProvider.notifier)
                  .openAccessibilitySettings(),
            ),
            if (!phone.accessibilityConnected && !phone.shizukuReady)
              SettingsTile(
                icon: AppIcons.securityWarning,
                tint: 3,
                title: context.tr('打开应用信息（解除受限设置）', 'Open App Info (Restricted Settings)'),
                subtitle: context.tr(
                  '解决 Android 13+/MIUI/HyperOS 无障碍开关灰显无法开启',
                  'Allow restricted settings on Android 13+/MIUI/HyperOS',
                ),
                onTap: () =>
                    ref.read(phoneControlProvider.notifier).openAppDetails(),
              ),
            SettingsTile(
              icon: AppIcons.done,
              tint: 1,
              title: phone.isChecking
                  ? context.tr('正在自检连接…', 'Running self-check…')
                  : context.tr('一键自检手机操控连接', 'Run Connection Self-Check'),
              subtitle: selfCheck != null
                  ? selfCheck.summary
                  : context.tr(
                      '实测本地 MCP 环回通信、mcp_config.json、Shizuku 与无障碍读屏',
                      'Test local MCP, mcp_config.json, Shizuku & Accessibility',
                    ),
              onTap: phone.isChecking
                  ? null
                  : () async {
                      final report = await ref
                          .read(phoneControlProvider.notifier)
                          .runSelfCheck();
                      if (report != null && context.mounted) {
                        showBriefNotice(context, report.summary);
                      }
                    },
            ),
            if (phone.enabled && runtime.isRunning && !phone.mcpClientConnected)
              SettingsTile(
                icon: AppIcons.refresh,
                tint: 0,
                title: context.tr('重载本机引擎立即接入 MCP', 'Reload Engine to Connect MCP'),
                subtitle: hasActiveChat
                    ? context.tr(
                        '当前有运行中的对话，请等完成后再重载',
                        'Wait for the active chat to finish before reloading',
                      )
                    : context.tr(
                        '让正在运行的 agy acp 立即重新加载最新 14 个 phone_* MCP 工具',
                        'Reload agy acp to pick up all 14 phone_* MCP tools',
                      ),
                onTap: hasActiveChat
                    ? () => showBriefNotice(
                        context,
                        context.tr(
                          '当前有对话运行中，完成后可重载',
                          'Chat is running; reload once finished',
                        ),
                      )
                    : () {
                        unawaited(
                          ref.read(localRuntimeProvider.notifier).restart(),
                        );
                        showBriefNotice(
                          context,
                          context.tr(
                            '正在重载本机引擎以接入手机操控 MCP…',
                            'Reloading local engine for Phone Control MCP…',
                          ),
                        );
                      },
              ),
            if (phone.enabled)
              SettingsTile(
                icon: AppIcons.stop,
                title: context.tr('紧急停止并销毁后台虚拟屏', 'Emergency Stop & Close Displays'),
                danger: true,
                chevron: false,
                onTap: () =>
                    ref.read(phoneControlProvider.notifier).emergencyStop(),
              ),
          ],
        ),
        SettingsSection(
          title: context.tr('后台虚拟屏幕（AI 后台操控 · 不抢占主屏）', 'Background Virtual Displays'),
          footer: Text(
            context.tr(
              '借助 Shizuku 创建独立虚拟屏幕后，AI 可通过 phone_create_display / displayId 在后台运行并操作应用，你可随时点击虚拟屏实时查看画面或手动触控接管。',
              'Create isolated virtual screens via Shizuku so AI can run apps in the background. Tap any display to preview or take over.',
            ),
          ),
          children: [
            SettingsTile(
              icon: AppIcons.add,
              tint: 2,
              title: phone.isCreatingDisplay
                  ? context.tr('正在创建后台虚拟屏…', 'Creating virtual display…')
                  : context.tr('新建后台虚拟屏幕', 'New Virtual Display'),
              subtitle: phone.shizukuReady
                  ? context.tr(
                      '创建与手机主屏同分辨率的隔离虚拟屏，支持直接预览与 AI 后台操作',
                      'Create an isolated display matching screen resolution',
                    )
                  : context.tr(
                      '需先完成上方 Shizuku 授权后可用',
                      'Requires Shizuku authorization above',
                    ),
              onTap: phone.isCreatingDisplay
                  ? null
                  : () async {
                      if (!phone.shizukuReady) {
                        showBriefNotice(
                          context,
                          context.tr('请先激活并授权 Shizuku', 'Start and authorize Shizuku first'),
                        );
                        return;
                      }
                      final created = await ref
                          .read(phoneControlProvider.notifier)
                          .createVirtualDisplay();
                      if (!context.mounted) return;
                      if (created != null) {
                        showBriefNotice(
                          context,
                          context.tr(
                            '已创建虚拟屏 #${created.displayId}（${created.width}×${created.height}）',
                            'Created display #${created.displayId} (${created.width}×${created.height})',
                          ),
                        );
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                VirtualDisplayPreviewPage(display: created),
                          ),
                        );
                      } else {
                        final err = ref
                            .read(phoneControlProvider.notifier)
                            .lastDisplayError;
                        showBriefNotice(
                          context,
                          err ??
                              context.tr(
                                '创建虚拟屏失败，请检查 Shizuku 状态',
                                'Failed to create virtual display; check Shizuku',
                              ),
                        );
                      }
                    },
            ),
            if (phone.virtualDisplays.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Text(
                  context.tr(
                    '当前没有活跃的后台虚拟屏。你也可以直接对 AI 说「新建一个后台虚拟屏并打开某应用」。',
                    'No active virtual displays. You can also ask AI to create one and open an app.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: dsh.textTertiary,
                  ),
                ),
              )
            else
              for (final disp in phone.virtualDisplays)
                SettingsTile(
                  icon: AppIcons.preview,
                  tint: 4,
                  title: context.tr(
                    '虚拟屏 #${disp.displayId} · ${disp.name}',
                    'Display #${disp.displayId} · ${disp.name}',
                  ),
                  subtitle:
                      '${disp.width}×${disp.height} · ${disp.densityDpi}dpi${disp.foregroundPackage != null ? " · ${disp.foregroundPackage}" : ""}',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.tr('预览接管', 'Preview'),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: context.tr('销毁虚拟屏', 'Close display'),
                        icon: Icon(
                          AppIcons.delete,
                          size: 18,
                          color: dsh.danger,
                        ),
                        onPressed: () async {
                          final ok = await ref
                              .read(phoneControlProvider.notifier)
                              .releaseDisplay(disp.displayId);
                          if (context.mounted) {
                            showBriefNotice(
                              context,
                              ok
                                  ? context.tr(
                                      '已销毁虚拟屏 #${disp.displayId}',
                                      'Closed display #${disp.displayId}',
                                    )
                                  : context.tr('销毁失败', 'Failed to close display'),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  chevron: false,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VirtualDisplayPreviewPage(display: disp),
                    ),
                  ),
                ),
          ],
        ),
        if (selfCheck != null)
          SettingsSection(
            title: context.tr('自检结果明细', 'Self-Check Details'),
            children: [
              SettingsTile(
                icon: selfCheck.mcpProbeOk ? AppIcons.done : AppIcons.warning,
                tinted: false,
                title: context.tr('本地 MCP 环回服务', 'Local MCP Loopback Server'),
                subtitle: selfCheck.mcpProbeDetail,
                chevron: false,
              ),
              SettingsTile(
                icon: selfCheck.mcpConfigOk ? AppIcons.done : AppIcons.warning,
                tinted: false,
                title: context.tr('Antigravity MCP 配置文件', 'Antigravity MCP Config'),
                subtitle: selfCheck.mcpConfigOk
                    ? context.tr(
                        '~/.gemini/config/mcp_config.json 已同步 serverUrl',
                        'serverUrl synced in ~/.gemini/config/mcp_config.json',
                      )
                    : context.tr(
                        '未检测到有效 serverUrl 配置',
                        'No valid serverUrl found',
                      ),
                chevron: false,
              ),
              SettingsTile(
                icon:
                    selfCheck.shizukuPermissionGranted &&
                        selfCheck.shizukuServiceConnected &&
                        (selfCheck.activeBackend != 'shizuku' ||
                            selfCheck.screenReadOk)
                    ? AppIcons.done
                    : AppIcons.warning,
                tinted: false,
                title: context.tr('Shizuku 特权引擎（Ruto 方案）', 'Shizuku Engine (Ruto)'),
                subtitle: selfCheck.shizukuPermissionGranted &&
                        selfCheck.shizukuServiceConnected
                    ? (selfCheck.activeBackend == 'shizuku' &&
                              (selfCheck.screenReadDetail?.isNotEmpty ?? false)
                          ? selfCheck.screenReadDetail!
                          : context.tr(
                              'UserService 已连接，支持后台虚拟屏与系统级注入',
                              'UserService connected; virtual display & input ready',
                            ))
                    : selfCheck.shizukuRunning
                    ? context.tr('Shizuku 运行中但未授权', 'Shizuku running, not authorized')
                    : (selfCheck.shizukuInstalled
                          ? context.tr('已安装但未启动', 'Installed, not running')
                          : context.tr('未安装', 'Not installed')),
                chevron: false,
              ),
              SettingsTile(
                icon: selfCheck.accessibilityConnected
                    ? AppIcons.done
                    : AppIcons.warning,
                tinted: false,
                title: context.tr('无障碍服务与读屏', 'Accessibility & Screen Reader'),
                subtitle: selfCheck.accessibilityConnected
                    ? (selfCheck.activeBackend == 'accessibility' &&
                              (selfCheck.screenReadDetail?.isNotEmpty ?? false)
                          ? selfCheck.screenReadDetail!
                          : (selfCheck.screenReadOk
                                ? context.tr('已绑定，读屏正常', 'Bound and reading screen')
                                : context.tr('已绑定', 'Bound')))
                    : context.tr('未绑定到系统无障碍服务', 'Not bound to Accessibility'),
                chevron: false,
              ),
              SettingsTile(
                icon: selfCheck.mcpClientConnected
                    ? AppIcons.done
                    : AppIcons.askAi,
                tinted: false,
                title: context.tr('agy 引擎 MCP 握手状态', 'agy MCP Handshake'),
                subtitle: selfCheck.mcpClientConnected
                    ? context.tr(
                        'agy 已完成 initialize 握手，可直接调用 14 个 phone_* 工具',
                        'agy initialized; 14 phone_* tools available',
                      )
                    : context.tr(
                        '尚未收到 agy 握手请求（可点上方「重载本机引擎立即接入 MCP」）',
                        'No handshake yet; tap "Reload Engine" above',
                      ),
                chevron: false,
              ),
            ],
          ),
        SettingsSection(
          title: context.tr('应用外悬浮输入与快捷审批（DSH Go 方案）', 'Floating Overlay Input & Approvals'),
          footer: Text(
            context.tr(
              '开启后切出 AGY Go 到微信、浏览器等其他应用时，靠边悬浮球可单击直接弹出悬浮输入框「问一句」，操控确认也会以悬浮卡片弹出，无需切回应用。',
              'Show an edge bubble over other apps for quick prompts and floating approval cards.',
            ),
          ),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.overlayBall,
              tint: 1,
              title: context.tr('启用应用外悬浮输入球', 'Enable Floating Input Bubble'),
              subtitle: pet.canDrawOverlays
                  ? context.tr(
                      '已获悬浮窗权限，切到其他应用时自动显示',
                      'Overlay permission granted; shows over other apps',
                    )
                  : pet.canUseAccessibilityOverlay
                  ? context.tr(
                      '通过无障碍悬浮显示（免额外悬浮窗权限）',
                      'Shown via Accessibility overlay',
                    )
                  : context.tr(
                      '开启无障碍服务或授予「显示在其他应用上层」权限后可用',
                      'Requires Accessibility or Display over other apps',
                    ),
              value: pet.showSystemOverlay,
              onChanged: (v) async {
                final ok = await ref
                    .read(petSettingsProvider.notifier)
                    .setShowSystemOverlay(v);
                if (v && !ok && context.mounted) {
                  showBriefNotice(
                    context,
                    context.tr(
                      '请授予悬浮窗权限或先开启无障碍服务后返回开启',
                      'Grant overlay permission or enable Accessibility first',
                    ),
                  );
                }
              },
            ),
            SettingsTile(
              icon: AppIcons.pet,
              tint: 2,
              title: context.tr('更多悬浮球与输入条设置', 'More Bubble & Input Settings'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PetSettingsPage(),
                ),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('安全确认档位（SafetyGate）', 'Safety Approval Level (SafetyGate)'),
          footer: Text(
            context.tr(
              '无论选择何种档位，银行、支付、密码管理器以及包含「支付、转账、验证码、卸载、删除」等关键词的修改操作均强制拦截确认。',
              'Banking, payments, password managers, and destructive actions always require confirmation.',
            ),
          ),
          children: [
            for (final mode in PhoneSafetyMode.values)
              SettingsTile(
                icon: switch (mode) {
                  PhoneSafetyMode.confirmAll => AppIcons.askFirst,
                  PhoneSafetyMode.confirmSensitive => AppIcons.askPerTask,
                  PhoneSafetyMode.autoNonFinancial => AppIcons.noConfirm,
                },
                tint: 3,
                title: mode.label,
                subtitle: mode.description,
                chevron: false,
                trailing: Icon(
                  phone.safetyMode == mode
                      ? AppIcons.radioOn
                      : AppIcons.radioOff,
                  size: 20,
                  color: phone.safetyMode == mode
                      ? theme.colorScheme.primary
                      : dsh.textTertiary,
                ),
                onTap: () =>
                    ref.read(phoneControlProvider.notifier).setSafetyMode(mode),
              ),
          ],
        ),
        SettingsSection(
          title: context.tr('分应用权限规则（独立覆盖）', 'Per-App Permission Rules'),
          footer: Text(
            context.tr(
              '可针对单个 App 包名设定「始终确认」「禁止操控」或「放行非敏感操作」。无论怎么配置，金融/支付/密码类受保护应用与敏感操作关键词底线始终强制生效。',
              'Override rules by package name. Financial, payment, and password apps remain protected.',
            ),
          ),
          children: [
            SettingsTile(
              key: const ValueKey('phone-add-app-rule'),
              icon: AppIcons.add,
              tint: 4,
              title: context.tr('添加应用规则', 'Add App Rule'),
              subtitle: context.tr(
                '按包名指定单独放行、始终确认或禁止 AI 操控',
                'Allow, always ask, or block AI control by package',
              ),
              onTap: () => unawaited(_showAddAppRuleSheet(context, ref)),
            ),
            if (phone.appRules.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Text(
                  context.tr(
                    '暂无自定义分应用规则（全部应用跟随上方全局 SafetyGate 档位）。',
                    'No custom per-app rules yet (all apps follow SafetyGate above).',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: dsh.textTertiary,
                  ),
                ),
              )
            else
              for (final entry in phone.appRules.entries)
                SettingsTile(
                  icon: switch (entry.value) {
                    PhoneAppRule.alwaysDeny => AppIcons.securityWarning,
                    PhoneAppRule.alwaysAsk => AppIcons.askFirst,
                    PhoneAppRule.allowNonSensitive => AppIcons.verified,
                  },
                  tint: entry.value == PhoneAppRule.alwaysDeny ? 3 : 4,
                  title: entry.key,
                  subtitle: entry.value.label,
                  chevron: false,
                  trailing: IconButton(
                    icon: const Icon(AppIcons.delete, size: 18),
                    tooltip: context.tr('移除规则', 'Remove rule'),
                    onPressed: () => unawaited(
                      ref
                          .read(phoneControlProvider.notifier)
                          .setAppRule(entry.key, null),
                    ),
                  ),
                ),
          ],
        ),
        _PhoneScriptsSection(auditLog: phone.auditLog),
        SettingsSection(
          title: context.tr('近期操控审计日志', 'Recent Control Audit Log'),
          children: [
            if (phone.auditLog.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  context.tr(
                    '暂无操控记录。开启后在对话中调用 phone_* 工具即可实时看到操作审计。',
                    'No actions logged yet. Calls to phone_* tools appear here.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: dsh.textTertiary,
                  ),
                ),
              )
            else
              for (final item in phone.auditLog.take(25))
                SettingsTile(
                  icon: item.outcome == 'ok' ? AppIcons.done : AppIcons.warning,
                  tinted: false,
                  title: '${item.tool} · ${item.summary}',
                  subtitle:
                      '${item.at.hour.toString().padLeft(2, '0')}:${item.at.minute.toString().padLeft(2, '0')}:${item.at.second.toString().padLeft(2, '0')} · ${item.outcome}',
                  chevron: false,
                ),
          ],
        ),
      ],
    );
  }

  Future<void> _showAddAppRuleSheet(BuildContext context, WidgetRef ref) async {
    final pkgCtrl = TextEditingController();
    var selectedRule = PhoneAppRule.alwaysAsk;
    final res = await showAppSheet<({String pkg, PhoneAppRule rule})>(
      context,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final bottom = MediaQuery.viewInsetsOf(sheetCtx).bottom;
          return SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, bottom + 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    sheetCtx.tr('添加分应用操控规则', 'Add Per-App Rule'),
                    style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pkgCtrl,
                    decoration: InputDecoration(
                      labelText: sheetCtx.tr('Android 应用包名', 'Android Package Name'),
                      hintText: sheetCtx.tr(
                        '例如 tv.danmaku.bili 或 com.example.app',
                        'e.g. tv.danmaku.bili or com.example.app',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final rule in PhoneAppRule.values)
                        ChoiceChip(
                          label: Text(rule.label),
                          selected: selectedRule == rule,
                          onSelected: (_) =>
                              setSheetState(() => selectedRule = rule),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    selectedRule.description,
                    style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                      color: DshColors.of(sheetCtx).textTertiary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: () {
                      final pkg = pkgCtrl.text.trim();
                      if (pkg.isEmpty) return;
                      Navigator.of(
                        sheetCtx,
                      ).pop((pkg: pkg, rule: selectedRule));
                    },
                    child: Text(sheetCtx.tr('保存规则', 'Save Rule')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    pkgCtrl.dispose();
    if (res == null) return;
    await ref.read(phoneControlProvider.notifier).setAppRule(res.pkg, res.rule);
    if (context.mounted) {
      showBriefNotice(
        context,
        context.tr(
          '已为 ${res.pkg} 设置「${res.rule.label}」',
          'Set "${res.rule.label}" for ${res.pkg}',
        ),
      );
    }
  }
}

class _PhoneScriptsSection extends ConsumerWidget {
  const _PhoneScriptsSection({required this.auditLog});

  final List<PhoneAuditEntry> auditLog;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scriptsState = ref.watch(phoneScriptsProvider);
    final dsh = DshColors.of(context);
    final theme = Theme.of(context);
    final hasRecordable = auditLog.any(
      (e) => e.outcome == 'ok' && e.tool.startsWith('phone_'),
    );

    return SettingsSection(
      title: context.tr('操作脚本录制与一键回放', 'Action Scripts & Replay'),
      footer: Text(
        context.tr(
          '可将近期成功的 phone_* 操控记录保存为可复用脚本，一键回放时仍全程经由 SafetyGate 安全闸门审计。',
          'Save successful phone_* actions as reusable scripts. Replay remains guarded by SafetyGate.',
        ),
      ),
      children: [
        SettingsTile(
          key: const ValueKey('phone-record-script-btn'),
          icon: AppIcons.workflow,
          tint: 2,
          title: context.tr('从近期审计日志录制脚本', 'Record from Audit Log'),
          subtitle: hasRecordable
              ? context.tr(
                  '将最近成功的操控步骤整理保存为一键回放脚本',
                  'Save recent successful steps as a one-tap replay script',
                )
              : context.tr(
                  '请先在对话中执行至少一次 phone_* 操控后再录制',
                  'Run at least one phone_* action before recording',
                ),
          onTap: !hasRecordable
              ? () => showBriefNotice(
                  context,
                  context.tr('暂无可录制的近期操控记录', 'No recent actions to record'),
                )
              : () => unawaited(_recordFromAudit(context, ref)),
        ),
        for (final script in scriptsState.scripts)
          SettingsTile(
            icon: AppIcons.play,
            tint: 0,
            title: script.name,
            subtitle:
                '${context.tr('${script.steps.length} 步', '${script.steps.length} steps')} · ${script.description.isNotEmpty ? script.description : script.steps.map((s) => s.tool).join(' → ')}',
            chevron: false,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.tonal(
                  onPressed: () async {
                    final prompt = script.buildReplayPrompt();
                    await ref
                        .read(phoneScriptsProvider.notifier)
                        .markReplayed(script.id);
                    ref
                        .read(petSettingsProvider.notifier)
                        .setPendingPrefill(prompt);
                    if (context.mounted) {
                      showBriefNotice(
                        context,
                        context.tr(
                          '已将脚本「${script.name}」回放指令填入对话输入框',
                          'Loaded replay prompt for "${script.name}" into chat',
                        ),
                      );
                      Navigator.of(context).popUntil((r) => r.isFirst);
                    }
                  },
                  child: Text(context.tr('回放', 'Replay')),
                ),
                IconButton(
                  icon: const Icon(AppIcons.delete, size: 18),
                  tooltip: context.tr('删除脚本', 'Delete script'),
                  onPressed: () => unawaited(
                    ref
                        .read(phoneScriptsProvider.notifier)
                        .deleteScript(script.id),
                  ),
                ),
              ],
            ),
          ),
        if (scriptsState.scripts.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Text(
              context.tr('尚未保存操作脚本。', 'No saved scripts yet.'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: dsh.textTertiary,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _recordFromAudit(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController(
      text: context.tr('常用操控脚本', 'Saved Action Script'),
    );
    final name = await showAppSheet<String>(
      context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            14,
            20,
            MediaQuery.viewInsetsOf(sheetCtx).bottom + 18,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                sheetCtx.tr('保存为可回放脚本', 'Save Replay Script'),
                style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: sheetCtx.tr('脚本名称', 'Script Name'),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () =>
                    Navigator.of(sheetCtx).pop(nameCtrl.text.trim()),
                child: Text(sheetCtx.tr('保存脚本', 'Save Script')),
              ),
            ],
          ),
        ),
      ),
    );
    nameCtrl.dispose();
    if (name == null) return;
    final saved = await ref
        .read(phoneScriptsProvider.notifier)
        .saveFromAuditLog(name: name, entries: auditLog);
    if (context.mounted && saved != null) {
      showBriefNotice(
        context,
        context.tr(
          '已录制脚本「${saved.name}」（共 ${saved.steps.length} 步）',
          'Saved script "${saved.name}" (${saved.steps.length} steps)',
        ),
      );
    }
  }
}
