import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/agy_config_state.dart';
import '../../state/plugin_marketplace_state.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/pressable.dart';
import '../common/search_capsule.dart';
import '../common/segmented_pill.dart';
import '../common/status_chip.dart';
import '../terminal/terminal_screen.dart';
import '../theme/theme.dart';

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
    _ShelfFilter.featured => '精选推荐',
    _ShelfFilter.all => '全部货架',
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

  List<MarketplacePluginEntry> _filteredCatalog(
    List<MarketplacePluginEntry> all,
  ) {
    final q = _query.trim();
    return all.where((item) {
      if (_publisher == _PublisherFilter.google &&
          item.publisher != MarketplacePublisher.google) {
        return false;
      }
      if (_publisher == _PublisherFilter.partner &&
          item.publisher != MarketplacePublisher.partner) {
        return false;
      }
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

  Future<void> _installEntry(MarketplacePluginEntry entry) async {
    final notifier = ref.read(pluginMarketplaceProvider.notifier);
    final result = await notifier.installPlugin(
      entry.installTarget,
      knownId: entry.id,
    );
    if (!mounted) return;
    showBriefNotice(context, result.message);
    if (result.ok && result.needsCredentialSetup) {
      final config = ref.read(agyConfigProvider);
      final local = config.plugins.cast<AgyPluginItem?>().firstWhere(
        (p) => p?.id.toLowerCase() == result.pluginId.toLowerCase(),
        orElse: () => null,
      );
      if (local != null) {
        await showPluginCredentialsSheet(
          context,
          ref,
          pluginId: local.id,
          displayName: entry.displayName,
          pluginDir: local.dirPath,
          localPlugin: local,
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
    final needsOAuthLogin = settings.authMode == LocalAuthMode.geminiApiKey;
    final cliMissing = !runtime.status.isAnyBackendInstalled;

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
                  ? '尚未安装本地 Antigravity CLI'
                  : '当前使用 API Key 模式',
              body: cliMissing
                  ? '请先前往「引擎」页面安装本地 agy CLI，即可一键安装官方商店插件。'
                  : '官方商店（antigravity-plugins-official / partners）安装需先完成 Google 账号 OAuth 登录；你仍可在「自定义」页通过 GitHub 链接直接安装开源插件。',
            ),
          ),

        // Search box
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SearchCapsule(
            key: const ValueKey('marketplace-search-input'),
            controller: _searchCtrl,
            hint: '搜索官方插件（如 Flutter、Firebase、Figma、Supabase…）',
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
              PillSegment(_PublisherFilter.all, '全部 (${market.catalog.length})'),
              PillSegment(
                _PublisherFilter.google,
                'Google (${market.catalog.where((e) => e.publisher == MarketplacePublisher.google).length})',
              ),
              PillSegment(
                _PublisherFilter.partner,
                '合作伙伴 (${market.catalog.where((e) => e.publisher == MarketplacePublisher.partner).length})',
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
                      ? '正在同步 antigravity.google 官方目录…'
                      : market.lastSyncError != null
                          ? market.lastSyncError!
                          : market.syncedFromLive
                              ? '已同步官方商店目录 · 共 ${market.catalog.length} 款'
                              : '内置官方精选快照 · 共 ${market.catalog.length} 款（下拉或点右上角可在线同步）',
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

        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
            child: Column(
              children: [
                Icon(AppIcons.noResults, size: 32, color: dsh.textTertiary),
                const SizedBox(height: 8),
                Text(
                  '没有匹配的官方插件',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  '可切换至「全部货架」或前往「自定义」标签通过 GitHub 链接安装第三方插件。',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          )
        else
          ListPageCard(
            title: _query.trim().isNotEmpty
                ? '搜索结果 (${items.length})'
                : '${_shelf.label} (${items.length})',
            children: [
              for (final entry in items)
                _MarketplacePluginRow(
                  entry: entry,
                  installed: installedIds.contains(entry.id.toLowerCase()),
                  cliPlugin: cliById[entry.id.toLowerCase()],
                  localPlugin: localById[entry.id.toLowerCase()],
                  busy: market.busyIds.contains(entry.id.toLowerCase()),
                  onTap: () => unawaited(
                    showMarketplacePluginDetailSheet(
                      context,
                      ref,
                      entry: entry,
                      localPlugin: localById[entry.id.toLowerCase()],
                      cliPlugin: cliById[entry.id.toLowerCase()],
                    ),
                  ),
                  onInstall: () => unawaited(_installEntry(entry)),
                ),
            ],
          ),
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
  });

  final MarketplacePluginEntry entry;
  final bool installed;
  final CliInstalledPlugin? cliPlugin;
  final AgyPluginItem? localPlugin;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onInstall;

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
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                _shelfIcon(entry.shelf),
                size: 19,
                color: accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _TinyTag(
                        label: entry.publisher.badge,
                        color: accent,
                      ),
                      const SizedBox(width: 4),
                      _TinyTag(
                        label: entry.mobileCompat.badge,
                        color: compatColor,
                      ),
                    ],
                  ),
                  if (entry.zhSubtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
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
              ),
            ),
            const SizedBox(width: 10),
            if (busy)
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
                  label: enabled ? '已安装' : '待配置',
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
                    child: const Text('安装', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

IconData _shelfIcon(MarketplaceShelf shelf) => switch (shelf) {
  MarketplaceShelf.buildWithGoogle => AppIcons.plugin,
  MarketplaceShelf.workspace => AppIcons.shareFile,
  MarketplaceShelf.devTools => AppIcons.command,
  MarketplaceShelf.cloudHosting => AppIcons.cloud,
  MarketplaceShelf.productivity => AppIcons.allRead,
  MarketplaceShelf.designMedia => AppIcons.gallery,
  MarketplaceShelf.science => AppIcons.running,
  MarketplaceShelf.business => AppIcons.verified,
};

/// Shows rich details, compatibility notes, copyable CLI command, and
/// install/configure/enable/uninstall controls for a Marketplace plugin.
Future<void> showMarketplacePluginDetailSheet(
  BuildContext context,
  WidgetRef ref, {
  required MarketplacePluginEntry entry,
  AgyPluginItem? localPlugin,
  CliInstalledPlugin? cliPlugin,
}) async {
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => _MarketplacePluginDetailSheet(
      entry: entry,
      initialLocalPlugin: localPlugin,
      initialCliPlugin: cliPlugin,
    ),
  );
}

class _MarketplacePluginDetailSheet extends ConsumerWidget {
  const _MarketplacePluginDetailSheet({
    required this.entry,
    this.initialLocalPlugin,
    this.initialCliPlugin,
  });

  final MarketplacePluginEntry entry;
  final AgyPluginItem? initialLocalPlugin;
  final CliInstalledPlugin? initialCliPlugin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final market = ref.watch(pluginMarketplaceProvider);
    final config = ref.watch(agyConfigProvider);
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);

    final local =
        config.plugins.cast<AgyPluginItem?>().firstWhere(
          (p) => p?.id.toLowerCase() == entry.id.toLowerCase(),
          orElse: () => null,
        ) ??
        initialLocalPlugin;
    final cli = market.cliInstalledById[entry.id.toLowerCase()] ?? initialCliPlugin;
    final installed = local != null || cli != null;
    final enabled = cli?.enabled ?? local?.enabled ?? true;
    final busy = market.busyIds.contains(entry.id.toLowerCase());

    final badges = cli?.componentBadges.isNotEmpty == true
        ? cli!.componentBadges
        : (local?.componentBadges ?? const <String>[]);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(entry.displayName),
            if (entry.zhSubtitle.isNotEmpty) ...[
              Text(
                entry.zhSubtitle,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _TinyTag(label: entry.publisher.label, color: scheme.primary),
                _TinyTag(label: entry.shelf.label, color: scheme.onSurfaceVariant),
                _TinyTag(
                  label: entry.mobileCompat.badge,
                  color: entry.mobileCompat == PluginMobileCompat.full
                      ? dsh.success
                      : dsh.warning,
                ),
                if (cli != null && cli.version.isNotEmpty)
                  _TinyTag(label: 'v${cli.version}', color: dsh.textTertiary)
                else if (local != null && local.version.isNotEmpty)
                  _TinyTag(label: 'v${local.version}', color: dsh.textTertiary),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              entry.description,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.45,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            _MarketplaceNoticeBanner(
              icon: entry.mobileCompat == PluginMobileCompat.full
                  ? AppIcons.verified
                  : AppIcons.info,
              tint: entry.mobileCompat == PluginMobileCompat.full
                  ? dsh.success
                  : scheme.primary,
              title: '手机端适配说明 · ${entry.mobileCompat.badge}',
              body: entry.mobileCompat.detailHint,
            ),
            if (badges.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '包含组件：${badges.join(' · ')}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.cliCommand,
                      style: AppType.mono(size: 12, color: scheme.onSurface),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(AppIcons.copy, size: 17),
                    tooltip: '复制安装命令',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: entry.cliCommand));
                      showBriefNotice(context, '已复制 CLI 安装命令');
                    },
                  ),
                ],
              ),
            ),
            if (entry.docsUrl.isNotEmpty || entry.repoUrl.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (entry.docsUrl.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => unawaited(
                        launchUrl(
                          Uri.parse(entry.docsUrl),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                      icon: const Icon(AppIcons.openLink, size: 15),
                      label: const Text('官方文档'),
                    ),
                  if (entry.repoUrl.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => unawaited(
                        launchUrl(
                          Uri.parse(entry.repoUrl),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                      icon: const Icon(AppIcons.openExternal, size: 15),
                      label: const Text('GitHub 仓库'),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (!installed)
              FilledButton.icon(
                onPressed: busy
                    ? null
                    : () async {
                        final res = await ref
                            .read(pluginMarketplaceProvider.notifier)
                            .installPlugin(
                              entry.installTarget,
                              knownId: entry.id,
                            );
                        if (!context.mounted) return;
                        showBriefNotice(context, res.message);
                        if (res.ok && res.needsCredentialSetup) {
                          final freshLocal = ref
                              .read(agyConfigProvider)
                              .plugins
                              .cast<AgyPluginItem?>()
                              .firstWhere(
                                (p) =>
                                    p?.id.toLowerCase() ==
                                    res.pluginId.toLowerCase(),
                                orElse: () => null,
                              );
                          if (freshLocal != null) {
                            Navigator.of(context).pop();
                            await showPluginCredentialsSheet(
                              context,
                              ref,
                              pluginId: freshLocal.id,
                              displayName: entry.displayName,
                              pluginDir: freshLocal.dirPath,
                              localPlugin: freshLocal,
                            );
                          }
                        }
                      },
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(AppIcons.download, size: 17),
                label: Text(busy ? '正在安装…' : '一键安装到 AGY CLI'),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: busy
                          ? null
                          : () async {
                              final res = await ref
                                  .read(pluginMarketplaceProvider.notifier)
                                  .setPluginEnabled(
                                    entry.id,
                                    !enabled,
                                    localPlugin: local,
                                  );
                              if (!context.mounted) return;
                              showBriefNotice(context, res.message);
                            },
                      icon: Icon(
                        enabled ? AppIcons.pause : AppIcons.play,
                        size: 16,
                      ),
                      label: Text(enabled ? '停用' : '启用'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (local != null || (cli?.path.isNotEmpty == true))
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                final dir = local?.dirPath ?? cli?.path ?? '';
                                if (dir.isEmpty) return;
                                await showPluginCredentialsSheet(
                                  context,
                                  ref,
                                  pluginId: local?.id ?? entry.id,
                                  displayName: entry.displayName,
                                  pluginDir: dir,
                                  localPlugin: local,
                                );
                              },
                        icon: const Icon(AppIcons.apiKey, size: 16),
                        label: const Text('配置凭据'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: dsh.danger),
                onPressed: busy
                    ? null
                    : () async {
                        final res = await ref
                            .read(pluginMarketplaceProvider.notifier)
                            .uninstallPlugin(entry.id, localPlugin: local);
                        if (!context.mounted) return;
                        showBriefNotice(context, res.message);
                        if (res.ok) Navigator.of(context).pop();
                      },
                icon: const Icon(AppIcons.delete, size: 16),
                label: const Text('卸载插件'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Opens the in-app Credential & OAuth configuration sheet for an installed
/// plugin (`mcp_config.json` variables, `auth.json` providers, and OAuth hints).
Future<void> showPluginCredentialsSheet(
  BuildContext context,
  WidgetRef ref, {
  required String pluginId,
  required String displayName,
  required String pluginDir,
  AgyPluginItem? localPlugin,
}) async {
  final cfg = ref.read(agyConfigProvider);
  final spec = await inspectPluginCredentials(
    pluginId: pluginId,
    pluginDir: pluginDir,
    globalConfigJsonPath: cfg.globalConfigJsonPath,
  );
  if (!context.mounted) return;
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => _PluginCredentialsSheet(
      spec: spec,
      displayName: displayName,
      localPlugin: localPlugin,
    ),
  );
}

class _PluginCredentialsSheet extends ConsumerStatefulWidget {
  const _PluginCredentialsSheet({
    required this.spec,
    required this.displayName,
    this.localPlugin,
  });

  final PluginCredentialSpec spec;
  final String displayName;
  final AgyPluginItem? localPlugin;

  @override
  ConsumerState<_PluginCredentialsSheet> createState() =>
      _PluginCredentialsSheetState();
}

class _PluginCredentialsSheetState
    extends ConsumerState<_PluginCredentialsSheet> {
  final _controllers = <String, TextEditingController>{};
  final _obscured = <String, bool>{};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    for (final v in widget.spec.variables) {
      final initial = widget.spec.savedValues[v.name] ?? v.defaultValue;
      _controllers[v.name] = TextEditingController(text: initial);
      _obscured[v.name] = v.secret;
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    for (final v in widget.spec.variables) {
      final val = _controllers[v.name]?.text.trim() ?? '';
      if (v.required && val.isEmpty) {
        showBriefNotice(context, '请填写必填项：${v.label}');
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
            pluginId: widget.spec.pluginId,
            pluginDir: widget.spec.pluginDir,
            values: values,
            localPlugin: widget.localPlugin,
          );
      if (!mounted) return;
      showBriefNotice(context, res.message);
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeader('凭据配置 · ${widget.displayName}'),
              if (!widget.spec.hasAnyAuth) ...[
                _MarketplaceNoticeBanner(
                  icon: AppIcons.verified,
                  tint: dsh.success,
                  title: '无需额外凭据',
                  body:
                      '该插件未在 mcp_config.json 或 auth.json 中声明需要手动填写的密钥或 OAuth 参数，启用后即可直接使用。',
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('知道了'),
                ),
              ] else ...[
                if (widget.spec.hasVariables) ...[
                  Text(
                    '填写下方变量后将自动写入 ~/.gemini/config/config.json 并生成命名空间 MCP 覆盖配置，无需手动切终端编辑 JSON。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final v in widget.spec.variables) ...[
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
                          _TinyTag(label: '必填', color: dsh.warning)
                        else
                          _TinyTag(label: '可选', color: dsh.textTertiary),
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
                            : '输入 ${v.label}',
                        suffixIcon: v.secret
                            ? IconButton(
                                icon: Icon(
                                  (_obscured[v.name] ?? true)
                                      ? AppIcons.showSecret
                                      : AppIcons.hideSecret,
                                  size: 18,
                                ),
                                onPressed: () => setState(() {
                                  _obscured[v.name] = !(_obscured[v.name] ?? true);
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
                          label: const Text('获取此密钥 / 查看说明'),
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
                    label: Text(_saving ? '正在保存…' : '保存凭据并启用插件'),
                  ),
                ],
                if (widget.spec.hasOAuth) ...[
                  if (widget.spec.hasVariables) const SizedBox(height: 16),
                  _MarketplaceNoticeBanner(
                    icon: AppIcons.link,
                    tint: scheme.primary,
                    title:
                        '包含 OAuth 2.0 远程 MCP（${widget.spec.oauthServers.map((s) => s.serverKey).join(', ')}）',
                    body:
                        '首次连接需在内置终端运行 agy，输入 /mcp 选择对应服务器 → Authenticate，在系统浏览器完成授权后将授权码粘贴回终端即可。',
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(const ClipboardData(text: '/mcp'));
                      Navigator.of(context).pop();
                      showBriefNotice(context, '已复制 /mcp，正在打开终端');
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TerminalScreen(),
                        ),
                      );
                    },
                    icon: const Icon(AppIcons.command, size: 16),
                    label: const Text('复制 /mcp 并打开内置终端'),
                  ),
                ],
              ],
            ],
          ),
        ),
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

  @override
  void dispose() {
    _targetCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final target = normalizePluginInstallTarget(_targetCtrl.text);
    if (target.isEmpty) {
      showBriefNotice(context, '请输入 GitHub 链接、商店插件 ID 或本地目录路径');
      return;
    }
    setState(() => _installing = true);
    try {
      final res = await ref
          .read(pluginMarketplaceProvider.notifier)
          .installPlugin(target);
      if (!mounted) return;
      showBriefNotice(context, res.message);
      if (res.ok) {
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
      }
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListPageCard(
      title: '从 GitHub 链接 / 商店 ID / 本地目录一键安装',
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '支持直接粘贴 GitHub 仓库地址（如 https://github.com/owner/repo）、官方商店 ID（如 stripe@antigravity-plugins-partners）、完整 agy plugin install 命令或本地插件目录。',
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
                decoration: const InputDecoration(
                  hintText: 'https://github.com/<owner>/<repo> 或 name@marketplace',
                  prefixIcon: Icon(AppIcons.link, size: 18),
                ),
                onSubmitted: (_) => unawaited(_submit()),
              ),
              const SizedBox(height: 10),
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
                label: Text(_installing ? '正在调用 agy plugin install…' : '立即安装插件'),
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
