import '../../l10n/app_strings.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/agy_config_state.dart';
import '../../state/pet_state.dart';
import '../../state/plugin_detail_state.dart';
import '../../state/plugin_marketplace_state.dart';
import '../../state/plugin_preflight.dart';
import '../../state/runtime_state.dart';
import '../common/app_dialog.dart';
import '../common/brief_notice.dart';
import '../common/liquid_controls.dart';
import '../common/pressable.dart';
import '../common/segmented_pill.dart';
import '../common/status_chip.dart';
import '../shell/page_frame.dart';
import '../terminal/terminal_screen.dart';
import '../theme/theme.dart';
import '../web/remote_control_sheet.dart';
import 'plugin_brand_icon.dart';
import 'plugin_marketplace_view.dart';
import 'plugin_readme_image.dart';
import 'plugin_runtime_deps_sheet.dart';

/// Full-page Antigravity Desktop-parity detail view for any Marketplace or
/// installed plugin: real brand icon, starter prompts, Overview (screenshots +
/// capabilities + full rendered README), Skills/Operations, MCP & Permissions
/// disclosure, and Agents/Rules/Hooks.
class PluginDetailPage extends ConsumerStatefulWidget {
  const PluginDetailPage({
    super.key,
    required this.entry,
    this.initialLocalPlugin,
    this.initialCliPlugin,
  });

  final MarketplacePluginEntry entry;
  final AgyPluginItem? initialLocalPlugin;
  final CliInstalledPlugin? initialCliPlugin;

  @override
  ConsumerState<PluginDetailPage> createState() => _PluginDetailPageState();
}

class _PluginDetailPageState extends ConsumerState<PluginDetailPage> {
  int _tab = 0; // 0: 概览, 1: 操作技能, 2: 权限与MCP, 3: 智能体规则
  late PluginDetailBundle _detail;
  PluginCredentialSpec? _credSpec;
  PluginPreflightReport? _preflight;
  bool _loadingDetail = false;

  @override
  void initState() {
    super.initState();
    _detail = buildCatalogDetailBundle(
      widget.entry,
      localPlugin: widget.initialLocalPlugin,
      cliPlugin: widget.initialCliPlugin,
    );
    unawaited(_loadRichDetail());
  }

  Future<void> _loadRichDetail() async {
    final allowNetwork = ref.read(pluginDetailAllowNetworkProvider);
    final config = ref.read(agyConfigProvider);
    final market = ref.read(pluginMarketplaceProvider);
    final local =
        config.plugins.cast<AgyPluginItem?>().firstWhere(
          (p) => p?.id.toLowerCase() == widget.entry.id.toLowerCase(),
          orElse: () => null,
        ) ??
        widget.initialLocalPlugin;
    final cli =
        market.cliInstalledById[widget.entry.id.toLowerCase()] ??
        widget.initialCliPlugin;
    final dirPath = (local?.dirPath.isNotEmpty == true
            ? local!.dirPath
            : cli?.path) ??
        '';

    if (mounted) setState(() => _loadingDetail = true);
    try {
      final loaded = await inspectPluginDetail(
        widget.entry,
        localPlugin: local,
        cliPlugin: cli,
        allowNetwork: allowNetwork,
      );
      PluginCredentialSpec? credSpec;
      PluginPreflightReport? preflight;
      if (local != null || cli != null) {
        final homePath = ref.read(localRuntimeProvider).status.homePath ?? '';
        credSpec = await inspectPluginCredentials(
          pluginId: widget.entry.id,
          pluginDir: dirPath,
          globalConfigJsonPath: config.globalConfigJsonPath,
          homePath: homePath,
          mobileCompatHint: widget.entry.mobileCompat,
        );
        preflight = await runPluginPreflight(
          pluginId: widget.entry.id,
          pluginDir: dirPath,
          credSpec: credSpec,
          toolchain: ref.read(runtimeToolchainProvider),
          activeMcpServers: config.mcpServers,
          mobileCompat: widget.entry.mobileCompat,
          homePath: homePath,
        );
      }
      if (mounted) {
        setState(() {
          _detail = loaded;
          _credSpec = credSpec;
          _preflight = preflight;
          _loadingDetail = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _detail = _detail.copyWith(loadingRemote: false);
          _loadingDetail = false;
        });
      }
    }
  }

  Future<void> _openCredentialsSheet(AgyPluginItem? local, String dirPath) async {
    await showPluginCredentialsSheet(
      context,
      ref,
      pluginId: widget.entry.id,
      displayName: widget.entry.displayName,
      pluginDir: dirPath,
      iconUrl: widget.entry.iconUrl,
      localPlugin: local,
      mobileCompat: widget.entry.mobileCompat,
    );
    if (mounted) {
      unawaited(_loadRichDetail());
    }
  }

  Future<void> _openOfficialHubForPlugin() async {
    final opened = await openLocalHubWebUiFlow(
      context,
      ref,
      title: context.tr('官方插件管理 · ${widget.entry.displayName}', 'Official Plugin · ${widget.entry.displayName}'),
      bannerHint:
          context.tr('请在官方本地网页版中进入插件 / Customizations 完成「${widget.entry.displayName}」的 OAuth 授权或凭据配置，关闭返回后将自动刷新状态', 'Open Plugins / Customizations in the local web Hub to finish OAuth or credentials for "${widget.entry.displayName}". Status refreshes on return.'),
    );
    if (opened && mounted) {
      unawaited(_loadRichDetail());
    }
  }

  Future<void> _openRuntimeDepsSheet(List<String> highlightTools) async {
    await showPluginRuntimeDepsSheet(
      context,
      ref,
      highlightTools: highlightTools,
    );
    if (mounted) {
      unawaited(_loadRichDetail());
    }
  }

  Future<void> _openExternalUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _usePromptInChat(String prompt, {bool jumpToChat = false}) {
    unawaited(Clipboard.setData(ClipboardData(text: prompt)));
    ref.read(petSettingsProvider.notifier).setPendingPrefill(prompt);
    if (jumpToChat) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    showBriefNotice(context, context.tr('已复制并填入对话输入框，返回聊天即可直接发送', 'Copied & inserted into chat input'));
  }

  Future<void> _installPlugin() async {
    final res = await ref
        .read(pluginMarketplaceProvider.notifier)
        .installPlugin(
          widget.entry.installTarget,
          knownId: widget.entry.id,
          displayName: widget.entry.displayName,
          mobileCompatHint: widget.entry.mobileCompat,
        );
    if (!mounted) return;
    if (res.cancelled) {
      showBriefNotice(context, res.message);
      return;
    }
    if (!res.ok) {
      await showPluginInstallErrorDialog(
        context,
        target: widget.entry.installTarget,
        displayName: widget.entry.displayName,
        result: res,
      );
      return;
    }
    showBriefNotice(context, res.message);
    await _loadRichDetail();
    if (!mounted) return;
    if (res.needsCredentialSetup ||
        widget.entry.mobileCompat == PluginMobileCompat.oauth) {
      final updatedLocal = ref
          .read(agyConfigProvider)
          .plugins
          .cast<AgyPluginItem?>()
          .firstWhere(
            (p) => p?.id.toLowerCase() == widget.entry.id.toLowerCase(),
            orElse: () => null,
          );
      final updatedCli = ref
          .read(pluginMarketplaceProvider)
          .cliInstalledById[widget.entry.id.toLowerCase()];
      final dir = updatedLocal?.dirPath ?? updatedCli?.path ?? '';
      if (dir.isNotEmpty ||
          widget.entry.mobileCompat == PluginMobileCompat.oauth) {
        await _openCredentialsSheet(updatedLocal, dir);
      }
    }
  }

  Future<void> _confirmUninstall(AgyPluginItem? local, String dir) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(context.tr('卸载插件「${widget.entry.displayName}」？', 'Uninstall "${widget.entry.displayName}"?')),
        content: Text(
          dir.isNotEmpty
              ? context.tr('将调用 agy plugin uninstall 并移除插件目录：\n$dir', 'Runs agy plugin uninstall and removes:\n$dir')
              : context.tr('将调用 agy plugin uninstall 卸载该插件。', 'Runs agy plugin uninstall to remove this plugin.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: Text(context.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: Text(context.tr('卸载', 'Uninstall')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final res = await ref
        .read(pluginMarketplaceProvider.notifier)
        .uninstallPlugin(widget.entry.id, localPlugin: local);
    if (!mounted) return;
    showBriefNotice(context, res.message);
    if (res.ok) {
      unawaited(_loadRichDetail());
    }
  }

  @override
  Widget build(BuildContext context) {
    final market = ref.watch(pluginMarketplaceProvider);
    final config = ref.watch(agyConfigProvider);
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);

    final entry = widget.entry;
    final local =
        config.plugins.cast<AgyPluginItem?>().firstWhere(
          (p) => p?.id.toLowerCase() == entry.id.toLowerCase(),
          orElse: () => null,
        ) ??
        widget.initialLocalPlugin;
    final cli =
        market.cliInstalledById[entry.id.toLowerCase()] ??
        widget.initialCliPlugin;
    final installed = local != null || cli != null;
    final enabled = cli?.enabled ?? local?.enabled ?? true;
    final busy = market.busyIds.contains(entry.id.toLowerCase());
    final dirPath = (local?.dirPath.isNotEmpty == true
            ? local!.dirPath
            : cli?.path) ??
        '';
    final effectiveVersion = _detail.version.isNotEmpty
        ? _detail.version
        : (cli?.version.isNotEmpty == true
              ? cli!.version
              : (local?.version ?? ''));

    ref.listen<RuntimeToolchainStatus>(runtimeToolchainProvider, (prev, next) {
      if (!installed) return;
      if (prev?.probed != next.probed ||
          prev?.installedCoreCount != next.installedCoreCount ||
          prev?.available.length != next.available.length) {
        unawaited(_loadRichDetail());
      }
    });

    final primaryExternalUrl = entry.repoUrl.isNotEmpty
        ? entry.repoUrl
        : (entry.homepageUrl.isNotEmpty ? entry.homepageUrl : entry.docsUrl);

    return AppPage.list(
      title: entry.displayName,
      actions: [
        GlassIconButton(
          icon: AppIcons.refresh,
          tooltip: context.tr('刷新插件详情', 'Refresh plugin details'),
          onPressed: () {
            clearPluginReadmeImageFailedCache();
            unawaited(_loadRichDetail());
          },
        ),
        if (primaryExternalUrl.isNotEmpty)
          GlassIconButton(
            icon: AppIcons.openExternal,
            tooltip: context.tr('在浏览器查看主页/仓库', 'Open homepage/repo in browser'),
            onPressed: () => unawaited(_openExternalUrl(primaryExternalUrl)),
          ),
      ],
      children: [
        // 1. Hero Header Card
        _buildHeroCard(
          context,
          scheme: scheme,
          dsh: dsh,
          installed: installed,
          enabled: enabled,
          busy: busy,
          version: effectiveVersion,
          dirPath: dirPath,
          local: local,
        ),

        // 1.5 Live Preflight Health Check Card (for installed plugins)
        if (installed && _preflight != null) ...[
          const SizedBox(height: 12),
          _buildPreflightCard(
            context,
            report: _preflight!,
            scheme: scheme,
            dsh: dsh,
            local: local,
            dirPath: dirPath,
          ),
        ],

        // 2. Starter Prompt Chips (mirrors Antigravity Desktop top card)
        if (_detail.suggestedPrompts.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildStarterPromptsCard(context, scheme, dsh),
        ],

        // 3. Structured 4-Tab Bar (Overview / Skills / MCP & Permissions / Agents & Rules)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: SegmentedPill<int>(
            selected: _tab,
            onChanged: (v) => setState(() => _tab = v),
            segments: [
              PillSegment(0, tr('概览', 'Overview')),
              PillSegment(
                1,
                _detail.skills.isNotEmpty
                    ? context.tr('技能 (${_detail.skills.length})', 'Skills (${_detail.skills.length})')
                    : context.tr('操作', 'Actions'),
              ),
              PillSegment(
                2,
                _detail.permissions.isNotEmpty
                    ? context.tr('权限 (${_detail.permissions.length})', 'Permissions (${_detail.permissions.length})')
                    : tr('权限', 'Permissions'),
              ),
              PillSegment(3, tr('规则', 'Rules')),
            ],
          ),
        ),

        if (_loadingDetail)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    installed
                        ? context.tr('正在扫描本地插件清单、技能与权限配置…', 'Scanning local plugin manifest, skills & permissions…')
                        : context.tr('正在从仓库加载详细文档、截图与权限清单…', 'Loading README, screenshots & permissions from repo…'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),

        // Tab content
        if (_tab == 0)
          ..._buildOverviewTab(context, scheme, dsh)
        else if (_tab == 1)
          ..._buildSkillsTab(context, scheme, dsh, installed: installed)
        else if (_tab == 2)
          ..._buildPermissionsTab(
            context,
            scheme,
            dsh,
            installed: installed,
            dirPath: dirPath,
            local: local,
          )
        else
          ..._buildAgentsRulesTab(context, scheme, dsh, installed: installed),

        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildPreflightCard(
    BuildContext context, {
    required PluginPreflightReport report,
    required ColorScheme scheme,
    required DshColors dsh,
    required AgyPluginItem? local,
    required String dirPath,
  }) {
    final tint = switch (report.level) {
      PluginReadinessLevel.ready => dsh.success,
      PluginReadinessLevel.needsAuth => scheme.primary,
      PluginReadinessLevel.needsCredentials => dsh.warning,
      PluginReadinessLevel.missingDeps => dsh.warning,
      PluginReadinessLevel.desktopOnly => dsh.textTertiary,
    };
    final headerIcon = switch (report.level) {
      PluginReadinessLevel.ready => AppIcons.verified,
      PluginReadinessLevel.needsAuth => AppIcons.lock,
      PluginReadinessLevel.needsCredentials => AppIcons.apiKey,
      PluginReadinessLevel.missingDeps => AppIcons.download,
      PluginReadinessLevel.desktopOnly => AppIcons.computer,
    };

    return Padding(
      key: ValueKey('plugin-preflight-card-${report.pluginId}'),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(headerIcon, size: 17, color: tint),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('运行前体检', 'Preflight Check'),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _DetailTag(label: report.level.badge, color: tint),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              report.summary,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            if (report.checks.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (var i = 0; i < report.checks.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Builder(
                  builder: (context) {
                    final item = report.checks[i];
                    final itemColor = switch (item.tone) {
                      PluginPreflightCheckTone.ok => dsh.success,
                      PluginPreflightCheckTone.warn => dsh.warning,
                      PluginPreflightCheckTone.info => scheme.onSurfaceVariant,
                    };
                    final itemIcon = switch (item.tone) {
                      PluginPreflightCheckTone.ok => AppIcons.verified,
                      PluginPreflightCheckTone.warn => AppIcons.warning,
                      PluginPreflightCheckTone.info => AppIcons.info,
                    };
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1.5),
                          child: Icon(itemIcon, size: 14, color: itemColor),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurface,
                                    ),
                              ),
                              if (item.detail.isNotEmpty)
                                Text(
                                  item.detail,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        fontSize: 11.5,
                                        color: scheme.onSurfaceVariant,
                                        height: 1.35,
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
            if (report.needsCredentials ||
                report.needsOAuth ||
                report.missingTools.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (report.needsCredentials || report.needsOAuth)
                    FilledButton.tonalIcon(
                      key: ValueKey('plugin-preflight-auth-${report.pluginId}'),
                      onPressed: () =>
                          unawaited(_openCredentialsSheet(local, dirPath)),
                      icon: Icon(
                        report.needsCredentials
                            ? AppIcons.apiKey
                            : AppIcons.lock,
                        size: 16,
                      ),
                      label: Text(
                        report.needsCredentials
                            ? context.tr('立即填写 API 密钥 / 变量', 'Configure API Key / Variables')
                            : context.tr('立即完成 OAuth 登录授权', 'Complete OAuth Sign-In'),
                      ),
                    ),
                  if (report.needsOAuth)
                    OutlinedButton.icon(
                      key: ValueKey(
                        'plugin-preflight-hub-auth-${report.pluginId}',
                      ),
                      onPressed: () => unawaited(_openOfficialHubForPlugin()),
                      icon: const Icon(AppIcons.webConsole, size: 16),
                      label: Text(context.tr('官方本地网页版授权（推荐）', 'Authorize in Local Web Hub (Recommended)')),
                    ),
                  if (report.missingTools.isNotEmpty)
                    FilledButton.tonalIcon(
                      key: ValueKey(
                        'plugin-preflight-install-deps-${report.pluginId}',
                      ),
                      onPressed: () =>
                          unawaited(_openRuntimeDepsSheet(report.missingTools)),
                      icon: const Icon(AppIcons.download, size: 16),
                      label: Text(
                        context.tr('一键安装缺失运行库 (${report.missingTools.join(' / ')})', 'Install Missing Tools (${report.missingTools.join(' / ')})'),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeroCard(
    BuildContext context, {
    required ColorScheme scheme,
    required DshColors dsh,
    required bool installed,
    required bool enabled,
    required bool busy,
    required String version,
    required String dirPath,
    required AgyPluginItem? local,
  }) {
    final entry = widget.entry;
    final isGoogle = entry.publisher == MarketplacePublisher.google;
    final accent = isGoogle ? scheme.primary : const Color(0xFF7B61FF);
    final compatColor = switch (entry.mobileCompat) {
      PluginMobileCompat.full => dsh.success,
      PluginMobileCompat.apiKey => dsh.warning,
      PluginMobileCompat.oauth => scheme.primary,
      PluginMobileCompat.desktopNote => dsh.textTertiary,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PluginBrandIcon(
                  pluginId: entry.id,
                  displayName: entry.displayName,
                  iconUrl: entry.iconUrl,
                  localIconPath: _detail.localIconPath,
                  shelf: entry.shelf,
                  publisher: entry.publisher,
                  size: 54,
                  borderRadius: 14,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.displayName,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (!context.isEn && entry.zhSubtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          entry.zhSubtitle,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (_detail.authorName.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          context.tr('发布者：${_detail.authorName}', 'Publisher: ${_detail.authorName}'),
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (installed)
                  StatusChip(
                    tone: enabled ? StatusTone.ok : StatusTone.warn,
                    label: enabled ? context.tr('已启用', 'Enabled') : context.tr('已停用', 'Disabled'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _DetailTag(label: entry.publisher.label, color: accent),
                _DetailTag(label: entry.shelf.label, color: scheme.onSurfaceVariant),
                _DetailTag(label: entry.mobileCompat.badge, color: compatColor),
                if (version.isNotEmpty)
                  _DetailTag(label: 'v$version', color: dsh.textTertiary),
                if (_detail.license.isNotEmpty)
                  _DetailTag(label: _detail.license, color: dsh.textTertiary),
                if (_detail.sourceMode == 'local')
                  _DetailTag(label: context.tr('已扫描本地清单', 'Local manifest'), color: dsh.success)
                else if (_detail.sourceMode == 'remote')
                  _DetailTag(label: context.tr('已同步仓库详情', 'Repo synced'), color: scheme.primary),
              ],
            ),
            if (entry.description.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                entry.description,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  height: 1.45,
                  color: scheme.onSurface,
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (busy)
              Builder(
                builder: (context) {
                  final installProgress = ref.watch(
                    pluginMarketplaceProvider.select(
                      (s) => s.installProgressFor(entry.id),
                    ),
                  );
                  if (installProgress != null) {
                    return PluginInstallProgressCard(
                      key: ValueKey('detail-install-progress-${entry.id}'),
                      progress: installProgress,
                      expandedByDefault: true,
                      onCancel: () => unawaited(
                        ref
                            .read(pluginMarketplaceProvider.notifier)
                            .cancelPluginInstall(installProgress.opId),
                      ),
                    );
                  }
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                          Text(context.tr('正在通过 agy CLI 执行操作…', 'Running via agy CLI…')),
                        ],
                      ),
                    ),
                  );
                },
              )
            else if (!installed)
              Row(
                children: [
                  Expanded(
                    child: Pressable(
                      child: FilledButton.icon(
                        key: ValueKey('detail-install-${entry.id}'),
                        onPressed: () => unawaited(_installPlugin()),
                        icon: const Icon(AppIcons.add, size: 17),
                        label: Text(context.tr('一键安装此插件', 'Install Plugin')),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: context.tr('复制安装命令', 'Copy install command'),
                    onPressed: () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: entry.cliCommand)),
                      );
                      showBriefNotice(context, context.tr('已复制：${entry.cliCommand}', 'Copied: ${entry.cliCommand}'));
                    },
                    icon: const Icon(AppIcons.copy, size: 18),
                  ),
                ],
              )
            else
              Builder(
                builder: (context) {
                  final credSpec = _credSpec;
                  final needsOAuthLogin =
                      (credSpec?.hasUnauthorizedOAuth ?? false) ||
                      (credSpec == null &&
                          entry.mobileCompat == PluginMobileCompat.oauth);
                  final allOAuthReady =
                      credSpec != null &&
                      credSpec.hasOAuth &&
                      !credSpec.hasUnauthorizedOAuth;
                  final canOpenAuth =
                      dirPath.isNotEmpty ||
                      entry.mobileCompat == PluginMobileCompat.oauth;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: needsOAuthLogin
                                ? FilledButton.icon(
                                    key: ValueKey('detail-oauth-${entry.id}'),
                                    onPressed: canOpenAuth
                                        ? () => unawaited(
                                            _openCredentialsSheet(
                                              local,
                                              dirPath,
                                            ),
                                          )
                                        : null,
                                    icon: const Icon(AppIcons.browser, size: 16),
                                    label: Text(context.tr('登录授权 OAuth', 'Sign in with OAuth')),
                                  )
                                : OutlinedButton.icon(
                                    key: ValueKey('detail-cred-${entry.id}'),
                                    onPressed: canOpenAuth
                                        ? () => unawaited(
                                            _openCredentialsSheet(
                                              local,
                                              dirPath,
                                            ),
                                          )
                                        : null,
                                    icon: Icon(
                                      allOAuthReady
                                          ? AppIcons.verified
                                          : AppIcons.apiKey,
                                      size: 16,
                                      color: allOAuthReady ? dsh.success : null,
                                    ),
                                    label: Text(
                                      allOAuthReady
                                          ? context.tr('已授权 · 管理 OAuth', 'Authorized · Manage OAuth')
                                          : context.tr('配置凭据 / OAuth', 'Credentials / OAuth'),
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 10),
                          LiquidToggle(
                            value: enabled,
                            onChanged: (v) async {
                              final res = await ref
                                  .read(pluginMarketplaceProvider.notifier)
                                  .setPluginEnabled(
                                    entry.id,
                                    v,
                                    localPlugin: local,
                                  );
                              if (!context.mounted) return;
                              showBriefNotice(context, res.message);
                              if (res.needsCredentialSetup && canOpenAuth) {
                                await _openCredentialsSheet(local, dirPath);
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TextButton.icon(
                            key: ValueKey('detail-hub-auth-${entry.id}'),
                            onPressed: () =>
                                unawaited(_openOfficialHubForPlugin()),
                            icon: const Icon(AppIcons.webConsole, size: 15),
                            label: Text(
                              (needsOAuthLogin ||
                                      allOAuthReady ||
                                      entry.mobileCompat ==
                                          PluginMobileCompat.oauth)
                                  ? context.tr('在官方本地网页版授权', 'Authorize in Local Web Hub')
                                  : context.tr('在官方本地网页版配置', 'Configure in Local Web Hub'),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () =>
                                unawaited(_confirmUninstall(local, dirPath)),
                            icon: Icon(
                              AppIcons.delete,
                              size: 16,
                              color: scheme.error,
                            ),
                            label: Text(
                              context.tr('卸载插件', 'Uninstall Plugin'),
                              style: TextStyle(color: scheme.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStarterPromptsCard(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              child: Row(
                children: [
                  Text(
                    context.tr('示例指令 · 点击即可填入对话', 'Example Prompts · Tap to insert'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            for (var i = 0; i < _detail.suggestedPrompts.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: 42,
                  endIndent: 14,
                  color: scheme.outlineVariant.withValues(alpha: 0.35),
                ),
              InkWell(
                onTap: () => _usePromptInChat(_detail.suggestedPrompts[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      PluginBrandIcon(
                        pluginId: widget.entry.id,
                        displayName: widget.entry.displayName,
                        iconUrl: widget.entry.iconUrl,
                        localIconPath: _detail.localIconPath,
                        size: 20,
                        borderRadius: 5,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _detail.suggestedPrompts[i],
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface,
                            height: 1.35,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: context.tr('填入并回到对话', 'Insert into chat'),
                        icon: Icon(
                          AppIcons.forward,
                          size: 16,
                          color: scheme.primary,
                        ),
                        onPressed: () => _usePromptInChat(
                          _detail.suggestedPrompts[i],
                          jumpToChat: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildOverviewTab(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh,
  ) {
    final entry = widget.entry;
    return [
      // Preview screenshots / diagrams gallery (extracted from README)
      if (_detail.previewImages.isNotEmpty) ...[
        _SectionTitle(
          title: context.tr('效果与界面展示 (${_detail.previewImages.length})', 'Previews (${_detail.previewImages.length})'),
          trailing: context.tr('点击图片可全屏缩放', 'Tap to zoom'),
        ),
        SizedBox(
          height: 164,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _detail.previewImages.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (ctx, i) {
              final img = _detail.previewImages[i];
              return GestureDetector(
                onTap: () => unawaited(
                  openPluginImagePreview(
                    context,
                    img.url,
                    title: img.alt.isNotEmpty ? img.alt : entry.displayName,
                  ),
                ),
                child: Container(
                  width: 248,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PluginReadmeImage(
                        imageUrl: img.url,
                        alt: img.alt,
                        width: 248,
                        height: 164,
                        galleryMode: true,
                      ),
                      if (img.alt.isNotEmpty)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.72),
                                ],
                              ),
                            ),
                            child: Text(
                              img.alt,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
      ],

      // What's included & Capabilities
      if (_detail.whatsIncluded.isNotEmpty || _detail.capabilities.isNotEmpty) ...[
        _SectionTitle(title: context.tr('它会做什么 · 包含内容与核心操作', 'What It Does')),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_detail.whatsIncluded.isNotEmpty) ...[
                  Text(
                    _detail.whatsIncluded,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      height: 1.45,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (_detail.capabilities.isNotEmpty) const SizedBox(height: 10),
                ],
                for (final cap in _detail.capabilities)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(
                            AppIcons.done,
                            size: 14,
                            color: dsh.success,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            cap,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurface,
                              height: 1.42,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
      ],

      // Quick Permission Summary Banner linking to Tab 2
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: InkWell(
          borderRadius: AppShape.radiusLg,
          onTap: () => setState(() => _tab = 2),
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: _hasElevatedPermission
                  ? dsh.warning.withValues(alpha: 0.1)
                  : scheme.primary.withValues(alpha: 0.08),
              borderRadius: AppShape.radiusLg,
              border: Border.all(
                color: (_hasElevatedPermission ? dsh.warning : scheme.primary)
                    .withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _hasElevatedPermission ? AppIcons.warning : AppIcons.verified,
                  size: 18,
                  color: _hasElevatedPermission ? dsh.warning : scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('权限与安全访问 · ${_detail.permissions.length} 项说明', 'Permissions & Access · ${_detail.permissions.length} items'),
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _detail.permissions.isNotEmpty
                            ? _detail.permissions.first.title
                            : entry.mobileCompat.detailHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  AppIcons.disclosure,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),

      // Full README Markdown (from local disk or fetched live from GitHub)
      if (_detail.readmeMarkdown.trim().isNotEmpty) ...[
        const SizedBox(height: 16),
        _SectionTitle(
          title: context.tr('详细说明文档 (README)', 'README'),
          trailing: _detail.sourceMode == 'local' ? context.tr('来自本地目录', 'Local') : context.tr('来自官方仓库', 'Official repo'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(16),
            child: SelectionArea(
              child: GptMarkdown(
                _detail.readmeMarkdown,
                style: AppType.chatBody(context, color: scheme.onSurface),
                onLinkTap: (url, _) => unawaited(_openExternalUrl(url)),
                imageBuilder: (ctx, imageUrl, w, h) => PluginReadmeImage(
                  imageUrl: imageUrl,
                  width: w,
                  height: h,
                ),
              ),
            ),
          ),
        ),
      ],

      // CLI command + Metadata + Links
      const SizedBox(height: 16),
      _SectionTitle(title: context.tr('安装命令与官方链接', 'Install Command & Links')),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: GlassSurface(
          tier: GlassTier.card,
          borderRadius: AppShape.radiusLg,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        entry.cliCommand,
                        style: const TextStyle(
                          fontFamily: 'JetBrainsMono',
                          fontSize: 12,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: context.tr('复制命令', 'Copy command'),
                      icon: const Icon(AppIcons.copy, size: 16),
                      onPressed: () {
                        unawaited(
                          Clipboard.setData(
                            ClipboardData(text: entry.cliCommand),
                          ),
                        );
                        showBriefNotice(context, context.tr('已复制安装命令', 'Copied install command'));
                      },
                    ),
                  ],
                ),
              ),
              if (entry.keywords.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final kw in entry.keywords)
                      _DetailTag(label: '#$kw', color: scheme.onSurfaceVariant),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (entry.docsUrl.isNotEmpty)
                    ActionChip(
                      avatar: const Icon(AppIcons.openLink, size: 14),
                      label: Text(context.tr('官方指南', 'Docs'), style: const TextStyle(fontSize: 12)),
                      onPressed: () => unawaited(_openExternalUrl(entry.docsUrl)),
                    ),
                  if (_detail.homepageUrl.isNotEmpty)
                    ActionChip(
                      avatar: const Icon(AppIcons.openExternal, size: 14),
                      label: Text(context.tr('产品官网', 'Website'), style: const TextStyle(fontSize: 12)),
                      onPressed: () =>
                          unawaited(_openExternalUrl(_detail.homepageUrl)),
                    ),
                  if (_detail.repoUrl.isNotEmpty)
                    ActionChip(
                      avatar: const Icon(AppIcons.command, size: 14),
                      label: Text(context.tr('GitHub 源码', 'GitHub'), style: const TextStyle(fontSize: 12)),
                      onPressed: () =>
                          unawaited(_openExternalUrl(_detail.repoUrl)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildSkillsTab(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh, {
    required bool installed,
  }) {
    return [
      if (_detail.skills.isNotEmpty) ...[
        _SectionTitle(
          title: context.tr('内置技能 / 斜杠命令 (${_detail.skills.length})', 'Skills / Commands (${_detail.skills.length})'),
          trailing: context.tr('点击可填入对话', 'Tap to insert'),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (var i = 0; i < _detail.skills.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      indent: 14,
                      endIndent: 14,
                      color: scheme.outlineVariant.withValues(alpha: 0.35),
                    ),
                  InkWell(
                    onTap: () => _usePromptInChat(_detail.skills[i].slashCommand),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                _detail.skills[i].slashCommand,
                                style: TextStyle(
                                  fontFamily: 'JetBrainsMono',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                              const Spacer(),
                              _DetailTag(
                                label: _detail.skills[i].fromLocalDisk
                                    ? context.tr('本地已安装', 'Installed')
                                    : context.tr('文档预览', 'Preview'),
                                color: _detail.skills[i].fromLocalDisk
                                    ? dsh.success
                                    : scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                          if (_detail.skills[i].description.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              _detail.skills[i].description,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.4,
                                  ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
      ],
      if (_detail.capabilities.isNotEmpty) ...[
        _SectionTitle(title: context.tr('主要可执行操作', 'Actions')),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final cap in _detail.capabilities)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Icon(
                            AppIcons.done,
                            size: 14,
                            color: dsh.success,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            cap,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(height: 1.42),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
      if (_detail.skills.isEmpty && _detail.capabilities.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(16),
            child: Text(
              installed
                  ? context.tr(
                      '该插件目录中未包含独立的 skills/*/SKILL.md 文件，其主要通过 MCP 工具或规则提供能力（可在「权限」或「概览」标签查看）。',
                      'No standalone skills/*/SKILL.md found in this plugin — it primarily provides MCP tools or rules (see Permissions or Overview).',
                    )
                  : context.tr(
                      '安装此插件后，AGY Go 会自动扫描其本地 skills/*/SKILL.md 并列出所有可用斜杠命令与详细操作说明。',
                      'After installing, AGY Go automatically scans skills/*/SKILL.md and lists all available commands here.',
                    ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _buildPermissionsTab(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh, {
    required bool installed,
    required String dirPath,
    required AgyPluginItem? local,
  }) {
    final entry = widget.entry;
    return [
      _SectionTitle(title: context.tr('权限与安全访问说明', 'Permissions & Security')),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: GlassSurface(
          tier: GlassTier.card,
          borderRadius: AppShape.radiusLg,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (var i = 0; i < _detail.permissions.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 14,
                    endIndent: 14,
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                _PermissionTile(item: _detail.permissions[i]),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: (entry.mobileCompat == PluginMobileCompat.full
                    ? dsh.success
                    : scheme.primary)
                .withValues(alpha: 0.08),
            borderRadius: AppShape.radiusLg,
            border: Border.all(
              color: (entry.mobileCompat == PluginMobileCompat.full
                      ? dsh.success
                      : scheme.primary)
                  .withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                entry.mobileCompat == PluginMobileCompat.full
                    ? AppIcons.verified
                    : AppIcons.info,
                size: 17,
                color: entry.mobileCompat == PluginMobileCompat.full
                    ? dsh.success
                    : scheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('手机端运行说明 · ${entry.mobileCompat.badge}', 'Mobile Note · ${entry.mobileCompat.badge}'),
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      entry.mobileCompat.detailHint,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),

      // MCP Servers Section
      if (_detail.mcpServers.isNotEmpty) ...[
        const SizedBox(height: 14),
        _SectionTitle(title: context.tr('MCP 工具服务器 (${_detail.mcpServers.length})', 'MCP Servers (${_detail.mcpServers.length})')),
        for (final srv in _detail.mcpServers)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: GlassSurface(
              tier: GlassTier.card,
              borderRadius: AppShape.radiusLg,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          srv.namespacedKey,
                          style: const TextStyle(
                            fontFamily: 'JetBrainsMono',
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      _DetailTag(
                        label: srv.transportLabel,
                        color: srv.isRemoteHttps ? scheme.primary : dsh.warning,
                      ),
                    ],
                  ),
                  if (srv.target.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    SelectableText(
                      srv.target,
                      style: TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (srv.requiresOAuth) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(AppIcons.lock, size: 14, color: scheme.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            srv.oauthScopes.isNotEmpty
                                ? context.tr('OAuth 授权范围：${srv.oauthScopes.join(', ')}', 'OAuth scopes: ${srv.oauthScopes.join(', ')}')
                                : context.tr('需要通过浏览器 OAuth 完成授权（终端运行 /mcp）', 'Requires browser OAuth (run /mcp in terminal)'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (srv.variables.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      context.tr('需要配置的环境变量 / API 密钥：', 'Required env vars / API keys:'),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final v in srv.variables)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '• ${v.name}',
                              style: const TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (v.secret)
                              _DetailTag(label: tr('密钥', 'Key'), color: dsh.warning),
                            if (v.description.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  v.description,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
      ],

      // Quick actions for credential / OAuth setup when installed
      if (installed &&
          (entry.mobileCompat == PluginMobileCompat.oauth ||
              entry.mobileCompat == PluginMobileCompat.apiKey ||
              _detail.mcpServers.isNotEmpty ||
              (_credSpec?.hasAnyAuth ?? false)))
        Builder(
          builder: (context) {
            final cliLauncher = _credSpec?.oauthServers
                .map((s) => s.cliLauncher)
                .whereType<PluginCliLauncherInfo>()
                .firstOrNull;
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (dirPath.isNotEmpty ||
                      entry.mobileCompat == PluginMobileCompat.oauth)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          unawaited(_openCredentialsSheet(local, dirPath)),
                      icon: Icon(
                        entry.mobileCompat == PluginMobileCompat.oauth ||
                                cliLauncher != null
                            ? AppIcons.browser
                            : AppIcons.apiKey,
                        size: 16,
                      ),
                      label: Text(
                        entry.mobileCompat == PluginMobileCompat.oauth ||
                                cliLauncher != null
                            ? context.tr('浏览器 OAuth 授权 / 凭据', 'Browser OAuth / Credentials')
                            : context.tr('配置 API 密钥 / 变量', 'Configure API Key / Vars'),
                      ),
                    ),
                  if (cliLauncher != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        final runtime = ref.read(localRuntimeProvider).status;
                        final homePath = runtime.homePath ?? '';
                        final isLinuxContainer =
                            runtime.executionMode == 'appine' ||
                            runtime.executionMode == 'proot';
                        final cmd = cliLauncher.terminalLoginCommand(
                          homePath,
                          isLinuxContainer: isLinuxContainer,
                        );
                        unawaited(Clipboard.setData(ClipboardData(text: cmd)));
                        showBriefNotice(
                          context,
                          context.tr('正在终端运行 ${cliLauncher.toolName} auth login', 'Running ${cliLauncher.toolName} auth login in terminal'),
                        );
                        unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  TerminalScreen(initialCommand: cmd),
                            ),
                          ),
                        );
                      },
                      icon: const Icon(AppIcons.terminal, size: 16),
                      label: Text(context.tr('终端运行 ${cliLauncher.toolName} auth login', 'Run ${cliLauncher.toolName} auth login')),
                    )
                  else if (entry.mobileCompat == PluginMobileCompat.oauth ||
                      _detail.mcpServers.any((s) => s.requiresOAuth))
                    OutlinedButton.icon(
                      onPressed: () {
                        unawaited(
                          Clipboard.setData(const ClipboardData(text: '/mcp')),
                        );
                        showBriefNotice(context, context.tr('已复制 /mcp，正在终端启动 agy', 'Copied /mcp — opening agy in terminal'));
                        unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  const TerminalScreen(initialCommand: 'agy'),
                            ),
                          ),
                        );
                      },
                      icon: const Icon(AppIcons.terminal, size: 16),
                      label: Text(context.tr('打开终端执行 /mcp 授权', 'Open Terminal for /mcp Auth')),
                    ),
                ],
              ),
            );
          },
        ),
    ];
  }

  List<Widget> _buildAgentsRulesTab(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh, {
    required bool installed,
  }) {
    final hasAny =
        _detail.agents.isNotEmpty ||
        _detail.rules.isNotEmpty ||
        _detail.hooks.isNotEmpty;

    if (!hasAny) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(16),
            child: Text(
              installed
                  ? context.tr('该插件未定义独立的自定义子智能体 (agents/)、规则 (rules/) 或生命周期钩子 (hooks.json)。', 'No custom agents, rules, or lifecycle hooks defined in this plugin.')
                  : context.tr('若该插件包含自定义子智能体、编码规范 Rules 或生命周期 Hooks，安装后 AGY Go 会自动解析并在此完整展示。', 'Custom agents, rules, and hooks will appear here once installed.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ),
        ),
      ];
    }

    return [
      if (_detail.agents.isNotEmpty) ...[
        _SectionTitle(title: context.tr('自定义子智能体 (${_detail.agents.length})', 'Custom Agents (${_detail.agents.length})')),
        _buildSimpleSummaryCard(context, scheme, dsh, _detail.agents),
        const SizedBox(height: 12),
      ],
      if (_detail.rules.isNotEmpty) ...[
        _SectionTitle(title: context.tr('内置规则 (${_detail.rules.length})', 'Rules (${_detail.rules.length})')),
        _buildSimpleSummaryCard(context, scheme, dsh, _detail.rules),
        const SizedBox(height: 12),
      ],
      if (_detail.hooks.isNotEmpty) ...[
        _SectionTitle(title: context.tr('生命周期钩子 Hooks (${_detail.hooks.length})', 'Lifecycle Hooks (${_detail.hooks.length})')),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GlassSurface(
            tier: GlassTier.card,
            borderRadius: AppShape.radiusLg,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final h in _detail.hooks)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _DetailTag(
                              label: h.event,
                              color: h.isShellCommand
                                  ? dsh.warning
                                  : scheme.primary,
                            ),
                            if (h.matcher.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Text(
                                h.matcher,
                                style: const TextStyle(
                                  fontFamily: 'JetBrainsMono',
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          h.action,
                          style: TextStyle(
                            fontFamily: h.isShellCommand
                                ? 'JetBrainsMono'
                                : null,
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  Widget _buildSimpleSummaryCard(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh,
    List<PluginAgentOrRuleSummary> items,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: 14,
                  endIndent: 14,
                  color: scheme.outlineVariant.withValues(alpha: 0.35),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            items[i].name,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (items[i].isAlwaysOn)
                          _DetailTag(label: context.tr('常驻生效', 'Always On'), color: dsh.warning),
                      ],
                    ),
                    if (items[i].description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        items[i].description,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  bool get _hasElevatedPermission => _detail.permissions.any(
    (p) => p.level == PluginPermissionLevel.elevated,
  );
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({required this.item});

  final PluginPermissionItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final tint = switch (item.level) {
      PluginPermissionLevel.info => dsh.success,
      PluginPermissionLevel.account => scheme.primary,
      PluginPermissionLevel.elevated => dsh.warning,
    };
    final icon = switch (item.level) {
      PluginPermissionLevel.info => AppIcons.verified,
      PluginPermissionLevel.account => AppIcons.lock,
      PluginPermissionLevel.elevated => AppIcons.warning,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 16, color: tint),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _DetailTag(label: item.level.badge, color: tint),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  item.detail,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _DetailTag extends StatelessWidget {
  const _DetailTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
