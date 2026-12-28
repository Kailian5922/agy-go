import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_strings.dart';
import '../../state/agy_config_state.dart';
import '../../state/plugin_preflight.dart';
import '../../state/runtime_state.dart';
import '../../state/settings_state.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../terminal/terminal_screen.dart';
import '../theme/theme.dart';

/// Opens the one-tap Plugin Runtime Dependencies installer sheet for Appine
/// Debian 13 and PRoot Ubuntu (installing `curl`, `git`, `jq`, `python3`,
/// `nodejs`/`npm`, or any plugin-specific missing apt tools with live logs).
Future<bool> showPluginRuntimeDepsSheet(
  BuildContext context,
  WidgetRef ref, {
  List<String> highlightTools = const [],
}) async {
  unawaited(ref.read(runtimeToolchainProvider.notifier).refresh());
  final changed = await showAppSheet<bool>(
    context,
    isScrollControlled: true,
    builder: (_) => _PluginRuntimeDepsSheet(highlightTools: highlightTools),
  );
  return changed == true;
}

class _PluginRuntimeDepsSheet extends ConsumerStatefulWidget {
  const _PluginRuntimeDepsSheet({this.highlightTools = const []});

  final List<String> highlightTools;

  @override
  ConsumerState<_PluginRuntimeDepsSheet> createState() =>
      _PluginRuntimeDepsSheetState();
}

class _RuntimeToolItem {
  const _RuntimeToolItem({
    required this.tool,
    required this.label,
    required this.desc,
    required this.descEn,
    this.badgeHint = '',
    this.badgeHintEn = '',
  });

  final String tool;
  final String label;
  final String desc;
  final String descEn;
  final String badgeHint;
  final String badgeHintEn;
}

class _PluginRuntimeDepsSheetState
    extends ConsumerState<_PluginRuntimeDepsSheet> {
  static const _coreTools = <_RuntimeToolItem>[
    _RuntimeToolItem(
      tool: 'curl',
      label: 'curl',
      desc: '网络下载与 HTTP 脚本',
      descEn: 'Network downloads & HTTP scripts',
    ),
    _RuntimeToolItem(
      tool: 'git',
      label: 'git',
      desc: 'Git 仓库与克隆工具',
      descEn: 'Git repositories & clone tool',
    ),
    _RuntimeToolItem(
      tool: 'jq',
      label: 'jq',
      desc: 'JSON 命令行解析',
      descEn: 'JSON CLI parser',
    ),
    _RuntimeToolItem(
      tool: 'python3',
      label: 'python3',
      desc: 'Python 插件脚本运行环境',
      descEn: 'Python plugin script runtime',
    ),
    _RuntimeToolItem(
      tool: 'node',
      label: 'node',
      desc: 'Node.js / npm（stdio MCP 插件）',
      descEn: 'Node.js / npm (stdio MCP plugins)',
    ),
  ];

  static const _optionalTools = <_RuntimeToolItem>[
    _RuntimeToolItem(
      tool: 'pip3',
      label: 'pip3',
      desc: 'Python 包管理与 venv 虚拟环境',
      descEn: 'Python packages & venv',
      badgeHint: 'Python',
    ),
    _RuntimeToolItem(
      tool: 'uv',
      label: 'uv / uvx',
      desc: '高速 Python 与 uvx stdio MCP 运行器',
      descEn: 'Fast Python & uvx stdio MCP runner',
      badgeHint: 'MCP',
    ),
    _RuntimeToolItem(
      tool: 'rg',
      label: 'rg',
      desc: 'ripgrep 超高速代码全文检索',
      descEn: 'ripgrep fast full-text code search',
      badgeHint: '轻量',
      badgeHintEn: 'Light',
    ),
    _RuntimeToolItem(
      tool: 'sqlite3',
      label: 'sqlite3',
      desc: 'SQLite 轻量数据库命令行工具',
      descEn: 'SQLite lightweight DB CLI',
      badgeHint: '轻量',
      badgeHintEn: 'Light',
    ),
    _RuntimeToolItem(
      tool: 'ffmpeg',
      label: 'ffmpeg',
      desc: '音视频转码与媒体处理工具链',
      descEn: 'Audio/video transcoding & media tools',
      badgeHint: '媒体',
      badgeHintEn: 'Media',
    ),
    _RuntimeToolItem(
      tool: 'gcc',
      label: 'gcc / cmake',
      desc: 'C/C++ 编译套件（build-essential / cmake）',
      descEn: 'C/C++ toolchain (build-essential / cmake)',
      badgeHint: '编译',
      badgeHintEn: 'Build',
    ),
    _RuntimeToolItem(
      tool: 'go',
      label: 'go',
      desc: 'Go 语言编译器与工具链',
      descEn: 'Go compiler & toolchain',
      badgeHint: '编译',
      badgeHintEn: 'Build',
    ),
    _RuntimeToolItem(
      tool: 'gh',
      label: 'gh',
      desc: 'GitHub CLI（可选；内置 GitHub 插件不强制依赖）',
      descEn: 'GitHub CLI (optional; built-in GitHub plugin does not require it)',
      badgeHint: '可选',
      badgeHintEn: 'Optional',
    ),
  ];

  bool _installing = false;
  bool _cancelling = false;
  bool _installedAny = false;
  int? _lastExitCode;
  String _installingLabel = '';
  Set<String> _installingTools = const {};
  DateTime? _installStartedAt;
  Timer? _elapsedTimer;
  RuntimeToolInstallCancelToken? _cancelToken;
  final _logs = <String>[];
  final _logScroll = ScrollController();

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _cancelToken?.cancel();
    _logScroll.dispose();
    super.dispose();
  }

  String _formatElapsed() {
    final started = _installStartedAt;
    if (started == null) return '0s';
    final secs = DateTime.now().difference(started).inSeconds.clamp(0, 3599);
    if (secs < 60) return '${secs}s';
    final m = secs ~/ 60;
    final s = secs % 60;
    return '${m}m${s.toString().padLeft(2, '0')}s';
  }

  void _stopInstall() {
    if (!_installing || _cancelling) return;
    setState(() {
      _cancelling = true;
      _logs.add(context.tr('正在发送停止信号，终止安装进程…', 'Sending stop signal, terminating installer…'));
    });
    _cancelToken?.cancel();
  }

  Future<void> _installTools(List<String> tools, {String? label}) async {
    if (_installing) return;
    final token = RuntimeToolInstallCancelToken();
    _elapsedTimer?.cancel();
    setState(() {
      _installing = true;
      _cancelling = false;
      _lastExitCode = null;
      _installingLabel = label ?? tools.join(' / ');
      _installingTools = tools.map((e) => e.trim().toLowerCase()).toSet();
      _installStartedAt = DateTime.now();
      _cancelToken = token;
      _logs.clear();
    });
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _installing) setState(() {});
    });
    final runtime = ref.read(localRuntimeProvider).status;
    try {
      final code = await installRuntimeToolsInContainer(
        runtime: runtime,
        tools: tools,
        cancelToken: token,
        onLog: (line) {
          if (!mounted) return;
          setState(() {
            _logs.add(line);
            if (_logs.length > 160) {
              _logs.removeRange(0, _logs.length - 160);
            }
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_logScroll.hasClients) {
              _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
            }
          });
        },
      );
      if (!mounted) return;
      setState(() => _lastExitCode = code);
      await ref.read(runtimeToolchainProvider.notifier).refresh();
      await ref.read(agyConfigProvider.notifier).refresh();
      if (!mounted) return;
      if (code == kRuntimeToolInstallCancelledExitCode) {
        showBriefNotice(context, context.tr('已停止安装 $_installingLabel', 'Stopped installing $_installingLabel'));
      } else if (code == 0) {
        _installedAny = true;
        showBriefNotice(context, context.tr('$_installingLabel 安装完成，已刷新运行库状态', '$_installingLabel installed, status refreshed'));
      } else {
        showBriefNotice(context, context.tr('安装退出码 $code，可查看下方日志或点击「在终端安装」', 'Exit code $code. Check logs below or install in terminal'));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lastExitCode = -1;
        _logs.add(context.tr('安装失败：$e', 'Install failed: $e'));
      });
      showBriefNotice(context, context.tr('安装失败：$e', 'Install failed: $e'));
    } finally {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
      _cancelToken = null;
      if (mounted) {
        setState(() {
          _installing = false;
          _cancelling = false;
          _installingTools = const {};
        });
      }
    }
  }

  void _openInTerminal(List<String> tools) {
    final cmd = buildRuntimeToolsInstallCommand(tools);
    Navigator.of(context).pop(_installedAny);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TerminalScreen(initialCommand: cmd),
      ),
    );
  }

  Widget _buildToolRow({
    required BuildContext context,
    required _RuntimeToolItem item,
    required RuntimeToolchainStatus toolchain,
    required Set<String> highlightSet,
    required bool canInstall,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final installed = toolchain.has(item.tool);
    final highlighted = highlightSet.contains(item.tool);
    final isThisInstalling =
        _installing && _installingTools.contains(item.tool);
    final statusColor = installed
        ? dsh.success
        : (highlighted ? dsh.warning : dsh.textTertiary);

    return Row(
      children: [
        Icon(
          installed
              ? AppIcons.verified
              : (highlighted ? AppIcons.warning : AppIcons.command),
          size: 16,
          color: isThisInstalling ? scheme.primary : statusColor,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (item.badgeHint.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(
                          alpha: 0.75,
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        item.badgeHintEn.isNotEmpty
                            ? context.tr(item.badgeHint, item.badgeHintEn)
                            : item.badgeHint,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 1),
              Text(
                context.tr(item.desc, item.descEn),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (isThisInstalling)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  context.tr('安装中', 'Installing'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          )
        else if (toolchain.probing && !toolchain.probed)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              context.tr('检测中', 'Checking'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: statusColor,
                fontWeight: FontWeight.w600,
                fontSize: 10.5,
              ),
            ),
          )
        else if (installed)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: dsh.success.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              context.tr('已安装', 'Installed'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: dsh.success,
                fontWeight: FontWeight.w600,
                fontSize: 10.5,
              ),
            ),
          )
        else if (canInstall)
          FilledButton.tonal(
            key: ValueKey('runtime-deps-install-tool-${item.tool}'),
            onPressed: _installing
                ? null
                : () => unawaited(
                    _installTools([item.tool], label: item.label),
                  ),
            style: FilledButton.styleFrom(
              minimumSize: const Size(52, 28),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              visualDensity: VisualDensity.compact,
              backgroundColor: highlighted
                  ? dsh.warning.withValues(alpha: 0.18)
                  : null,
              foregroundColor: highlighted ? dsh.warning : null,
            ),
            child: Text(
              highlighted
                  ? context.tr('当前缺少', 'Missing')
                  : context.tr('安装', 'Install'),
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              highlighted
                  ? context.tr('当前缺少', 'Missing')
                  : context.tr('未安装', 'Not installed'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: statusColor,
                fontWeight: FontWeight.w600,
                fontSize: 10.5,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildToolListCard({
    required BuildContext context,
    required List<_RuntimeToolItem> items,
    required RuntimeToolchainStatus toolchain,
    required Set<String> highlightSet,
    required bool canInstall,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(
                height: 14,
                color: scheme.outlineVariant.withValues(alpha: 0.35),
              ),
            _buildToolRow(
              context: context,
              item: items[i],
              toolchain: toolchain,
              highlightSet: highlightSet,
              canInstall: canInstall,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final toolchain = ref.watch(runtimeToolchainProvider);
    final runtime = ref.watch(localRuntimeProvider).status;
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final isLinux =
        runtime.executionMode == 'appine' || runtime.executionMode == 'proot';
    final containerReady =
        (runtime.executionMode == 'appine' && runtime.appineInstalled) ||
        (runtime.executionMode == 'proot' && runtime.prootInstalled);
    final canInstall = isLinux && containerReady;

    final highlightSet = widget.highlightTools
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final missingHighlighted = highlightSet
        .where((t) => !toolchain.has(t) && hasAutoInstallableTool([t]))
        .toList()
      ..sort();

    final optionalInstalledCount = _optionalTools
        .where((item) => toolchain.has(item.tool))
        .length;

    return PopScope(
      canPop: !_installing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_installing) {
          Navigator.of(context).pop(_installedAny);
        }
      },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SheetHeader(context.tr('插件基础运行库', 'Plugin Runtime Libraries')),
                  ),
                  IconButton(
                    tooltip: context.tr('重新检测', 'Re-check'),
                    onPressed: _installing
                        ? null
                        : () => unawaited(
                            ref
                                .read(runtimeToolchainProvider.notifier)
                                .refresh(),
                          ),
                    icon: const Icon(AppIcons.refresh, size: 18),
                  ),
                ],
              ),
              Text(
                isLinux
                    ? context.tr(
                        context.tr('Appine Debian 13 与 PRoot 容器默认保持极简体积。核心 5 项可一键装齐；下方扩展运行库按需单项点击安装即可，避免白占空间。', 'Appine Debian 13 and PRoot start minimal. Install all 5 core tools in one tap, or pick optional runtimes below.'),
                        'Appine Debian 13 and PRoot stay minimal by default. Install all 5 core tools in one tap, or add optional runtimes below as needed.',
                      )
                    : context.tr(
                        context.tr('当前处于原生 Android Bionic 模式，仅包含基础 POSIX 命令；切换为 Appine Debian 13 即可一键安装完整插件运行库。', 'Native Android Bionic includes basic POSIX tools only. Switch to Appine Debian 13 for full plugin runtimes.'),
                        'Running in native Android Bionic mode (basic POSIX commands only). Switch to Appine Debian 13 to install full plugin runtimes.',
                      ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),

              // Section 1: Core bundle (all 5 included in full one-tap install)
              Row(
                children: [
                  Text(
                    context.tr('核心插件运行库（一键全齐）', 'Core Runtimes (One-Tap Bundle)'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${toolchain.installedCoreCount}/5',
                    style: AppType.mono(
                      size: 11,
                      color: toolchain.hasFullBundle
                          ? dsh.success
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _buildToolListCard(
                context: context,
                items: _coreTools,
                toolchain: toolchain,
                highlightSet: highlightSet,
                canInstall: canInstall,
              ),
              const SizedBox(height: 12),

              if (!isLinux) ...[
                FilledButton.icon(
                  key: const ValueKey('runtime-deps-switch-appine'),
                  onPressed: () {
                    Navigator.of(context).pop(false);
                    unawaited(
                      ref
                          .read(localRuntimeProvider.notifier)
                          .switchRuntimeMode(
                            LocalRuntimeMode.appine,
                            autoInstall: !runtime.appineInstalled,
                            autoStartIfInstalled: true,
                          ),
                    );
                    showBriefNotice(
                      context,
                      context.tr('正在切换至 Appine Debian 13 运行模式…', 'Switching to Appine Debian 13 mode…'),
                    );
                  },
                  icon: const Icon(AppIcons.engine, size: 16),
                  label: Text(context.tr('切换至 Appine Debian 13', 'Switch to Appine Debian 13')),
                ),
              ] else if (!containerReady) ...[
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(AppIcons.info, size: 16),
                  label: Text(context.tr('请先在「引擎」页完成容器安装', 'Install the container in Engine first')),
                ),
              ] else ...[
                if (missingHighlighted.isNotEmpty) ...[
                  FilledButton.icon(
                    key: const ValueKey('runtime-deps-install-missing'),
                    onPressed: _installing
                        ? null
                        : () => unawaited(
                            _installTools(
                              missingHighlighted,
                              label: missingHighlighted.join(' / '),
                            ),
                          ),
                    icon: _installing
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(AppIcons.download, size: 16),
                    label: Text(
                      _installing
                          ? context.tr('正在安装 $_installingLabel…', 'Installing $_installingLabel…')
                          : context.tr(
                              context.tr(
                                '一键安装当前缺失依赖（${missingHighlighted.join(' / ')}）',
                                'Install missing tools (${missingHighlighted.join(' / ')})',
                              ),
                              'Install missing (${missingHighlighted.join(' / ')})',
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.tonalIcon(
                  key: const ValueKey('runtime-deps-install-basic'),
                  onPressed: _installing
                      ? null
                      : () => unawaited(
                          _installTools(
                            kBasicPluginRuntimeTools,
                            label: context.tr('基础运行库', 'Basic runtimes'),
                          ),
                        ),
                  icon: const Icon(AppIcons.download, size: 16),
                  label: Text(
                    toolchain.hasBasicBundle
                        ? context.tr(
                            context.tr('基础运行库已齐备（curl / git / jq / python3）', 'Base runtime ready (curl / git / jq / python3)'),
                            'Basic runtimes ready (curl / git / jq / python3)',
                          )
                        : context.tr(
                            context.tr('一键安装基础运行库（curl / git / jq / python3）', 'Install Base Runtime (curl / git / jq / python3)'),
                            'Install basic runtimes (curl / git / jq / python3)',
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('runtime-deps-install-full'),
                  onPressed: _installing
                      ? null
                      : () => unawaited(
                          _installTools(
                            kFullPluginRuntimeTools,
                            label: context.tr('完整核心运行库', 'Full core runtimes'),
                          ),
                        ),
                  icon: const Icon(AppIcons.plugin, size: 16),
                  label: Text(
                    toolchain.hasFullBundle
                        ? context.tr(
                            context.tr('核心运行库已齐备（5/5 含 Node.js / npm）', 'Core runtime ready (5/5 incl. Node.js / npm)'),
                            'Core runtimes ready (5/5 incl. Node.js / npm)',
                          )
                        : context.tr(
                            context.tr('一键安装完整核心运行库（5/5 含 Node.js / npm）', 'Install Full Core Runtime (5/5 incl. Node.js / npm)'),
                            'Install full core runtimes (5/5 incl. Node.js / npm)',
                          ),
                  ),
                ),
              ],

              // Live install progress + stop button + log console
              if (_installing || _logs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.55,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: (_installing ? scheme.primary : scheme.outlineVariant)
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          if (_installing) ...[
                            SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: _cancelling
                                    ? scheme.error
                                    : scheme.primary,
                              ),
                            ),
                            const SizedBox(width: 7),
                          ],
                          Expanded(
                            child: Text(
                              _installing
                                  ? (_cancelling
                                        ? context.tr('正在停止安装 $_installingLabel…', 'Stopping $_installingLabel…')
                                        : context.tr('正在安装 $_installingLabel · ${_formatElapsed()}', 'Installing $_installingLabel · ${_formatElapsed()}'))
                                  : (_lastExitCode == 0
                                        ? context.tr('安装完成 (exit 0)', 'Install complete (exit 0)')
                                        : (_lastExitCode ==
                                                  kRuntimeToolInstallCancelledExitCode
                                              ? context.tr('已手动停止安装', 'Install stopped manually')
                                              : context.tr('输出日志 (exit ${_lastExitCode ?? '?'})', 'Output log (exit ${_lastExitCode ?? '?'})'))),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: _installing
                                        ? (_cancelling
                                              ? scheme.error
                                              : scheme.primary)
                                        : (_lastExitCode == 0
                                              ? dsh.success
                                              : (_lastExitCode ==
                                                        kRuntimeToolInstallCancelledExitCode
                                                    ? dsh.warning
                                                    : scheme.error)),
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                          if (_installing)
                            OutlinedButton.icon(
                              key: const ValueKey('runtime-deps-stop-install'),
                              onPressed: _cancelling ? null : _stopInstall,
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                minimumSize: const Size(64, 28),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                foregroundColor: scheme.error,
                                side: BorderSide(
                                  color: scheme.error.withValues(alpha: 0.45),
                                ),
                              ),
                              icon: Icon(
                                AppIcons.stop,
                                size: 13,
                                color: scheme.error,
                              ),
                              label: Text(
                                _cancelling
                                    ? context.tr('停止中', 'Stopping')
                                    : context.tr('停止安装', 'Stop'),
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
                      if (_installing) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            minHeight: 3.5,
                            color: _cancelling ? scheme.error : scheme.primary,
                          ),
                        ),
                      ],
                      if (_logs.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 140,
                          child: ListView.builder(
                            controller: _logScroll,
                            itemCount: _logs.length,
                            itemBuilder: (_, i) => Text(
                              _logs[i],
                              style: const TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontSize: 11,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],

              // Section 2: On-demand optional toolchains (user installs individually)
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    context.tr('按需扩展运行库（点击单项安装）', 'Optional Runtimes (Tap to Install)'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    context.tr(
                      context.tr('已装 $optionalInstalledCount/${_optionalTools.length}', '$optionalInstalledCount/${_optionalTools.length} installed'),
                      'Installed $optionalInstalledCount/${_optionalTools.length}',
                    ),
                    style: AppType.mono(
                      size: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                context.tr(
                  context.tr('日常对话与大多数插件无需全部安装；用到 Python pip / uvx MCP / 代码检索 / 音视频处理 / 编译环境时再点对应项安装即可。', 'Most plugins do not need all optional tools; install only what you use.'),
                  'Most chats and plugins do not need all of these; install items individually when you need pip, uvx MCP, code search, media, or compilers.',
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 8),
              _buildToolListCard(
                context: context,
                items: _optionalTools,
                toolchain: toolchain,
                highlightSet: highlightSet,
                canInstall: canInstall,
              ),

              if (canInstall) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  key: const ValueKey('runtime-deps-open-terminal'),
                  onPressed: _installing
                      ? null
                      : () => _openInTerminal(
                          missingHighlighted.isNotEmpty
                              ? missingHighlighted
                              : kFullPluginRuntimeTools,
                        ),
                  icon: const Icon(AppIcons.terminal, size: 15),
                  label: Text(context.tr('改为在内置终端交互安装', 'Install interactively in terminal')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
