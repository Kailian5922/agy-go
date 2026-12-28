import '../../l10n/app_strings.dart';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/agy_config_state.dart';
import '../../state/plugin_detail_state.dart';
import '../../state/plugin_marketplace_state.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/pressable.dart';
import '../common/search_capsule.dart';
import '../common/segmented_pill.dart';
import '../common/status_chip.dart';
import '../terminal/terminal_screen.dart';
import '../theme/theme.dart';
import '../web/remote_control_sheet.dart';
import 'plugin_brand_icon.dart';
import 'plugin_detail_page.dart';

/// Filter options for publisher bar in the Marketplace Discover tab.
enum _PublisherFilter { all, google, partner }

/// Filter options for shelf pills in the Marketplace Discover tab.
enum _ShelfFilter {
  featured,
  all,
  buildWithGoogle,
  workspace,
  devTools,
  cloudHosting,
  productivity,
  designMedia,
  science,
  business;

  String get label => switch (this) {
    _ShelfFilter.featured => tr('推荐与更多', 'Featured'),
    _ShelfFilter.all => tr('全部货架', 'All Shelves'),
    _ShelfFilter.buildWithGoogle => MarketplaceShelf.buildWithGoogle.label,
    _ShelfFilter.workspace => MarketplaceShelf.workspace.label,
    _ShelfFilter.devTools => MarketplaceShelf.devTools.label,
    _ShelfFilter.cloudHosting => MarketplaceShelf.cloudHosting.label,
    _ShelfFilter.productivity => MarketplaceShelf.productivity.label,
    _ShelfFilter.designMedia => MarketplaceShelf.designMedia.label,
    _ShelfFilter.science => MarketplaceShelf.science.label,
    _ShelfFilter.business => MarketplaceShelf.business.label,
  };

  MarketplaceShelf? get shelf => switch (this) {
    _ShelfFilter.featured || _ShelfFilter.all => null,
    _ShelfFilter.buildWithGoogle => MarketplaceShelf.buildWithGoogle,
    _ShelfFilter.workspace => MarketplaceShelf.workspace,
    _ShelfFilter.devTools => MarketplaceShelf.devTools,
    _ShelfFilter.cloudHosting => MarketplaceShelf.cloudHosting,
    _ShelfFilter.productivity => MarketplaceShelf.productivity,
    _ShelfFilter.designMedia => MarketplaceShelf.designMedia,
    _ShelfFilter.science => MarketplaceShelf.science,
    _ShelfFilter.business => MarketplaceShelf.business,
  };
}

/// Official Google Antigravity Plugin Marketplace browser & installer view.
class PluginMarketplaceDiscoverSection extends ConsumerStatefulWidget {
  const PluginMarketplaceDiscoverSection({super.key});

  @override
  ConsumerState<PluginMarketplaceDiscoverSection> createState() =>
      _PluginMarketplaceDiscoverSectionState();
}

class _PluginMarketplaceDiscoverSectionState
    extends ConsumerState<PluginMarketplaceDiscoverSection> {
  final _searchCtrl = TextEditingController();
  _PublisherFilter _publisher = _PublisherFilter.all;
  _ShelfFilter _shelf = _ShelfFilter.featured;
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesPublisher(MarketplacePluginEntry item) {
    if (_publisher == _PublisherFilter.google &&
        item.publisher != MarketplacePublisher.google) {
      return false;
    }
    if (_publisher == _PublisherFilter.partner &&
        item.publisher != MarketplacePublisher.partner) {
      return false;
    }
    return true;
  }

  List<MarketplacePluginEntry> _filteredCatalog(
    List<MarketplacePluginEntry> all,
  ) {
    final q = _query.trim();
    return all.where((item) {
      if (!_matchesPublisher(item)) return false;
      if (q.isEmpty) {
        if (_shelf == _ShelfFilter.featured && !item.featured) {
          return false;
        }
        final targetShelf = _shelf.shelf;
        if (targetShelf != null && item.shelf != targetShelf) {
          return false;
        }
      } else {
        final targetShelf = _shelf.shelf;
        if (targetShelf != null && item.shelf != targetShelf) {
          return false;
        }
        if (!item.matchesQuery(q)) return false;
      }
      return true;
    }).toList();
  }

  List<MarketplacePluginEntry> _morePluginsForFeaturedView(
    List<MarketplacePluginEntry> all,
  ) {
    if (_query.trim().isNotEmpty || _shelf != _ShelfFilter.featured) {
      return const [];
    }
    return all.where((item) => _matchesPublisher(item) && !item.featured).toList();
  }

  Future<void> _installEntry(MarketplacePluginEntry entry) async {
    final notifier = ref.read(pluginMarketplaceProvider.notifier);
    final result = await notifier.installPlugin(
      entry.installTarget,
      knownId: entry.id,
      displayName: entry.displayName,
      mobileCompatHint: entry.mobileCompat,
    );
    if (!mounted) return;
    if (result.cancelled) {
      showBriefNotice(context, result.message);
      return;
    }
    if (!result.ok) {
      await showPluginInstallErrorDialog(
        context,
        target: entry.installTarget,
        displayName: entry.displayName,
        result: result,
      );
      return;
    }
    showBriefNotice(context, result.message);
    if (result.needsCredentialSetup ||
        entry.mobileCompat == PluginMobileCompat.oauth) {
      final config = ref.read(agyConfigProvider);
      final local = config.plugins.cast<AgyPluginItem?>().firstWhere(
        (p) => p?.id.toLowerCase() == result.pluginId.toLowerCase(),
        orElse: () => null,
      );
      final cli = ref
          .read(pluginMarketplaceProvider)
          .cliInstalledById[result.pluginId.toLowerCase()];
      final dir = local?.dirPath.isNotEmpty == true
          ? local!.dirPath
          : (cli?.path ?? '');
      if (dir.isNotEmpty || entry.mobileCompat == PluginMobileCompat.oauth) {
        await showPluginCredentialsSheet(
          context,
          ref,
          pluginId: local?.id ?? result.pluginId,
          displayName: entry.displayName,
          pluginDir: dir,
          iconUrl: entry.iconUrl,
          localPlugin: local,
          mobileCompat: entry.mobileCompat,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final market = ref.watch(pluginMarketplaceProvider);
    final config = ref.watch(agyConfigProvider);
    final runtime = ref.watch(localRuntimeProvider);
    final settings = ref.watch(settingsProvider);
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);

    final installedIds = <String>{
      for (final p in config.plugins) p.id.toLowerCase(),
      for (final p in market.cliInstalled) p.name.toLowerCase(),
    };
    final localById = <String, AgyPluginItem>{
      for (final p in config.plugins) p.id.toLowerCase(): p,
    };
    final cliById = market.cliInstalledById;

    final items = _filteredCatalog(market.catalog);
    final moreItems = _morePluginsForFeaturedView(market.catalog);
    final needsOAuthLogin = settings.authMode == LocalAuthMode.geminiApiKey;
    final cliMissing = !runtime.status.isAnyBackendInstalled;

    Widget buildPluginRow(MarketplacePluginEntry entry) {
      final key = entry.id.toLowerCase();
      final progress = market.activeInstalls[key];
      return _MarketplacePluginRow(
        entry: entry,
        installed: installedIds.contains(key),
        cliPlugin: cliById[key],
        localPlugin: localById[key],
        busy: market.busyIds.contains(key),
        installProgress: progress,
        onTap: () => unawaited(
          showMarketplacePluginDetailSheet(
            context,
            ref,
            entry: entry,
            localPlugin: localById[key],
            cliPlugin: cliById[key],
          ),
        ),
        onInstall: () => unawaited(_installEntry(entry)),
        onCancelInstall: progress == null
            ? null
            : () => unawaited(
                ref
                    .read(pluginMarketplaceProvider.notifier)
                    .cancelPluginInstall(progress.opId),
              ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cliMissing || needsOAuthLogin)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _MarketplaceNoticeBanner(
              icon: cliMissing ? AppIcons.warning : AppIcons.info,
              tint: cliMissing ? dsh.warning : scheme.primary,
              title: cliMissing
                  ? context.tr('尚未安装本地 Antigravity CLI', 'Local Antigravity CLI Not Installed')
                  : context.tr('当前使用 API Key 模式', 'Using API Key Mode'),
              body: cliMissing
                  ? context.tr('请先前往「引擎」页面安装本地 agy CLI，即可一键安装官方商店插件。', 'Install local agy CLI in Engine to install official marketplace plugins.')
                  : context.tr('官方商店（antigravity-plugins-official / partners）安装需先完成 Google 账号 OAuth 登录；你仍可在「自定义」页通过 GitHub 链接直接安装开源插件。', 'Official marketplace installs require Google OAuth sign-in; you can still install open-source plugins via GitHub URL in Custom.'),
            ),
          ),

        if (market.activeInstalls.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final progress in market.activeInstalls.values) ...[
                  PluginInstallProgressCard(
                    key: ValueKey('marketplace-install-progress-${progress.pluginKey}'),
                    progress: progress,
                    onCancel: () => unawaited(
                      ref
                          .read(pluginMarketplaceProvider.notifier)
                          .cancelPluginInstall(progress.opId),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),

        // Search box
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SearchCapsule(
            key: const ValueKey('marketplace-search-input'),
            controller: _searchCtrl,
            hint: context.tr('搜索官方插件（如 Flutter、Firebase、Looker、n8n、Meshy…）', 'Search plugins (Flutter, Firebase, Looker, n8n, Meshy…)'),
            onChanged: (v) => setState(() => _query = v),
            onClear: () {
              _searchCtrl.clear();
              setState(() => _query = '');
            },
          ),
        ),

        // Publisher filter segmented control
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SegmentedPill<_PublisherFilter>(
            selected: _publisher,
            onChanged: (v) => setState(() {
              _publisher = v;
              if (_shelf == _ShelfFilter.featured && v != _PublisherFilter.all) {
                _shelf = _ShelfFilter.all;
              }
            }),
            segments: [
              PillSegment(_PublisherFilter.all, context.tr('全部 (${market.catalog.length})', 'All (${market.catalog.length})')),
              PillSegment(
                _PublisherFilter.google,
                'Google (${market.catalog.where((e) => e.publisher == MarketplacePublisher.google).length})',
              ),
              PillSegment(
                _PublisherFilter.partner,
                context.tr('合作伙伴 (${market.catalog.where((e) => e.publisher == MarketplacePublisher.partner).length})', 'Partners (${market.catalog.where((e) => e.publisher == MarketplacePublisher.partner).length})'),
              ),
            ],
          ),
        ),

        // Horizontal shelf filter chips
        SizedBox(
          height: 36,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: _ShelfFilter.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final shelf = _ShelfFilter.values[index];
              final selected = _shelf == shelf;
              return _ShelfPillChip(
                key: ValueKey('marketplace-shelf-${shelf.name}'),
                label: shelf.label,
                selected: selected,
                onTap: () => setState(() => _shelf = shelf),
              );
            },
          ),
        ),
        const SizedBox(height: 10),

        // Sync metadata line
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  market.syncingCatalog
                      ? context.tr('正在同步 antigravity.google 官方目录…', 'Syncing antigravity.google catalog…')
                      : market.lastSyncError != null
                          ? market.lastSyncError!
                          : market.syncedFromLive
                              ? context.tr('已同步官方商店目录 · 共 ${market.catalog.length} 款', 'Synced official catalog · ${market.catalog.length} plugins')
                              : context.tr('内置官方完整目录 · 共 ${market.catalog.length} 款（下拉或点右上角可在线同步）', 'Built-in catalog · ${market.catalog.length} plugins (pull to sync)'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: dsh.textTertiary,
                  ),
                ),
              ),
              if (market.syncingCatalog)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                ),
            ],
          ),
        ),

        if (items.isEmpty && moreItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
            child: Column(
              children: [
                Icon(AppIcons.noResults, size: 32, color: dsh.textTertiary),
                const SizedBox(height: 8),
                Text(
                  context.tr('没有匹配的官方插件', 'No matching plugins'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr('可切换至「全部货架」或前往「自定义」标签通过 GitHub 链接安装第三方插件。', 'Try All Shelves or install third-party plugins via GitHub URL in Custom.'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          )
        else ...[
          if (items.isNotEmpty)
            ListPageCard(
              title: _query.trim().isNotEmpty
                  ? context.tr('搜索结果 (${items.length})', 'Search Results (${items.length})')
                  : (_shelf == _ShelfFilter.featured
                        ? context.tr('精选推荐 (${items.length})', 'Featured (${items.length})')
                        : '${_shelf.label} (${items.length})'),
              children: [
                for (final entry in items) buildPluginRow(entry),
              ],
            ),
          if (moreItems.isNotEmpty) ...[
            if (items.isNotEmpty) const SizedBox(height: 14),
            ListPageCard(
              key: const ValueKey('marketplace-more-plugins-card'),
              title: context.tr('更多插件 · 探索其余官方商店插件 (${moreItems.length})', 'More Plugins (${moreItems.length})'),
              children: [
                for (final entry in moreItems) buildPluginRow(entry),
              ],
            ),
          ],
        ],
      ],
    );
  }
}

class _MarketplacePluginRow extends StatelessWidget {
  const _MarketplacePluginRow({
    required this.entry,
    required this.installed,
    required this.cliPlugin,
    required this.localPlugin,
    required this.busy,
    required this.onTap,
    required this.onInstall,
    this.installProgress,
    this.onCancelInstall,
  });

  final MarketplacePluginEntry entry;
  final bool installed;
  final CliInstalledPlugin? cliPlugin;
  final AgyPluginItem? localPlugin;
  final bool busy;
  final PluginInstallProgress? installProgress;
  final VoidCallback onTap;
  final VoidCallback onInstall;
  final VoidCallback? onCancelInstall;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final isGoogle = entry.publisher == MarketplacePublisher.google;
    final accent = isGoogle ? scheme.primary : const Color(0xFF7B61FF);

    final enabled = cliPlugin?.enabled ?? localPlugin?.enabled ?? true;
    final compatColor = switch (entry.mobileCompat) {
      PluginMobileCompat.full => dsh.success,
      PluginMobileCompat.apiKey => dsh.warning,
      PluginMobileCompat.oauth => scheme.primary,
      PluginMobileCompat.desktopNote => dsh.textTertiary,
    };

    return InkWell(
      key: ValueKey('marketplace-plugin-${entry.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PluginBrandIcon(
              pluginId: entry.id,
              displayName: entry.displayName,
              iconUrl: entry.iconUrl,
              localIconPath: resolveLocalPluginIconPath(localPlugin?.dirPath),
              shelf: entry.shelf,
              publisher: entry.publisher,
              size: 40,
              borderRadius: 11,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      _TinyTag(label: entry.publisher.badge, color: accent),
                      _TinyTag(
                        label: entry.mobileCompat.badge,
                        color: compatColor,
                      ),
                    ],
                  ),
                  if (installProgress != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      installProgress!.cancelling
                          ? tr('正在停止安装…', 'Stopping install…')
                          : context.tr('步骤 ${installProgress!.stepIndex}/${installProgress!.totalSteps} · ${installProgress!.stage}', 'Step ${installProgress!.stepIndex}/${installProgress!.totalSteps} · ${installProgress!.stage}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: installProgress!.cancelling
                            ? scheme.error
                            : scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        minHeight: 3,
                        value: installProgress!.cancelling ? null : null,
                        color: installProgress!.cancelling
                            ? scheme.error
                            : scheme.primary,
                      ),
                    ),
                  ] else ...[
                    if (!context.isEn && entry.zhSubtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        entry.zhSubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      entry.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (busy && installProgress != null && onCancelInstall != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: OutlinedButton.icon(
                  key: ValueKey('marketplace-stop-${entry.id}'),
                  onPressed: installProgress!.cancelling ? null : onCancelInstall,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                    foregroundColor: scheme.error,
                    side: BorderSide(
                      color: scheme.error.withValues(alpha: 0.45),
                    ),
                  ),
                  icon: Icon(AppIcons.stop, size: 13, color: scheme.error),
                  label: Text(
                    installProgress!.cancelling ? tr('停止中', 'Stopping') : tr('停止', 'Stop'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              )
            else if (busy)
              const Padding(
                padding: EdgeInsets.only(top: 8, right: 8),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (installed)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: StatusChip(
                  tone: enabled ? StatusTone.ok : StatusTone.warn,
                  label: enabled ? context.tr('已安装', 'Installed') : context.tr('待配置', 'Setup'),
                  onTap: onTap,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Pressable(
                  child: FilledButton.tonal(
                    key: ValueKey('marketplace-install-${entry.id}'),
                    onPressed: onInstall,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(58, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(context.tr('安装', 'Install'), style: const TextStyle(fontSize: 12.5)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens the full Antigravity Desktop-parity detail page for a Marketplace or
/// installed plugin (brand logo, starter prompts, screenshots, README, skills,
/// MCP & permissions disclosure, and agents/rules).
Future<void> showMarketplacePluginDetailSheet(
  BuildContext context,
  WidgetRef ref, {
  required MarketplacePluginEntry entry,
  AgyPluginItem? localPlugin,
  CliInstalledPlugin? cliPlugin,
}) async {
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PluginDetailPage(
        entry: entry,
        initialLocalPlugin: localPlugin,
        initialCliPlugin: cliPlugin,
      ),
    ),
  );
}

/// Shows full CLI diagnostics when `agy plugin install` fails, with one-tap
/// copy and a button to retry interactively in the embedded terminal.
Future<void> showPluginInstallErrorDialog(
  BuildContext context, {
  required String target,
  required String displayName,
  required PluginActionResult result,
}) async {
  final cliCmd = 'agy plugin install $target';
  final detailLines = <String>[
    if (result.stderr.trim().isNotEmpty) result.stderr.trim(),
    if (result.stdout.trim().isNotEmpty) result.stdout.trim(),
  ];
  final rawOutput = detailLines.isNotEmpty ? detailLines.join('\n\n') : cliCmd;
  await showAppDialog<void>(
    context: context,
    builder: (d) {
      final scheme = Theme.of(d).colorScheme;
      return AlertDialog(
        title: Text(context.tr('安装「$displayName」失败', 'Failed to install "$displayName"')),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  result.message,
                  style: Theme.of(d).textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.65,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    rawOutput,
                    style: TextStyle(
                      fontFamily: 'JetBrainsMono',
                      fontSize: 11.5,
                      height: 1.4,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  context.tr('可点击「在终端执行安装」查看实时进度，或确认已在「引擎」页完成 Google OAuth 登录且网络可访问 GitHub / Google 服务。', 'Try "Install in Terminal" to watch progress, or verify Google OAuth sign-in in Engine.'),
                  style: Theme.of(d).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              unawaited(
                Clipboard.setData(
                  ClipboardData(text: '${result.message}\n\n$rawOutput'),
                ),
              );
              showBriefNotice(d, d.tr('已复制错误详情', 'Error details copied'));
            },
            child: Text(context.tr('复制错误', 'Copy Error')),
          ),
          TextButton(
            onPressed: () => Navigator.of(d).pop(),
            child: Text(context.tr('关闭', 'Close')),
          ),
          FilledButton.icon(
            key: const ValueKey('plugin-install-error-terminal-btn'),
            onPressed: () {
              Navigator.of(d).pop();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TerminalScreen(initialCommand: cliCmd),
                ),
              );
            },
            icon: const Icon(AppIcons.terminal, size: 16),
            label: Text(context.tr('在终端执行安装', 'Install in Terminal')),
          ),
        ],
      );
    },
  );
}

/// Opens the in-app Credential & OAuth configuration sheet for an installed
/// plugin (`mcp_config.json` variables, `auth.json` providers, and OAuth 2.1 login).
Future<void> showPluginCredentialsSheet(
  BuildContext context,
  WidgetRef ref, {
  required String pluginId,
  required String displayName,
  required String pluginDir,
  String iconUrl = '',
  AgyPluginItem? localPlugin,
  PluginMobileCompat? mobileCompat,
}) async {
  final cfg = ref.read(agyConfigProvider);
  final homePath = ref.read(localRuntimeProvider).status.homePath ?? '';
  final spec = await inspectPluginCredentials(
    pluginId: pluginId,
    pluginDir: pluginDir,
    globalConfigJsonPath: cfg.globalConfigJsonPath,
    homePath: homePath,
    mobileCompatHint: mobileCompat,
  );
  if (!context.mounted) return;
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => _PluginCredentialsSheet(
      spec: spec,
      displayName: displayName,
      iconUrl: iconUrl,
      localPlugin: localPlugin,
      mobileCompat: mobileCompat,
    ),
  );
}

class _PluginCredentialsSheet extends ConsumerStatefulWidget {
  const _PluginCredentialsSheet({
    required this.spec,
    required this.displayName,
    this.iconUrl = '',
    this.localPlugin,
    this.mobileCompat,
  });

  final PluginCredentialSpec spec;
  final String displayName;
  final String iconUrl;
  final AgyPluginItem? localPlugin;
  final PluginMobileCompat? mobileCompat;

  @override
  ConsumerState<_PluginCredentialsSheet> createState() =>
      _PluginCredentialsSheetState();
}

class _PluginCredentialsSheetState
    extends ConsumerState<_PluginCredentialsSheet> {
  late PluginCredentialSpec _spec;
  final _controllers = <String, TextEditingController>{};
  final _obscured = <String, bool>{};
  final _manualTokenExpanded = <String, bool>{};
  final _manualTokenControllers = <String, TextEditingController>{};
  final _callbackController = TextEditingController();
  bool _saving = false;
  bool _openingHub = false;
  String? _busyOAuthKey;
  McpOAuthSession? _activeSession;
  PluginCliOAuthSession? _activeCliSession;
  String? _activeSessionKey;
  double? _cliDownloadProgress;
  String? _cliStatusMessage;
  String? _oauthError;

  Uri? get _activeAuthorizationUri =>
      _activeCliSession?.authorizationUri ?? _activeSession?.authorizationUri;

  @override
  void initState() {
    super.initState();
    _spec = widget.spec;
    _initControllersFromSpec(_spec);
  }

  void _initControllersFromSpec(PluginCredentialSpec spec) {
    for (final v in spec.variables) {
      if (!_controllers.containsKey(v.name)) {
        final initial = spec.savedValues[v.name] ?? v.defaultValue;
        _controllers[v.name] = TextEditingController(text: initial);
        _obscured[v.name] = v.secret;
      }
    }
    for (final s in spec.oauthServers) {
      if ((s.supportsRemoteMcpOAuth ||
              (!s.supportsInAppOAuth &&
                  spec.pluginId.toLowerCase() == 'github')) &&
          !_manualTokenControllers.containsKey(s.serverKey)) {
        _manualTokenControllers[s.serverKey] = TextEditingController();
      }
    }
  }

  @override
  void dispose() {
    final session = _activeSession;
    _activeSession = null;
    if (session != null) {
      unawaited(session.cancel());
    }
    final cliSession = _activeCliSession;
    _activeCliSession = null;
    if (cliSession != null) {
      unawaited(cliSession.cancel());
    }
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final c in _manualTokenControllers.values) {
      c.dispose();
    }
    _callbackController.dispose();
    super.dispose();
  }

  Future<void> _reloadSpec() async {
    final cfg = ref.read(agyConfigProvider);
    final homePath = ref.read(localRuntimeProvider).status.homePath ?? '';
    final refreshed = await inspectPluginCredentials(
      pluginId: _spec.pluginId,
      pluginDir: _spec.pluginDir,
      globalConfigJsonPath: cfg.globalConfigJsonPath,
      homePath: homePath,
      mobileCompatHint: widget.mobileCompat,
    );
    if (!mounted) return;
    setState(() {
      _spec = refreshed;
      _initControllersFromSpec(refreshed);
    });
  }

  Future<void> _save() async {
    for (final v in _spec.variables) {
      final val = _controllers[v.name]?.text.trim() ?? '';
      if (v.required && val.isEmpty) {
        showBriefNotice(context, context.tr('请填写必填项：${v.label}', 'Required field: ${v.label}'));
        return;
      }
    }
    setState(() => _saving = true);
    try {
      final values = <String, String>{
        for (final entry in _controllers.entries)
          entry.key: entry.value.text.trim(),
      };
      final res = await ref
          .read(pluginMarketplaceProvider.notifier)
          .saveCredentialsAndEnable(
            pluginId: _spec.pluginId,
            pluginDir: _spec.pluginDir,
            values: values,
            localPlugin: widget.localPlugin,
          );
      if (!mounted) return;
      if (!res.ok) {
        showBriefNotice(context, res.message);
        return;
      }
      await _reloadSpec();
      if (!mounted) return;
      if (_spec.hasUnauthorizedOAuth) {
        showBriefNotice(context, context.tr('变量已保存，现在可点击上方按钮完成浏览器 OAuth 登录', 'Saved — tap above to finish browser OAuth'));
        return;
      }
      showBriefNotice(context, res.message);
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _startBrowserOAuth(PluginOAuthServerInfo srv) async {
    if (_busyOAuthKey != null) return;
    if (srv.cliLauncher != null) {
      await _startCliBrowserOAuth(srv, srv.cliLauncher!);
      return;
    }
    setState(() {
      _busyOAuthKey = srv.serverKey;
      _oauthError = null;
      _callbackController.clear();
    });
    McpOAuthSession? session;
    try {
      session = await McpOAuthSession.start(
        serverUrl: srv.serverUrl,
        clientId: srv.clientId,
        scopes: srv.scopes,
      );
      if (!mounted) {
        await session.cancel();
        return;
      }
      setState(() {
        _activeSession = session;
        _activeSessionKey = srv.serverKey;
      });
      final launched = await launchUrl(
        session.authorizationUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        showBriefNotice(context, context.tr('未能自动唤起浏览器，请复制下方授权链接在浏览器打开', 'Could not open browser — copy the auth URL below'));
      }
      final tokenRecord = await session.waitForToken();
      if (!mounted) return;
      final res = await ref
          .read(pluginMarketplaceProvider.notifier)
          .saveOAuthAuthorization(
            pluginId: _spec.pluginId,
            serverKey: srv.serverKey,
            serverUrl: srv.serverUrl,
            tokenRecord: tokenRecord,
            transportType: srv.transportType,
            localPlugin: widget.localPlugin,
          );
      await _reloadSpec();
      if (!mounted) return;
      showBriefNotice(context, res.message);
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (!msg.contains('已取消')) {
        setState(() => _oauthError = msg);
        showBriefNotice(context, msg);
      }
    } finally {
      if (mounted) {
        setState(() {
          if (_activeSession == session) {
            _activeSession = null;
            _activeSessionKey = null;
          }
          _busyOAuthKey = null;
        });
      }
    }
  }

  Future<void> _startCliBrowserOAuth(
    PluginOAuthServerInfo srv,
    PluginCliLauncherInfo launcher,
  ) async {
    setState(() {
      _busyOAuthKey = srv.serverKey;
      _oauthError = null;
      _cliDownloadProgress = null;
      _cliStatusMessage = context.tr('正在准备 ${launcher.toolName} 授权组件…', 'Preparing ${launcher.toolName} auth…');
      _callbackController.clear();
    });
    PluginCliOAuthSession? cliSession;
    try {
      final runtime = ref.read(localRuntimeProvider).status;
      cliSession = await PluginCliOAuthSession.start(
        launcher: launcher,
        runtime: runtime,
        onProgress: (progress, stage) {
          if (!mounted) return;
          setState(() {
            _cliDownloadProgress = progress;
            _cliStatusMessage = stage;
          });
        },
      );
      if (!mounted) {
        await cliSession.cancel();
        return;
      }
      setState(() {
        _activeCliSession = cliSession;
        _activeSessionKey = srv.serverKey;
        _cliDownloadProgress = null;
        _cliStatusMessage = null;
      });
      final launched = await launchUrl(
        cliSession.authorizationUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        showBriefNotice(context, context.tr('未能自动唤起浏览器，请复制下方授权链接在浏览器打开', 'Could not open browser — copy the auth URL below'));
      }
      await cliSession.waitForCompletion();
      if (!mounted) return;
      await ref.read(agyConfigProvider.notifier).refresh();
      await ref
          .read(pluginMarketplaceProvider.notifier)
          .setPluginEnabled(
            _spec.pluginId,
            true,
            localPlugin: widget.localPlugin,
          );
      await _reloadSpec();
      if (!mounted) return;
      showBriefNotice(
        context,
        context.tr('已完成「${launcher.toolName}」账号授权，现在可以直接在对话中使用该插件！', 'Authorized "${launcher.toolName}" — ready to use in chat!'),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      if (!msg.contains('已取消')) {
        setState(() => _oauthError = msg);
        showBriefNotice(context, msg);
      }
    } finally {
      if (mounted) {
        setState(() {
          if (_activeCliSession == cliSession) {
            _activeCliSession = null;
            _activeSessionKey = null;
          }
          _busyOAuthKey = null;
          _cliDownloadProgress = null;
          _cliStatusMessage = null;
        });
      }
    }
  }

  Future<void> _cancelActiveOAuth() async {
    final session = _activeSession;
    final cliSession = _activeCliSession;
    _activeSession = null;
    _activeCliSession = null;
    _activeSessionKey = null;
    if (session != null) {
      await session.cancel();
    }
    if (cliSession != null) {
      await cliSession.cancel();
    }
    if (mounted) {
      setState(() {
        _busyOAuthKey = null;
        _cliDownloadProgress = null;
        _cliStatusMessage = null;
      });
    }
  }

  void _submitManualCallback() {
    final cliSession = _activeCliSession;
    if (cliSession != null) {
      try {
        cliSession.submitManualCallback(_callbackController.text);
        setState(() => _oauthError = null);
        showBriefNotice(context, context.tr('已提交授权回调，正在完成登录…', 'Callback submitted, finishing sign-in…'));
      } catch (e) {
        setState(() => _oauthError = e.toString());
        showBriefNotice(context, e.toString());
      }
      return;
    }
    final session = _activeSession;
    if (session == null) return;
    try {
      session.submitManualCallback(_callbackController.text);
    } catch (e) {
      setState(() => _oauthError = e.toString());
      showBriefNotice(context, e.toString());
    }
  }

  Future<void> _saveManualToken(PluginOAuthServerInfo srv) async {
    final raw = _manualTokenControllers[srv.serverKey]?.text.trim() ?? '';
    if (raw.isEmpty) {
      showBriefNotice(context, context.tr('请先输入 Token', 'Enter a token first'));
      return;
    }
    setState(() {
      _busyOAuthKey = srv.serverKey;
      _oauthError = null;
    });
    try {
      final dirName = _spec.pluginDir
          .replaceAll(RegExp(r'/+$'), '')
          .split('/')
          .where((s) => s.isNotEmpty)
          .lastOrNull ??
          _spec.pluginId;
      final res = srv.isCliAuth && !srv.supportsRemoteMcpOAuth
          ? await ref
                .read(pluginMarketplaceProvider.notifier)
                .saveCliPluginToken(
                  pluginId: _spec.pluginId,
                  pluginDirName: dirName,
                  rawToken: raw,
                  localPlugin: widget.localPlugin,
                )
          : await ref
                .read(pluginMarketplaceProvider.notifier)
                .saveManualBearerToken(
                  pluginId: _spec.pluginId,
                  serverKey: srv.serverKey,
                  serverUrl: srv.serverUrl,
                  rawToken: raw,
                  transportType: srv.transportType,
                  localPlugin: widget.localPlugin,
                );
      _manualTokenControllers[srv.serverKey]?.clear();
      await _reloadSpec();
      if (!mounted) return;
      setState(() => _manualTokenExpanded[srv.serverKey] = false);
      showBriefNotice(context, res.message);
    } finally {
      if (mounted) setState(() => _busyOAuthKey = null);
    }
  }

  Future<void> _clearOAuth(PluginOAuthServerInfo srv) async {
    setState(() {
      _busyOAuthKey = srv.serverKey;
      _oauthError = null;
    });
    try {
      final dirName = _spec.pluginDir
          .replaceAll(RegExp(r'/+$'), '')
          .split('/')
          .where((s) => s.isNotEmpty)
          .lastOrNull ??
          _spec.pluginId;
      final res = srv.cliLauncher != null
          ? await ref
                .read(pluginMarketplaceProvider.notifier)
                .clearCliPluginAuthorization(launcher: srv.cliLauncher!)
          : (srv.isCliAuth && !srv.supportsRemoteMcpOAuth
                ? await ref
                      .read(pluginMarketplaceProvider.notifier)
                      .clearPluginToken(
                        pluginId: _spec.pluginId,
                        pluginDirName: dirName,
                        displayName: srv.serverKey,
                      )
                : await ref
                      .read(pluginMarketplaceProvider.notifier)
                      .clearOAuthAuthorization(
                        pluginId: _spec.pluginId,
                        serverKey: srv.serverKey,
                        serverUrl: srv.serverUrl,
                      ));
      await _reloadSpec();
      if (!mounted) return;
      showBriefNotice(context, res.message);
    } finally {
      if (mounted) setState(() => _busyOAuthKey = null);
    }
  }

  void _openTerminalAuth({PluginCliLauncherInfo? cliLauncher}) {
    if (cliLauncher != null) {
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
      Navigator.of(context).pop();
      showBriefNotice(context, context.tr('正在终端运行 ${cliLauncher.toolName} auth login', 'Running ${cliLauncher.toolName} auth login in terminal'));
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TerminalScreen(initialCommand: cmd),
        ),
      );
      return;
    }
    unawaited(Clipboard.setData(const ClipboardData(text: '/mcp')));
    Navigator.of(context).pop();
    showBriefNotice(context, context.tr('已复制 /mcp，正在终端启动 agy', 'Copied /mcp — opening agy in terminal'));
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const TerminalScreen(initialCommand: 'agy'),
      ),
    );
  }

  void _openTerminalPluginManager() {
    unawaited(Clipboard.setData(const ClipboardData(text: '/plugin')));
    Navigator.of(context).pop();
    showBriefNotice(context, context.tr('已复制 /plugin，正在终端启动 agy 管理托管授权', 'Copied /plugin — opening agy in terminal'));
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const TerminalScreen(initialCommand: 'agy'),
      ),
    );
  }

  Future<void> _openOfficialHubOAuth() async {
    if (_openingHub) return;
    setState(() => _openingHub = true);
    try {
      final opened = await openLocalHubWebUiFlow(
        context,
        ref,
        title: context.tr('官方插件授权 · ${widget.displayName}', 'Official Auth · ${widget.displayName}'),
        bannerHint:
            context.tr('请在官方本地网页版中进入插件 / Customizations，找到「${widget.displayName}」完成 OAuth 连接或账号切换；关闭返回后将自动刷新状态', 'Open Plugins / Customizations in the local web Hub to connect "${widget.displayName}". Status refreshes on return.'),
      );
      if (opened && mounted) {
        await _reloadSpec();
      }
    } finally {
      if (mounted) setState(() => _openingHub = false);
    }
  }

  Widget _buildOfficialHubOAuthCard(
    BuildContext context,
    ColorScheme scheme,
    DshColors dsh, {
    bool forCliPlugin = false,
  }) {
    return Container(
      key: ValueKey('plugin-oauth-hub-card-${_spec.pluginId}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: (forCliPlugin
                ? scheme.surfaceContainerHighest.withValues(alpha: 0.42)
                : scheme.primaryContainer.withValues(alpha: 0.24)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (forCliPlugin ? scheme.outlineVariant : scheme.primary)
              .withValues(alpha: forCliPlugin ? 0.45 : 0.32),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                AppIcons.webConsole,
                size: 16,
                color: forCliPlugin ? scheme.onSurfaceVariant : scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  forCliPlugin ? context.tr('官方本地网页版托管授权', 'Local Web Hub Managed Auth') : context.tr('官方本地网页版授权', 'Local Web Hub Auth'),
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _TinyTag(
                label: forCliPlugin ? context.tr('网页版可用', 'Web Hub') : context.tr('推荐', 'Recommended'),
                color: forCliPlugin ? scheme.secondary : scheme.primary,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            forCliPlugin
                ? context.tr('官方 agy --hub 本地网页版使用云端托管 OAuth，完成连接后可在网页版中立即使用「${widget.displayName}」；但当前版本 agy acp 原生聊天的命令行工具仍需本地 token.json，若要在原生聊天直接使用请先完成上方的本地 CLI 授权。', 'agy --hub uses cloud-managed OAuth for immediate web use. Native chat CLI tools still need local token.json (complete local CLI auth above).')
                : context.tr('通过官方 agy --hub 本地页面完成托管 OAuth / 账号重连，外部登录页自动调用 Chrome Custom Tabs，关闭返回后自动同步配置与对话。', 'Complete managed OAuth in local agy --hub via Chrome Custom Tabs. Config syncs automatically on return.'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            key: ValueKey('plugin-oauth-hub-${_spec.pluginId}'),
            onPressed: _openingHub ? null : () => unawaited(_openOfficialHubOAuth()),
            icon: _openingHub
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.webConsole, size: 16),
            label: Text(
              _openingHub
                  ? context.tr('正在启动官方本地网页版…', 'Starting Local Web Hub…')
                  : (forCliPlugin
                        ? context.tr('打开官方本地网页版授权 / 使用', 'Open Local Web Hub')
                        : context.tr('通过官方本地网页版完成授权（推荐）', 'Authorize in Local Web Hub (Recommended)')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOAuthServerCard(
    BuildContext context,
    PluginOAuthServerInfo srv,
    ColorScheme scheme,
    DshColors dsh,
  ) {
    final isWaiting =
        _activeSessionKey == srv.serverKey &&
        (_activeSession != null || _activeCliSession != null);
    final isBusy = _busyOAuthKey == srv.serverKey;
    final isCli = srv.supportsCliOAuth;
    final manualExpanded = _manualTokenExpanded[srv.serverKey] == true;

    if (!srv.supportsInAppOAuth) {
      final isGithub = _spec.pluginId.toLowerCase() == 'github';
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.42),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: (srv.authorized ? dsh.success : scheme.outlineVariant)
                .withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  srv.authorized ? AppIcons.verified : AppIcons.lock,
                  size: 16,
                  color: srv.authorized ? dsh.success : scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('账号 OAuth 授权 · ${srv.serverKey}', 'OAuth Sign-In · ${srv.serverKey}'),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                _TinyTag(
                  label: srv.authorized ? tr('已授权', 'Authorized') : tr('需登录', 'Sign-in required'),
                  color: srv.authorized ? dsh.success : dsh.warning,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              isGithub
                  ? (srv.authorized
                        ? context.tr('已写入 GitHub 访问令牌至 plugin_data/github/token.json，gh 与 git 将自动使用该凭据；也可在终端打开 agy 运行 /plugin 使用官方 GitHub OAuth 托管授权。', 'GitHub token saved to plugin_data/github/token.json for gh & git. You can also use /plugin in agy terminal.')
                        : context.tr('推荐使用 Antigravity 内置 /plugin 完成 GitHub OAuth 连接，或在下方直接粘贴 GitHub Personal Access Token（ghp_... / github_pat_...）立即启用 gh 与 git。', 'Use /plugin in agy for GitHub OAuth, or paste a GitHub PAT below to enable gh & git.'))
                  : context.tr('该插件通过 Antigravity CLI 内部账号授权流程完成 OAuth 登录。点击下方按钮将在内置终端启动 agy，随后可输入 ${srv.isCliAuth ? '/plugin' : '/mcp'} 按提示完成浏览器登录。', 'This plugin uses agy CLI OAuth. Tap below to open agy in the terminal and run ${srv.isCliAuth ? '/plugin' : '/mcp'}.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: srv.authorized ? dsh.success : scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: ValueKey('plugin-oauth-cli-${srv.serverKey}'),
              onPressed: srv.isCliAuth
                  ? _openTerminalPluginManager
                  : () => _openTerminalAuth(),
              icon: const Icon(AppIcons.terminal, size: 16),
              label: Text(
                isGithub
                    ? context.tr('在终端打开 agy (/plugin) 连接 GitHub', 'Open agy (/plugin) for GitHub')
                    : (srv.isCliAuth
                          ? context.tr('在终端打开 agy (/plugin) 完成登录', 'Open agy (/plugin) to Sign In')
                          : context.tr('在终端启动 agy 完成登录', 'Open agy to Sign In')),
              ),
            ),
            if (isGithub || srv.authorized) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (isGithub)
                    TextButton.icon(
                      key: ValueKey(
                        'plugin-oauth-manual-toggle-${srv.serverKey}',
                      ),
                      onPressed: () => setState(() {
                        _manualTokenExpanded[srv.serverKey] = !manualExpanded;
                      }),
                      icon: Icon(
                        manualExpanded ? AppIcons.collapse : AppIcons.apiKey,
                        size: 14,
                      ),
                      label: Text(
                        manualExpanded
                            ? context.tr('收起 GitHub Token 输入', 'Hide GitHub Token')
                            : context.tr('改用 GitHub Token (PAT)', 'Use GitHub Token (PAT)'),
                      ),
                    ),
                  if (srv.authorized)
                    TextButton.icon(
                      key: ValueKey('plugin-oauth-clear-${srv.serverKey}'),
                      onPressed: _busyOAuthKey != null
                          ? null
                          : () => unawaited(_clearOAuth(srv)),
                      icon: Icon(AppIcons.delete, size: 14, color: scheme.error),
                      label: Text(
                        context.tr('清除授权', 'Revoke Auth'),
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                ],
              ),
            ],
            if (isGithub && manualExpanded) ...[
              const SizedBox(height: 6),
              TextField(
                key: ValueKey('plugin-oauth-token-input-${srv.serverKey}'),
                controller: _manualTokenControllers[srv.serverKey],
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: context.tr('粘贴 GitHub Personal Access Token (ghp_...)', 'Paste GitHub PAT (ghp_...)'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                key: ValueKey('plugin-oauth-token-save-${srv.serverKey}'),
                onPressed: _busyOAuthKey != null
                    ? null
                    : () => unawaited(_saveManualToken(srv)),
                icon: const Icon(AppIcons.done, size: 16),
                label: Text(context.tr('保存 GitHub Token', 'Save GitHub Token')),
              ),
            ],
          ],
        ),
      );
    }

    final cliLauncher = srv.cliLauncher;
    final subtitleText = isCli
        ? (srv.accountEmail.isNotEmpty
              ? context.tr('Google 账号：${srv.accountEmail} · 命令：${cliLauncher!.toolName}', 'Google account: ${srv.accountEmail} · CLI: ${cliLauncher!.toolName}')
              : context.tr('CLI 技能插件 · 工具命令：${cliLauncher!.toolName}', 'CLI skill plugin · command: ${cliLauncher!.toolName}'))
        : srv.serverUrl;
    final authorizedDescription = isCli
        ? context.tr('已完成 Google 账号 OAuth 授权（凭据保存在 plugin_data/${cliLauncher!.pluginDirName}/token.json），现在可以直接在聊天中调用 ${cliLauncher.toolName}。', 'Google OAuth authorized (saved to plugin_data/${cliLauncher!.pluginDirName}/token.json). Ready to use ${cliLauncher.toolName} in chat.')
        : (srv.hasRefreshToken
              ? context.tr('已完成 OAuth 授权（支持自动刷新 Token），已自动挂载至 ~/.gemini/config/mcp_config.json，新开聊天即可使用。', 'OAuth authorized (auto-refresh enabled) and mounted in ~/.gemini/config/mcp_config.json.')
              : context.tr('已写入授权凭据并挂载至 ~/.gemini/config/mcp_config.json，新开聊天即可使用。', 'Credentials saved and mounted in ~/.gemini/config/mcp_config.json.');
    final unauthorizedDescription = isCli
        ? context.tr('点击下方按钮将自动准备 ${cliLauncher!.toolName} 命令行组件并唤起系统浏览器完成 Google 账号 OAuth 授权（该插件为 CLI 技能插件，不会出现在 /mcp 中）。', 'Prepares ${cliLauncher!.toolName} and opens browser for Google OAuth (CLI skill plugin; does not appear in /mcp).')
        : context.tr('点击下方按钮将自动发现 OAuth 2.1 授权端点并唤起系统浏览器登录，完成后自动回传 Token 并挂载至聊天会话。', 'Discovers OAuth 2.1 endpoints, opens browser sign-in, and mounts the token for chat.');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (srv.authorized ? dsh.success : scheme.primary).withValues(
            alpha: 0.32,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                srv.authorized ? AppIcons.verified : AppIcons.lock,
                size: 16,
                color: srv.authorized ? dsh.success : scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  srv.serverKey,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _TinyTag(
                label: srv.authorized ? context.tr('已授权', 'Authorized') : context.tr('未授权', 'Not authorized'),
                color: srv.authorized ? dsh.success : dsh.warning,
              ),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            subtitleText,
            style: AppType.monoLabel(color: dsh.textTertiary),
          ),
          const SizedBox(height: 6),
          Text(
            srv.authorized ? authorizedDescription : unauthorizedDescription,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: srv.authorized ? dsh.success : scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          if (isWaiting) ...[
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isCli
                              ? context.tr('正在等待浏览器完成 Google 账号授权回调…', 'Waiting for Google OAuth callback…')
                              : context.tr('正在等待浏览器完成授权回调…', 'Waiting for browser OAuth callback…'),
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          final uri = _activeAuthorizationUri;
                          if (uri != null) {
                            unawaited(
                              launchUrl(
                                uri,
                                mode: LaunchMode.externalApplication,
                              ),
                            );
                          }
                        },
                        icon: const Icon(AppIcons.openExternal, size: 15),
                        label: Text(context.tr('重新打开浏览器', 'Reopen Browser')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          final uri = _activeAuthorizationUri;
                          if (uri != null) {
                            unawaited(
                              Clipboard.setData(
                                ClipboardData(text: uri.toString()),
                              ),
                            );
                            showBriefNotice(context, context.tr('已复制授权链接', 'Auth URL copied'));
                          }
                        },
                        icon: const Icon(AppIcons.copy, size: 15),
                        label: Text(context.tr('复制授权链接', 'Copy Auth URL')),
                      ),
                      TextButton(
                        onPressed: () => unawaited(_cancelActiveOAuth()),
                        child: Text(context.tr('取消', 'Cancel')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isCli
                        ? context.tr('若浏览器跳转到 127.0.0.1 失败，可复制地址栏完整链接或授权码粘贴到下方手动提交：', 'If redirecting to 127.0.0.1 fails, paste the full URL or code below:')
                        : context.tr('若浏览器跳转到 127.0.0.1 失败，可复制地址栏完整链接粘贴到下方手动提交：', 'If redirecting to 127.0.0.1 fails, paste the full URL below:'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: ValueKey(
                            'plugin-oauth-callback-input-${srv.serverKey}',
                          ),
                          controller: _callbackController,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: InputDecoration(
                            hintText: isCli
                                ? 'http://127.0.0.1:.../?code=... 或授权码'
                                : 'http://127.0.0.1:.../callback?code=...',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.tonal(
                        onPressed: _submitManualCallback,
                        child: Text(context.tr('提交', 'Submit')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ] else ...[
            if (isBusy && isCli && _cliStatusMessage != null) ...[
              Text(
                _cliStatusMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: _cliDownloadProgress),
              const SizedBox(height: 8),
            ],
            FilledButton.icon(
              key: ValueKey('plugin-oauth-login-${srv.serverKey}'),
              onPressed: _busyOAuthKey != null
                  ? null
                  : () => unawaited(_startBrowserOAuth(srv)),
              icon: isBusy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.browser, size: 16),
              label: Text(
                isBusy
                    ? (isCli
                          ? (_cliStatusMessage ?? context.tr('正在启动授权…', 'Starting auth…'))
                          : context.tr('正在发现 OAuth 端点…', 'Discovering OAuth endpoints…'))
                    : (srv.authorized ? context.tr('重新通过浏览器 OAuth 登录', 'Re-auth via Browser OAuth') : context.tr('浏览器 OAuth 一键登录', 'Sign In via Browser OAuth')),
              ),
            ),
            if (srv.supportsRemoteMcpOAuth || srv.authorized) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (srv.supportsRemoteMcpOAuth)
                    TextButton.icon(
                      key: ValueKey(
                        'plugin-oauth-manual-toggle-${srv.serverKey}',
                      ),
                      onPressed: () => setState(() {
                        _manualTokenExpanded[srv.serverKey] = !manualExpanded;
                      }),
                      icon: Icon(
                        manualExpanded ? AppIcons.collapse : AppIcons.apiKey,
                        size: 14,
                      ),
                      label: Text(
                        manualExpanded
                            ? context.tr('收起 API Token 输入', 'Hide API Token')
                            : context.tr('改用 API Token (Bearer)', 'Use API Token (Bearer)'),
                      ),
                    ),
                  if (srv.authorized)
                    TextButton.icon(
                      key: ValueKey('plugin-oauth-clear-${srv.serverKey}'),
                      onPressed: _busyOAuthKey != null
                          ? null
                          : () => unawaited(_clearOAuth(srv)),
                      icon: Icon(AppIcons.delete, size: 14, color: scheme.error),
                      label: Text(
                        context.tr('清除授权', 'Revoke Auth'),
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                ],
              ),
            ],
            if (srv.supportsRemoteMcpOAuth && manualExpanded) ...[
              const SizedBox(height: 6),
              TextField(
                key: ValueKey('plugin-oauth-token-input-${srv.serverKey}'),
                controller: _manualTokenControllers[srv.serverKey],
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: context.tr('粘贴 ${srv.serverKey} API Token 或 Bearer Token', 'Paste ${srv.serverKey} API or Bearer token'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                key: ValueKey('plugin-oauth-token-save-${srv.serverKey}'),
                onPressed: _busyOAuthKey != null
                    ? null
                    : () => unawaited(_saveManualToken(srv)),
                icon: const Icon(AppIcons.done, size: 16),
                label: Text(context.tr('保存 Token 并挂载 MCP', 'Save Token & Mount MCP')),
              ),
            ],
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final firstCliLauncher = _spec.oauthServers
        .map((s) => s.cliLauncher)
        .whereType<PluginCliLauncherInfo>()
        .firstOrNull;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  PluginBrandIcon(
                    pluginId: _spec.pluginId,
                    displayName: widget.displayName,
                    iconUrl: widget.iconUrl,
                    localIconPath: resolveLocalPluginIconPath(
                      _spec.pluginDir,
                    ),
                    size: 32,
                    borderRadius: 8,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SheetHeader(context.tr('凭据与授权 · ${widget.displayName}', 'Credentials & Auth · ${widget.displayName}')),
                  ),
                ],
              ),
              if (!_spec.hasAnyAuth) ...[
                _MarketplaceNoticeBanner(
                  icon: AppIcons.verified,
                  tint: dsh.success,
                  title: context.tr('无需额外凭据', 'No Credentials Needed'),
                  body:
                      context.tr('该插件未在 mcp_config.json 或 auth.json 中声明需要手动填写的密钥或 OAuth 参数，启用后即可直接使用。若该插件使用官方新型托管授权，也可直接打开官方本地网页版完成配置。', 'This plugin needs no manual keys or OAuth setup. You can also configure managed auth in the local web Hub.'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: ValueKey('plugin-cred-hub-fallback-${_spec.pluginId}'),
                  onPressed: _openingHub
                      ? null
                      : () => unawaited(_openOfficialHubOAuth()),
                  icon: _openingHub
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AppIcons.webConsole, size: 16),
                  label: Text(
                    _openingHub ? context.tr('正在启动官方本地网页版…', 'Starting Local Web Hub…') : context.tr('在官方本地网页版中配置 / 授权', 'Configure in Local Web Hub'),
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(context.tr('知道了', 'Got It')),
                ),
              ] else ...[
                if (_oauthError != null) ...[
                  _MarketplaceNoticeBanner(
                    icon: AppIcons.warning,
                    tint: scheme.error,
                    title: context.tr('OAuth 授权未完成', 'OAuth Not Complete'),
                    body: _oauthError!,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_spec.hasOAuth) ...[
                  if (firstCliLauncher == null)
                    _buildOfficialHubOAuthCard(context, scheme, dsh),
                  for (final srv in _spec.oauthServers)
                    _buildOAuthServerCard(context, srv, scheme, dsh),
                  if (firstCliLauncher != null)
                    _buildOfficialHubOAuthCard(
                      context,
                      scheme,
                      dsh,
                      forCliPlugin: true,
                    ),
                  if (firstCliLauncher != null) ...[
                    OutlinedButton.icon(
                      key: ValueKey(
                        'plugin-oauth-terminal-${firstCliLauncher.toolName}',
                      ),
                      onPressed: () =>
                          _openTerminalAuth(cliLauncher: firstCliLauncher),
                      icon: const Icon(AppIcons.command, size: 16),
                      label: Text(
                        context.tr('改为在内置终端运行 ${firstCliLauncher.toolName} auth login', 'Run ${firstCliLauncher.toolName} auth login in terminal'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: ValueKey(
                        'plugin-oauth-agy-managed-${firstCliLauncher.toolName}',
                      ),
                      onPressed: _openTerminalPluginManager,
                      icon: const Icon(AppIcons.terminal, size: 16),
                      label: Text(context.tr('在终端打开 agy (/plugin) 管理/重置托管授权', 'Manage / Reset Auth in agy (/plugin)')),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      firstCliLauncher.toolName == 'gdrive'
                          ? context.tr('提示：若切换账号后聊天仍读取旧云盘或返回空，说明 agy 托管凭据（GCLI_ACCESS_TOKEN）仍在生效；可点击上方在终端运行 /plugin 断开后重连，并选择包含目标文件的 Google 账号与完整云盘权限。', 'Tip: If chat still uses the old account after switching, run /plugin in terminal to disconnect & reconnect.')
                          : context.tr('提示：聊天中 agy 会优先使用其托管的 OAuth 凭据（GCLI_ACCESS_TOKEN）；如需切换 Google 账号或断开托管授权，可点击上方在终端运行 /plugin。', 'Tip: agy prefers managed OAuth (GCLI_ACCESS_TOKEN). Run /plugin in terminal to switch accounts or revoke.'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11.5,
                        height: 1.4,
                      ),
                    ),
                  ] else if (_spec.oauthServers.any(
                    (s) => s.supportsRemoteMcpOAuth,
                  ))
                    OutlinedButton.icon(
                      onPressed: () => _openTerminalAuth(),
                      icon: const Icon(AppIcons.command, size: 16),
                      label: Text(context.tr('改为在内置终端启动 agy (/mcp)', 'Open agy (/mcp) in Terminal')),
                    ),
                ],
                if (_spec.hasVariables) ...[
                  if (_spec.hasOAuth) const SizedBox(height: 16),
                  Text(
                    context.tr('填写下方变量后将自动写入 ~/.gemini/config/config.json 并生成命名空间 MCP 覆盖配置，无需手动切终端编辑 JSON。', 'Values below are saved to ~/.gemini/config/config.json and generate the MCP override automatically.'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final v in _spec.variables) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            v.label,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (v.required)
                          _TinyTag(label: context.tr('必填', 'Required'), color: dsh.warning)
                        else
                          _TinyTag(label: context.tr('可选', 'Optional'), color: dsh.textTertiary),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      v.name,
                      style: AppType.monoLabel(color: dsh.textTertiary),
                    ),
                    if (v.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        v.description,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    TextField(
                      key: ValueKey('plugin-cred-${v.name}'),
                      controller: _controllers[v.name],
                      obscureText: _obscured[v.name] ?? false,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        hintText: v.defaultValue.isNotEmpty
                            ? v.defaultValue
                            : context.tr('输入 ${v.label}', 'Enter ${v.label}'),
                        suffixIcon: v.secret
                            ? IconButton(
                                icon: Icon(
                                  (_obscured[v.name] ?? true)
                                      ? AppIcons.showSecret
                                      : AppIcons.hideSecret,
                                  size: 18,
                                ),
                                onPressed: () => setState(() {
                                  _obscured[v.name] =
                                      !(_obscured[v.name] ?? true);
                                }),
                              )
                            : null,
                      ),
                    ),
                    if (v.helpUrl.isNotEmpty)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => unawaited(
                            launchUrl(
                              Uri.parse(v.helpUrl),
                              mode: LaunchMode.externalApplication,
                            ),
                          ),
                          icon: const Icon(AppIcons.openLink, size: 14),
                          label: Text(context.tr('获取此密钥 / 查看说明', 'Get Key / Docs')),
                        ),
                      ),
                    const SizedBox(height: 10),
                  ],
                  FilledButton.icon(
                    key: const ValueKey('plugin-cred-save-btn'),
                    onPressed: _saving ? null : () => unawaited(_save()),
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(AppIcons.done, size: 17),
                    label: Text(_saving ? context.tr('正在保存…', 'Saving…') : context.tr('保存凭据并启用插件', 'Save & Enable Plugin')),
                  ),
                  if (!_spec.hasOAuth) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: ValueKey(
                        'plugin-cred-hub-fallback-${_spec.pluginId}',
                      ),
                      onPressed: _openingHub
                          ? null
                          : () => unawaited(_openOfficialHubOAuth()),
                      icon: _openingHub
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(AppIcons.webConsole, size: 16),
                      label: Text(
                        _openingHub
                            ? context.tr('正在启动官方本地网页版…', 'Starting Local Web Hub…')
                            : context.tr('改在官方本地网页版中配置 / 授权', 'Configure in Local Web Hub'),
                      ),
                    ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Live progress card for an in-flight `agy plugin install` operation,
/// displaying staged progress, elapsed time, live redacted CLI output, and
/// a one-tap stop button.
class PluginInstallProgressCard extends StatefulWidget {
  const PluginInstallProgressCard({
    super.key,
    required this.progress,
    required this.onCancel,
    this.expandedByDefault = false,
  });

  final PluginInstallProgress progress;
  final VoidCallback onCancel;
  final bool expandedByDefault;

  @override
  State<PluginInstallProgressCard> createState() =>
      _PluginInstallProgressCardState();
}

class _PluginInstallProgressCardState extends State<PluginInstallProgressCard> {
  Timer? _tickTimer;
  late bool _showLogs = widget.expandedByDefault;
  final _logScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant PluginInstallProgressCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress.logs.length != oldWidget.progress.logs.length &&
        _showLogs) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_logScroll.hasClients) {
          _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _logScroll.dispose();
    super.dispose();
  }

  String _formatElapsed(DateTime startedAt) {
    final secs = DateTime.now().difference(startedAt).inSeconds.clamp(0, 3599);
    if (secs < 60) return '${secs}s';
    final m = secs ~/ 60;
    final s = secs % 60;
    return '${m}m${s.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = widget.progress;
    final tint = p.cancelling ? scheme.error : scheme.primary;
    final elapsed = _formatElapsed(p.startedAt);
    final latestLog = p.latestLog;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tint.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tint,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.cancelling
                      ? context.tr('正在停止安装「${p.displayName}」…', 'Stopping "${p.displayName}"…')
                      : context.tr('正在安装「${p.displayName}」', 'Installing "${p.displayName}"'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${p.stepIndex}/${p.totalSteps} · $elapsed',
                  style: AppType.mono(
                    size: 10.5,
                    color: tint,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 4,
              color: tint,
              backgroundColor: tint.withValues(alpha: 0.16),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            p.stage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (latestLog.isNotEmpty && !_showLogs) ...[
            const SizedBox(height: 2),
            Text(
              latestLog,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.mono(size: 10.5, color: scheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              if (p.logs.isNotEmpty)
                TextButton.icon(
                  key: ValueKey('plugin-install-toggle-logs-${p.pluginKey}'),
                  onPressed: () => setState(() => _showLogs = !_showLogs),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: Icon(AppIcons.terminal, size: 14),
                  label: Text(
                    _showLogs
                        ? context.tr('收起日志 (${p.logs.length})', 'Hide Logs (${p.logs.length})')
                        : context.tr('查看实时日志 (${p.logs.length})', 'View Live Logs (${p.logs.length})'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              const Spacer(),
              OutlinedButton.icon(
                key: ValueKey('plugin-install-stop-${p.pluginKey}'),
                onPressed: p.cancelling ? null : widget.onCancel,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  foregroundColor: scheme.error,
                  side: BorderSide(color: scheme.error.withValues(alpha: 0.45)),
                ),
                icon: Icon(AppIcons.stop, size: 14, color: scheme.error),
                label: Text(
                  p.cancelling ? tr('正在停止…', 'Stopping…') : tr('停止安装', 'Stop Install'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          if (_showLogs && p.logs.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              height: 112,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
              child: ListView.builder(
                controller: _logScroll,
                itemCount: p.logs.length,
                itemBuilder: (_, i) => Text(
                  p.logs[i],
                  style: const TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 10.5,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Quick installer card allowing users to install plugins directly from any
/// GitHub repository URL, Marketplace ID (`name@marketplace`), or local folder.
class PluginCustomInstallCard extends ConsumerStatefulWidget {
  const PluginCustomInstallCard({super.key});

  @override
  ConsumerState<PluginCustomInstallCard> createState() =>
      _PluginCustomInstallCardState();
}

class _PluginCustomInstallCardState
    extends ConsumerState<PluginCustomInstallCard> {
  final _targetCtrl = TextEditingController();
  bool _installing = false;
  String? _activeTarget;

  @override
  void dispose() {
    _targetCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final target = normalizePluginInstallTarget(_targetCtrl.text);
    if (target.isEmpty) {
      showBriefNotice(context, context.tr('请输入 GitHub 链接、商店插件 ID 或本地目录路径', 'Enter a GitHub URL, plugin ID, or local path'));
      return;
    }
    setState(() {
      _installing = true;
      _activeTarget = target;
    });
    try {
      final res = await ref
          .read(pluginMarketplaceProvider.notifier)
          .installPlugin(target);
      if (!mounted) return;
      if (res.cancelled) {
        showBriefNotice(context, res.message);
        return;
      }
      if (!res.ok) {
        await showPluginInstallErrorDialog(
          context,
          target: target,
          displayName: target,
          result: res,
        );
        return;
      }
      showBriefNotice(context, res.message);
      _targetCtrl.clear();
      if (res.needsCredentialSetup) {
        final local = ref
            .read(agyConfigProvider)
            .plugins
            .cast<AgyPluginItem?>()
            .firstWhere(
              (p) => p?.id.toLowerCase() == res.pluginId.toLowerCase(),
              orElse: () => null,
            );
        if (local != null) {
          await showPluginCredentialsSheet(
            context,
            ref,
            pluginId: local.id,
            displayName: local.name,
            pluginDir: local.dirPath,
            localPlugin: local,
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
          _activeTarget = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeInstalls = ref.watch(
      pluginMarketplaceProvider.select((s) => s.activeInstalls),
    );
    final currentProgress = _activeTarget == null
        ? null
        : activeInstalls.values
              .cast<PluginInstallProgress?>()
              .firstWhere(
                (p) => p?.target == _activeTarget,
                orElse: () => activeInstalls.values.isNotEmpty
                    ? activeInstalls.values.last
                    : null,
              );
    return ListPageCard(
      title: context.tr('从 GitHub 链接 / 商店 ID / 本地目录一键安装', 'Install from GitHub URL / ID / Local Path'),
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('支持直接粘贴 GitHub 仓库地址（如 https://github.com/owner/repo）、官方商店 ID（如 stripe@antigravity-plugins-partners）、完整 agy plugin install 命令或本地插件目录。', 'Paste a GitHub repo URL, marketplace ID (e.g. stripe@antigravity-plugins-partners), full agy plugin install command, or local path.'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('custom-plugin-target-input'),
                controller: _targetCtrl,
                autocorrect: false,
                enabled: !_installing,
                decoration: const InputDecoration(
                  hintText: 'https://github.com/<owner>/<repo> 或 name@marketplace',
                  prefixIcon: Icon(AppIcons.link, size: 18),
                ),
                onSubmitted: (_) => unawaited(_submit()),
              ),
              const SizedBox(height: 10),
              if (_installing && currentProgress != null)
                PluginInstallProgressCard(
                  key: const ValueKey('custom-plugin-install-progress'),
                  progress: currentProgress,
                  expandedByDefault: true,
                  onCancel: () => unawaited(
                    ref
                        .read(pluginMarketplaceProvider.notifier)
                        .cancelPluginInstall(currentProgress.opId),
                  ),
                )
              else
                FilledButton.icon(
                  key: const ValueKey('custom-plugin-install-btn'),
                  onPressed: _installing ? null : () => unawaited(_submit()),
                  icon: _installing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AppIcons.download, size: 17),
                  label: Text(_installing ? context.tr('正在调用 agy plugin install…', 'Running agy plugin install…') : context.tr('立即安装插件', 'Install Plugin')),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ShelfPillChip extends StatelessWidget {
  const _ShelfPillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Pressable(
      child: Material(
        color: selected
            ? scheme.primary
            : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: selected ? scheme.onPrimary : scheme.onSurface,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TinyTag extends StatelessWidget {
  const _TinyTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MarketplaceNoticeBanner extends StatelessWidget {
  const _MarketplaceNoticeBanner({
    required this.icon,
    required this.tint,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tint.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: tint),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: tint,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.38,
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
