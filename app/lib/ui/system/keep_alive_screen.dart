// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/phone_state.dart';
import '../../state/settings_state.dart';
import '../../state/system_state.dart';
import '../common/brief_notice.dart';
import '../common/overview_card.dart';
import '../common/settings_widgets.dart';
import '../common/status_dot.dart';
import '../phone/phone_control_screen.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';

/// Chinese ROM background keep-alive assistant, Shizuku deep keep-alive, and GitHub APK updater.
class KeepAliveScreen extends ConsumerStatefulWidget {
  const KeepAliveScreen({super.key});

  @override
  ConsumerState<KeepAliveScreen> createState() => _KeepAliveScreenState();
}

class _KeepAliveScreenState extends ConsumerState<KeepAliveScreen> {
  bool _disablePhantomProcs = true;

  @override
  Widget build(BuildContext context) {
    final sys = ref.watch(systemToolsProvider);
    final keepCfg = ref.watch(
      settingsProvider.select(
        (s) => (
          keepScreenOn: s.keepScreenOnWhileRunning,
          keepCpuAwake: s.keepCpuAwakeWhileEngineRunning,
          silentAudio: s.silentAudioAntiFreeze,
          autoShizuku: s.autoShizukuKeepAlive,
        ),
      ),
    );
    final phone = ref.watch(phoneControlProvider);
    final dev = sys.device;
    final dsh = DshColors.of(context);
    final theme = Theme.of(context);
    final shizukuReady = phone.shizukuRunning && phone.shizukuPermissionGranted;
    final shizukuLabel = !phone.shizukuInstalled
        ? '未安装 Shizuku'
        : !phone.shizukuRunning
        ? 'Shizuku 未启动'
        : !phone.shizukuPermissionGranted
        ? '待授权'
        : '已就绪 (uid ${phone.shizukuUid ?? 2000})';
    final keepAliveResult = sys.shizukuKeepAliveResult;
    final fgsLabel = dev.foregroundServiceActive
        ? '运行中${dev.wakeLockHeld ? ' · 唤醒锁已持有' : ''}${dev.silentAudioActive ? ' · 静音锚点激活' : ''}'
        : (dev.lastForegroundError != null ? '启动受限（点刷新重试）' : '待机（引擎运行后自动拉起）');

    return AppPage.list(
      title: '保活与更新',
      subtitle: const Text('强力防冻结、Shizuku 深度保活、国产 ROM 省电豁免与版本检查'),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: '刷新状态',
          onPressed: () {
            unawaited(ref.read(systemToolsProvider.notifier).refreshDeviceInfo());
            unawaited(ref.read(phoneControlProvider.notifier).refresh());
          },
        ),
      ],
      children: [
        OverviewCard(
          leading: OverviewGlyph(
            AppIcons.keepAlive,
            tint: dev.ignoringBatteryOptimizations ? 4 : 3,
          ),
          title: Text(
            dev.ignoringBatteryOptimizations ? '已忽略电池优化' : '当前受省电策略限制',
          ),
          subtitle: Text(
            '${dev.manufacturer} ${dev.model} · Android API ${dev.sdkInt}',
          ),
          footer: OverviewFooter(
            tone: dev.lastForegroundError != null
                ? StatusTone.error
                : (dev.ignoringBatteryOptimizations
                      ? StatusTone.ok
                      : StatusTone.warn),
            text: dev.lastForegroundError != null
                ? '前台服务受限：${dev.lastForegroundError}'
                : (dev.ignoringBatteryOptimizations
                      ? '前台保活：$fgsLabel'
                      : '建议放行后台运行并开启下方防冻结策略'),
          ),
        ),
        SettingsSection(
          title: 'Shizuku 深度保活（推荐）',
          footer: const Text(
            '借助已授权的 Shizuku 一次性写入 Doze 白名单、AppOps 后台/唤醒锁/防冻结豁免（POWER_RESTRICTIONS）、最高 exempted 待机桶、netpolicy 后台联网白名单，并同步通过 device_config + settings 完整关闭 Android 12+ 幽灵子进程杀手。',
          ),
          children: [
            InfoRow(
              label: 'Shizuku 状态',
              value: shizukuLabel,
            ),
            if (dev.sdkInt == 0 || dev.sdkInt >= 31)
              SettingsSwitchTile(
                icon: AppIcons.engine,
                tint: 2,
                title: '停用子进程限制（防幽灵进程杀手）',
                subtitle: '写入 device_config max_phantom_processes 与系统开关，防后台强杀 Appine / agy',
                value: _disablePhantomProcs,
                onChanged: (v) => setState(() => _disablePhantomProcs = v),
              ),
            SettingsSwitchTile(
              icon: AppIcons.refresh,
              tint: 4,
              title: 'Shizuku 就绪时自动续期深度保活',
              subtitle: '重启手机后打开 App 时自动补齐保活规则，无需手动重按',
              value: keepCfg.autoShizuku,
              onChanged: (v) => unawaited(
                ref.read(settingsProvider.notifier).setAutoShizukuKeepAlive(v),
              ),
            ),
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: shizukuReady ? 4 : 3,
              title: sys.applyingShizukuKeepAlive
                  ? '正在应用 Shizuku 深度保活…'
                  : shizukuReady
                  ? '一键应用 Shizuku 深度保活'
                  : '前往配置 / 授权 Shizuku',
              subtitle: shizukuReady
                  ? '执行 Doze + 防冻结 AppOps + exempted 桶 + 联网白名单 + 子进程解锁'
                  : '授权后即可免 Root 解除后台冻结与断网限制',
              onTap: sys.applyingShizukuKeepAlive
                  ? null
                  : () async {
                      if (!shizukuReady) {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PhoneControlScreen(),
                          ),
                        );
                        return;
                      }
                      final res = await ref
                          .read(systemToolsProvider.notifier)
                          .applyShizukuKeepAlive(
                            disablePhantomProcKiller: _disablePhantomProcs,
                          );
                      if (res.ok && !keepCfg.autoShizuku) {
                        unawaited(
                          ref
                              .read(settingsProvider.notifier)
                              .setAutoShizukuKeepAlive(true),
                        );
                      }
                      if (!context.mounted) return;
                      if (res.ok) {
                        showBriefNotice(
                          context,
                          'Shizuku 深度保活已生效（${res.passedCount}/${res.totalCount} 项通过）',
                        );
                      } else {
                        showBriefNotice(
                          context,
                          res.error ?? 'Shizuku 深度保活执行失败',
                        );
                      }
                    },
            ),
            if (keepAliveResult != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (keepAliveResult.error != null)
                      Text(
                        keepAliveResult.error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: dsh.danger,
                        ),
                      ),
                    for (final step in keepAliveResult.steps)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          children: [
                            StatusDot(
                              tone: step.ok ? StatusTone.ok : StatusTone.warn,
                              size: 6,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                step.label,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            Text(
                              step.ok ? '已生效' : '跳过',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: step.ok ? dsh.success : dsh.textTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
        SettingsSection(
          title: '切后台强力防冻结（国产 ROM 必开）',
          footer: const Text(
            '澎湃 HyperOS / ColorOS / OriginOS / 鸿蒙等系统在切后台后会把普通前台服务限频或冻住网络。\n'
            '1) 开启「强力防冻结通道」后，仅在切后台且任务运行期间启用极低功耗零音量音频锚点（绝不抢占音乐/视频焦点），回到前台或任务结束自动释放；\n'
            '2) 配合开启「极其喵桌面悬浮球」和「最近任务上锁」，可进一步避免系统冻结进程。',
          ),
          children: [
            InfoRow(
              label: '前台保活服务',
              value: fgsLabel,
            ),
            SettingsSwitchTile(
              icon: AppIcons.highPower,
              tint: 4,
              title: '强力防冻结通道（静音音频锚点）',
              subtitle: '仅切后台且有任务时生效，不暂停音乐/视频，显著防 CPU 限频与断网',
              value: keepCfg.silentAudio,
              onChanged: (v) async {
                await ref
                    .read(settingsProvider.notifier)
                    .setSilentAudioAntiFreeze(v);
                unawaited(
                  ref.read(systemToolsProvider.notifier).refreshDeviceInfo(),
                );
              },
            ),
            SettingsSwitchTile(
              icon: AppIcons.engine,
              tint: 2,
              title: '引擎运行时常驻防休眠锁',
              subtitle: '本机引擎运行期间持续持有 CPU / Wi-Fi 锁，避免对话间隙或思考停顿时被休眠',
              value: keepCfg.keepCpuAwake,
              onChanged: (v) async {
                await ref
                    .read(settingsProvider.notifier)
                    .setKeepCpuAwakeWhileEngineRunning(v);
                unawaited(
                  ref.read(systemToolsProvider.notifier).refreshDeviceInfo(),
                );
              },
            ),
          ],
        ),
        SettingsSection(
          title: '前台常亮与系统省电设置',
          footer: Text(_vendorHint(dev.manufacturer)),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.tip,
              tint: 3,
              title: '模型运行时保持屏幕常亮',
              subtitle: '停留在 App 页面且模型思考/执行期间不自动熄屏，结束后自动恢复',
              value: keepCfg.keepScreenOn,
              onChanged: (v) => unawaited(
                ref
                    .read(settingsProvider.notifier)
                    .setKeepScreenOnWhileRunning(v),
              ),
            ),
            SettingsTile(
              icon: AppIcons.highPower,
              tint: 4,
              title: '申请无限制后台运行',
              subtitle: '向系统请求忽略 AGY Go 的电池优化',
              onTap: () => ref
                  .read(systemToolsProvider.notifier)
                  .requestIgnoreBatteryOptimization(),
            ),
            SettingsTile(
              icon: AppIcons.autostart,
              tint: 5,
              title: '打开厂商自启动与省电设置',
              subtitle: '适配 HyperOS / 鸿蒙 / ColorOS / OriginOS',
              onTap: () => ref
                  .read(systemToolsProvider.notifier)
                  .openVendorBackgroundSettings(),
            ),
          ],
        ),
        SettingsSection(
          title: '应用更新',
          footer: sys.updateError != null
              ? Text(sys.updateError!, style: TextStyle(color: dsh.danger))
              : sys.latestRelease != null &&
                    sys.latestRelease!.releaseNotes.isNotEmpty
              ? Text(sys.latestRelease!.releaseNotes)
              : null,
          children: [
            InfoRow(
              label: '当前版本',
              value: 'v${dev.versionName} (build ${dev.versionCode})',
              mono: true,
            ),
            if (sys.latestRelease != null)
              InfoRow(
                label: '最新版本',
                value: sys.latestRelease!.isNewer
                    ? '${sys.latestRelease!.tagName}（可更新）'
                    : '${sys.latestRelease!.tagName}（最新）',
              ),
            SettingsTile(
              icon: AppIcons.checkUpdate,
              tint: 0,
              title: sys.checkingUpdate ? '正在检查…' : '检查 GitHub 更新',
              onTap: sys.checkingUpdate
                  ? null
                  : () => ref
                        .read(systemToolsProvider.notifier)
                        .checkAppUpdate(),
            ),
            if (sys.latestRelease?.isNewer == true &&
                sys.latestRelease?.apkUrl != null)
              SettingsTile(
                icon: AppIcons.download,
                tint: 4,
                title: sys.installingUpdate ? '正在下载 APK…' : '下载并安装新版本',
                onTap: sys.installingUpdate
                    ? null
                    : () => ref
                          .read(systemToolsProvider.notifier)
                          .downloadAndInstallUpdate(),
              ),
          ],
        ),
      ],
    );
  }

  String _vendorHint(String manufacturer) {
    final m = manufacturer.toLowerCase();
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return '小米 / HyperOS 建议：先用上方「Shizuku 深度保活」，再在系统设置开启「自启动」、省电策略选「无限制」，并在多任务界面下拉加锁。若使用代理软件，请一并设为电池无限制以防切后台断流重试。';
    }
    if (m.contains('huawei') || m.contains('honor')) {
      return '华为 / 荣耀建议：在「应用启动管理」关闭自动管理，手动允许自启动、关联启动与后台活动；若已开启 Shizuku 可叠加使用上方深度保活。代理软件请一并设为手动管理。';
    }
    if (m.contains('oppo') || m.contains('oneplus') || m.contains('realme')) {
      return 'OPPO / 一加 / ColorOS 建议：叠加使用上方「Shizuku 深度保活」，并在系统设置允许「自启动」与「允许完全后台行为」，在多任务界面加锁。';
    }
    if (m.contains('vivo') || m.contains('iqoo')) {
      return 'vivo / iQOO 建议：叠加使用上方「Shizuku 深度保活」，并在「后台耗电管理」设为「允许后台高耗电」，开启应用自启动。';
    }
    return '建议使用上方「Shizuku 深度保活」并在系统电池设置中将 AGY Go（及代理软件）设为「不受限制」。模型运行与官方网页版隧道期间均会自动持有 CPU/Wi-Fi 唤醒锁。';
  }
}

typedef KeepAliveAndUpdateScreen = KeepAliveScreen;
