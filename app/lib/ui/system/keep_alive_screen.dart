// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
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
        ? context.tr('未安装 Shizuku', 'Shizuku not installed')
        : !phone.shizukuRunning
        ? context.tr('Shizuku 未启动', 'Shizuku not running')
        : !phone.shizukuPermissionGranted
        ? context.tr('待授权', 'Needs permission')
        : context.tr(
            '已就绪 (uid ${phone.shizukuUid ?? 2000})',
            'Ready (uid ${phone.shizukuUid ?? 2000})',
          );
    final keepAliveResult = sys.shizukuKeepAliveResult;
    final fgsLabel = dev.foregroundServiceActive
        ? context.tr(
            '运行中${dev.wakeLockHeld ? ' · 唤醒锁已持有' : ''}${dev.silentAudioActive ? ' · 静音锚点激活' : ''}',
            'Active${dev.wakeLockHeld ? ' · Wake lock held' : ''}${dev.silentAudioActive ? ' · Silent anchor' : ''}',
          )
        : (dev.lastForegroundError != null
              ? context.tr('启动受限（点刷新重试）', 'Restricted (tap refresh)')
              : context.tr('待机（引擎运行后自动拉起）', 'Standby (starts with engine)'));

    return AppPage.list(
      title: context.tr('保活与更新', 'Keep-Alive & Updates'),
      subtitle: Text(
        context.tr(
          '强力防冻结、Shizuku 深度保活、国产 ROM 省电豁免与版本检查',
          'Anti-freeze, Shizuku keep-alive, ROM battery exemptions & updates',
        ),
      ),
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('刷新状态', 'Refresh status'),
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
            dev.ignoringBatteryOptimizations
                ? context.tr('已忽略电池优化', 'Battery optimization ignored')
                : context.tr('当前受省电策略限制', 'Restricted by battery saver'),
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
                ? context.tr(
                    '前台服务受限：${dev.lastForegroundError}',
                    'Foreground service limited: ${dev.lastForegroundError}',
                  )
                : (dev.ignoringBatteryOptimizations
                      ? context.tr('前台保活：$fgsLabel', 'Keep-alive: $fgsLabel')
                      : context.tr(
                          '建议放行后台运行并开启下方防冻结策略',
                          'Allow background run and enable anti-freeze below',
                        )),
          ),
        ),
        SettingsSection(
          title: context.tr('Shizuku 深度保活（推荐）', 'Shizuku Deep Keep-Alive (Recommended)'),
          footer: Text(
            context.tr(
              '借助已授权的 Shizuku 一次性写入 Doze 白名单、AppOps 后台/唤醒锁/防冻结豁免（POWER_RESTRICTIONS）、最高 exempted 待机桶、netpolicy 后台联网白名单，并同步通过 device_config + settings 完整关闭 Android 12+ 幽灵子进程杀手。',
              'Uses authorized Shizuku to apply Doze whitelist, AppOps background/wakelock/anti-freeze exemptions (POWER_RESTRICTIONS), exempted standby bucket, netpolicy background network whitelist, and disables Android 12+ phantom process killer via device_config + settings.',
            ),
          ),
          children: [
            InfoRow(
              label: context.tr('Shizuku 状态', 'Shizuku status'),
              value: shizukuLabel,
            ),
            if (dev.sdkInt == 0 || dev.sdkInt >= 31)
              SettingsSwitchTile(
                icon: AppIcons.engine,
                tint: 2,
                title: context.tr(
                  '停用子进程限制（防幽灵进程杀手）',
                  'Disable phantom process limit',
                ),
                subtitle: context.tr(
                  '写入 device_config max_phantom_processes 与系统开关，防后台强杀 Appine / agy',
                  'Sets device_config max_phantom_processes to protect Appine / agy',
                ),
                value: _disablePhantomProcs,
                onChanged: (v) => setState(() => _disablePhantomProcs = v),
              ),
            SettingsSwitchTile(
              icon: AppIcons.refresh,
              tint: 4,
              title: context.tr(
                'Shizuku 就绪时自动续期深度保活',
                'Auto-renew deep keep-alive',
              ),
              subtitle: context.tr(
                '重启手机后打开 App 时自动补齐保活规则，无需手动重按',
                'Automatically reapplies rules when opening app after reboot',
              ),
              value: keepCfg.autoShizuku,
              onChanged: (v) => unawaited(
                ref.read(settingsProvider.notifier).setAutoShizukuKeepAlive(v),
              ),
            ),
            SettingsTile(
              icon: AppIcons.keepAlive,
              tint: shizukuReady ? 4 : 3,
              title: sys.applyingShizukuKeepAlive
                  ? context.tr('正在应用 Shizuku 深度保活…', 'Applying Shizuku keep-alive…')
                  : shizukuReady
                  ? context.tr('一键应用 Shizuku 深度保活', 'Apply Shizuku keep-alive')
                  : context.tr('前往配置 / 授权 Shizuku', 'Set up / authorize Shizuku'),
              subtitle: shizukuReady
                  ? context.tr(
                      '执行 Doze + 防冻结 AppOps + exempted 桶 + 联网白名单 + 子进程解锁',
                      'Doze + AppOps + exempted bucket + netpolicy + process limit',
                    )
                  : context.tr(
                      '授权后即可免 Root 解除后台冻结与断网限制',
                      'Unlock background freeze & network limits without root',
                    ),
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
                          context.tr(
                            'Shizuku 深度保活已生效（${res.passedCount}/${res.totalCount} 项通过）',
                            'Shizuku keep-alive active (${res.passedCount}/${res.totalCount} passed)',
                          ),
                        );
                      } else {
                        showBriefNotice(
                          context,
                          res.error ?? context.tr('Shizuku 深度保活执行失败', 'Shizuku keep-alive failed'),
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
                              step.ok
                                  ? context.tr('已生效', 'Active')
                                  : context.tr('跳过', 'Skipped'),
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
          title: context.tr(
            '切后台强力防冻结（国产 ROM 必开）',
            'Strong Background Anti-Freeze',
          ),
          footer: Text(
            context.tr(
              '澎湃 HyperOS / ColorOS / OriginOS / 鸿蒙等系统在切后台后会把普通前台服务限频或冻住网络。\n'
              '1) 开启「强力防冻结通道」后，仅在切后台且任务运行期间启用极低功耗零音量音频锚点（绝不抢占音乐/视频焦点），回到前台或任务结束自动释放；\n'
              '2) 配合开启「极其喵桌面悬浮球」和「最近任务上锁」，可进一步避免系统冻结进程。',
              'HyperOS / ColorOS / OriginOS / HarmonyOS may throttle or freeze normal foreground services in background.\n'
              '1) Silent audio anchor runs at zero volume only while in background with an active task (never takes media focus) and releases when done;\n'
              '2) Pair with Starling Pet overlay and Recents lock to prevent freezing.',
            ),
          ),
          children: [
            InfoRow(
              label: context.tr('前台保活服务', 'Foreground service'),
              value: fgsLabel,
            ),
            SettingsSwitchTile(
              icon: AppIcons.highPower,
              tint: 4,
              title: context.tr(
                '强力防冻结通道（静音音频锚点）',
                'Anti-freeze silent audio anchor',
              ),
              subtitle: context.tr(
                '仅切后台且有任务时生效，不暂停音乐/视频，显著防 CPU 限频与断网',
                'Active only in background with tasks; never pauses media',
              ),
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
              title: context.tr(
                '引擎运行时常驻防休眠锁',
                'Keep CPU/Wi-Fi awake while running',
              ),
              subtitle: context.tr(
                '本机引擎运行期间持续持有 CPU / Wi-Fi 锁，避免对话间隙或思考停顿时被休眠',
                'Holds wake lock during local engine runs to prevent sleep',
              ),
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
          title: context.tr('前台常亮与系统省电设置', 'Screen & System Battery'),
          footer: Text(_vendorHint(context, dev.manufacturer)),
          children: [
            SettingsSwitchTile(
              icon: AppIcons.tip,
              tint: 3,
              title: context.tr('模型运行时保持屏幕常亮', 'Keep screen on while running'),
              subtitle: context.tr(
                '停留在 App 页面且模型思考/执行期间不自动熄屏，结束后自动恢复',
                'Prevents sleep while on screen during thinking/execution',
              ),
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
              title: context.tr('申请无限制后台运行', 'Request unrestricted battery'),
              subtitle: context.tr(
                '向系统请求忽略 AGY Go 的电池优化',
                'Ask Android to ignore battery optimization for AGY Go',
              ),
              onTap: () => ref
                  .read(systemToolsProvider.notifier)
                  .requestIgnoreBatteryOptimization(),
            ),
            SettingsTile(
              icon: AppIcons.autostart,
              tint: 5,
              title: context.tr('打开厂商自启动与省电设置', 'Vendor autostart & battery'),
              subtitle: context.tr(
                '适配 HyperOS / 鸿蒙 / ColorOS / OriginOS',
                'Supports HyperOS / HarmonyOS / ColorOS / OriginOS',
              ),
              onTap: () => ref
                  .read(systemToolsProvider.notifier)
                  .openVendorBackgroundSettings(),
            ),
          ],
        ),
        SettingsSection(
          title: context.tr('应用更新', 'App Updates'),
          footer: sys.updateError != null
              ? Text(sys.updateError!, style: TextStyle(color: dsh.danger))
              : sys.latestRelease != null &&
                    sys.latestRelease!.releaseNotes.isNotEmpty
              ? Text(sys.latestRelease!.releaseNotes)
              : null,
          children: [
            InfoRow(
              label: context.tr('当前版本', 'Current version'),
              value: 'v${dev.versionName} (build ${dev.versionCode})',
              mono: true,
            ),
            if (sys.latestRelease != null)
              InfoRow(
                label: context.tr('最新版本', 'Latest version'),
                value: sys.latestRelease!.isNewer
                    ? context.tr(
                        '${sys.latestRelease!.tagName}（可更新）',
                        '${sys.latestRelease!.tagName} (Update available)',
                      )
                    : context.tr(
                        '${sys.latestRelease!.tagName}（最新）',
                        '${sys.latestRelease!.tagName} (Up to date)',
                      ),
              ),
            SettingsTile(
              icon: AppIcons.checkUpdate,
              tint: 0,
              title: sys.checkingUpdate
                  ? context.tr('正在检查…', 'Checking…')
                  : context.tr('检查 GitHub 更新', 'Check GitHub updates'),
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
                title: sys.installingUpdate
                    ? context.tr('正在下载 APK…', 'Downloading APK…')
                    : context.tr('下载并安装新版本', 'Download & install update'),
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

  String _vendorHint(BuildContext context, String manufacturer) {
    final m = manufacturer.toLowerCase();
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return context.tr(
        '小米 / HyperOS 建议：先用上方「Shizuku 深度保活」，再在系统设置开启「自启动」、省电策略选「无限制」，并在多任务界面下拉加锁。若使用代理软件，请一并设为电池无限制以防切后台断流重试。',
        'Xiaomi / HyperOS: Run Shizuku keep-alive above, enable Autostart, set Battery saver to No restrictions, and lock AGY Go in Recents. Also exempt your proxy app.',
      );
    }
    if (m.contains('huawei') || m.contains('honor')) {
      return context.tr(
        '华为 / 荣耀建议：在「应用启动管理」关闭自动管理，手动允许自启动、关联启动与后台活动；若已开启 Shizuku 可叠加使用上方深度保活。代理软件请一并设为手动管理。',
        'Huawei / Honor: In App launch, switch to Manage manually and allow Auto-launch, Secondary launch & Run in background. Pair with Shizuku keep-alive if enabled.',
      );
    }
    if (m.contains('oppo') || m.contains('oneplus') || m.contains('realme')) {
      return context.tr(
        'OPPO / 一加 / ColorOS 建议：叠加使用上方「Shizuku 深度保活」，并在系统设置允许「自启动」与「允许完全后台行为」，在多任务界面加锁。',
        'OPPO / OnePlus / ColorOS: Use Shizuku keep-alive above, allow Autostart and full background activity, and lock AGY Go in Recents.',
      );
    }
    if (m.contains('vivo') || m.contains('iqoo')) {
      return context.tr(
        'vivo / iQOO 建议：叠加使用上方「Shizuku 深度保活」，并在「后台耗电管理」设为「允许后台高耗电」，开启应用自启动。',
        'vivo / iQOO: Use Shizuku keep-alive above, allow high background power usage, and enable Autostart.',
      );
    }
    return context.tr(
      '建议使用上方「Shizuku 深度保活」并在系统电池设置中将 AGY Go（及代理软件）设为「不受限制」。模型运行与官方网页版隧道期间均会自动持有 CPU/Wi-Fi 唤醒锁。',
      'Use Shizuku keep-alive above and set AGY Go (and any proxy app) to Unrestricted battery. Wake locks are held automatically during runs and web tunnels.',
    );
  }
}

typedef KeepAliveAndUpdateScreen = KeepAliveScreen;
