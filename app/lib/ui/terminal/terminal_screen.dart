// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import '../../l10n/app_strings.dart';
import '../../state/connection_state.dart';
import '../../state/runtime_state.dart';
import '../../state/workspaces_state.dart';
import '../common/app_haptics.dart';
import '../common/brief_notice.dart';
import '../common/segmented_pill.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'terminal_ime_host.dart';

enum _TerminalMode { local, ssh }

/// Applies sticky `Ctrl` and/or `Alt` terminal keybar modifiers to typed input.
String applyTerminalModifiers(
  String input, {
  required bool ctrl,
  required bool alt,
}) {
  if (input.isEmpty || (!ctrl && !alt)) return input;
  var out = input;
  if (ctrl && out.length == 1) {
    final code = out.codeUnitAt(0);
    if (code >= 65 && code <= 90) {
      // A-Z -> 0x01..0x1A
      out = String.fromCharCode(code - 64);
    } else if (code >= 97 && code <= 122) {
      // a-z -> 0x01..0x1A
      out = String.fromCharCode(code - 96);
    } else if (out == '[') {
      out = '\x1b';
    } else if (out == '\\') {
      out = '\x1c';
    } else if (out == ']') {
      out = '\x1d';
    } else if (out == '^' || out == '6') {
      out = '\x1e';
    } else if (out == '_' || out == '-') {
      out = '\x1f';
    }
  }
  if (alt) {
    out = '\x1b$out';
  }
  return out;
}

class _TerminalTab {
  _TerminalTab({
    required this.id,
    required this.title,
    required this.mode,
  }) : terminal = Terminal(maxLines: 5000);

  final int id;
  final String title;
  _TerminalMode mode;
  final Terminal terminal;
  final TerminalController controller = TerminalController();
  final FocusNode focusNode = FocusNode();
  final ScrollController scrollController = ScrollController();
  final TerminalImeController imeController = TerminalImeController();
  final NonPtyLineBuffer nonPtyLineBuffer = NonPtyLineBuffer();
  SSHSession? sshShell;
  Process? localShell;
  final List<StreamSubscription<Object?>> subs = [];
  int attachGen = 0;

  Future<void> detach() async {
    attachGen++;
    nonPtyLineBuffer.clear();
    for (final s in subs) {
      unawaited(s.cancel());
    }
    subs.clear();
    sshShell?.close();
    sshShell = null;
    final shell = localShell;
    localShell = null;
    if (shell != null) {
      try {
        shell.stdin.close();
      } catch (_) {}
      // Interactive bash on Appine PTY ignores SIGTERM but exits cleanly on SIGHUP.
      shell.kill(ProcessSignal.sighup);
      shell.kill(ProcessSignal.sigterm);
    }
    terminal.onOutput = null;
    terminal.onResize = null;
  }

  void dispose() {
    unawaited(detach());
    controller.dispose();
    focusNode.dispose();
    scrollController.dispose();
  }
}

/// Embedded multi-tab interactive terminal using xterm:
/// - Supports up to 8 concurrent tabs across Appine Debian / PRoot / Local Shell / SSH PTY
/// - Mobile terminal shortcut toolbar with sticky `Ctrl`/`Alt`, `Esc`, `Tab`, `Ctrl+C`,
///   arrows, common symbols, `复制`, `粘贴`, and quick font-size controls
class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({super.key, this.initialCommand});

  /// Optional shell command executed automatically once the first tab connects.
  final String? initialCommand;

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  static const int _maxTabs = 8;
  static const double _minFontSize = 10;
  static const double _maxFontSize = 20;

  final List<_TerminalTab> _tabs = [];
  int _nextTabId = 1;
  int _activeIndex = 0;
  bool _ctrlActive = false;
  bool _altActive = false;
  double _fontSize = 13;

  _TerminalTab get _activeTab => _tabs[_activeIndex];

  @override
  void initState() {
    super.initState();
    final conn = ref.read(activeConnectionProvider).value;
    final initialMode =
        conn?.sshConnection != null ? _TerminalMode.ssh : _TerminalMode.local;
    _spawnTab(
      mode: initialMode,
      notify: false,
      initialCommand: widget.initialCommand,
    );
  }

  void _spawnTab({
    _TerminalMode? mode,
    bool notify = true,
    String? initialCommand,
  }) {
    if (_tabs.length >= _maxTabs) {
      if (mounted) {
        showBriefNotice(
          context,
          context.tr('最多同时打开 $_maxTabs 个终端标签', 'Max $_maxTabs terminal tabs'),
        );
      }
      return;
    }
    final targetMode = mode ?? _activeTab.mode;
    final id = _nextTabId++;
    final tab = _TerminalTab(
      id: id,
      title: targetMode == _TerminalMode.ssh ? 'SSH $id' : 'Shell $id',
      mode: targetMode,
    );
    _tabs.add(tab);
    _activeIndex = _tabs.length - 1;
    if (notify && mounted) setState(() {});
    unawaited(_attach(tab, targetMode, initialCommand: initialCommand));
  }

  void _closeTab(int index) {
    if (_tabs.length <= 1 || index < 0 || index >= _tabs.length) return;
    final removed = _tabs.removeAt(index);
    removed.dispose();
    if (_activeIndex >= _tabs.length) {
      _activeIndex = _tabs.length - 1;
    } else if (_activeIndex > index) {
      _activeIndex--;
    }
    setState(() {});
  }

  Future<void> _switchMode(_TerminalMode next) async {
    final tab = _activeTab;
    if (tab.mode == next) return;
    setState(() => tab.mode = next);
    await tab.detach();
    tab.terminal.write(
      context.tr('\r\n--- 切换终端会话 ---\r\n', '\r\n--- Switching session ---\r\n'),
    );
    await _attach(tab, next);
  }

  void _scheduleInitialCommand(_TerminalTab tab, int gen, String? command) {
    final trimmed = command?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 280), () {
        if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) return;
        tab.terminal.onOutput?.call('$trimmed\r');
      }),
    );
  }

  void _routeTerminalOutput(_TerminalTab tab, String raw, void Function(String) sink) {
    if (!_ctrlActive && !_altActive) {
      sink(raw);
      return;
    }
    final modified = applyTerminalModifiers(
      raw,
      ctrl: _ctrlActive,
      alt: _altActive,
    );
    if (mounted) {
      setState(() {
        _ctrlActive = false;
        _altActive = false;
      });
    } else {
      _ctrlActive = false;
      _altActive = false;
    }
    sink(modified);
  }

  Future<void> _attach(
    _TerminalTab tab,
    _TerminalMode mode, {
    String? initialCommand,
  }) async {
    final gen = ++tab.attachGen;
    final conn = ref.read(activeConnectionProvider).value;
    if (mode == _TerminalMode.ssh && conn != null && conn.sshConnection != null) {
      tab.terminal.write(
        tr(
          '正在连接 SSH 终端 (${conn.label})...\r\n',
          'Connecting SSH terminal (${conn.label})...\r\n',
        ),
      );
      try {
        final shell = await conn.sshConnection!.openShell();
        if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) {
          shell.close();
          return;
        }
        tab.sshShell = shell;
        tab.subs.add(
          shell.stdout.listen((bytes) {
            tab.terminal.write(utf8.decode(bytes, allowMalformed: true));
          }),
        );
        tab.subs.add(
          shell.stderr.listen((bytes) {
            tab.terminal.write(utf8.decode(bytes, allowMalformed: true));
          }),
        );
        tab.terminal.onOutput = (data) => _routeTerminalOutput(tab, data, (out) {
          try {
            shell.stdin.add(Uint8List.fromList(utf8.encode(out)));
          } catch (_) {}
        });
        tab.terminal.onResize = (w, h, pw, ph) {
          try {
            shell.resizeTerminal(w, h, pw, ph);
          } catch (_) {}
        };
        _scheduleInitialCommand(tab, gen, initialCommand);
        return;
      } catch (e) {
        if (mounted && gen == tab.attachGen) {
          tab.terminal.write(
            tr('SSH 终端启动失败：$e\r\n', 'SSH terminal failed: $e\r\n'),
          );
        }
        return;
      }
    }

    if (mode == _TerminalMode.ssh && mounted && tab.mode != _TerminalMode.local) {
      setState(() => tab.mode = _TerminalMode.local);
    }

    final runtime = ref.read(localRuntimeProvider).status;
    final cwd = ref.read(effectiveWorkingDirProvider);
    final useAppineShell = runtime.executionMode == 'appine' &&
        runtime.appineInstalled &&
        (runtime.appineBinPath?.isNotEmpty ?? false) &&
        (runtime.appineStorePath?.isNotEmpty ?? false);

    if (useAppineShell) {
      final home = runtime.homePath ?? '/data/local/tmp';
      final storeDir = runtime.appineStorePath!;
      final isSafCwd = cwd == '/mnt/saf' || cwd.startsWith('/mnt/saf/');
      final guestCwd = cwd.startsWith(home) ||
              isSafCwd ||
              (runtime.phoneStorageMounted &&
                  (cwd.startsWith('/storage/') || cwd.startsWith('/sdcard')))
          ? cwd
          : '/root/workspace';
      tab.terminal.write(
        tr(
          'Appine Debian 13 终端 · 工作区: $guestCwd\r\n',
          'Appine Debian 13 · cwd: $guestCwd\r\n',
        ),
      );
      tab.terminal.write(
        tr(
          '已启用用户态 Linux 内核（GNU bash / apt 与 Linux 版 agy）。\r\n',
          'User-space Linux kernel ready (GNU bash / apt & Linux agy).\r\n',
        ),
      );
      try {
        try {
          await Directory('$home/.cache/tmp').create(recursive: true);
        } catch (_) {}
        final safBridge =
            await ref.read(localRuntimeProvider.notifier).ensureSafBridge();
        // Wait for first layout pass when possible so TerminalView has measured
        // the real mobile column width before launching the Appine PTY.
        if (tab.terminal.viewWidth == 80 && tab.terminal.viewHeight == 24) {
          await WidgetsBinding.instance.endOfFrame;
        }
        if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) return;
        final ptyRows = tab.terminal.viewHeight.clamp(8, 200);
        final ptyCols = tab.terminal.viewWidth.clamp(20, 300);
        final args = <String>[
          '--tier',
          '1',
          '--pty',
          '--rootfs',
          storeDir,
          '--bind',
          '$home:/root',
          '--bind',
          '$home:$home',
          if (runtime.phoneStorageMounted) ...[
            '--bind',
            '${runtime.phoneStoragePath}:/sdcard',
            '--bind',
            '${runtime.phoneStoragePath}:${runtime.phoneStoragePath}',
          ],
          if (safBridge != null) ...[
            '--saf-bind',
            '127.0.0.1:${safBridge.port}:/mnt/saf',
          ],
          '--workdir',
          guestCwd,
          '--env',
          'HOME=/root',
          '--env',
          'USER=root',
          '--env',
          'TERM=xterm-256color',
          '--env',
          'LANG=C.UTF-8',
          '--env',
          'SHELL=/bin/bash',
          '--env',
          'TMPDIR=/root/.cache/tmp',
          '--env',
          'XDG_CONFIG_HOME=/root/.config',
          '--env',
          'XDG_CACHE_HOME=/root/.cache',
          '--env',
          'XDG_DATA_HOME=/root/.local/share',
          '--env',
          'ANTIGRAVITY_APP_DATA_DIR=/root/.gemini/antigravity-cli',
          '--env',
          'AGY_CLI_DISABLE_AUTO_UPDATE=true',
          '--env',
          'AGY_CLI_FORCE_FILE_TOKEN_STORAGE=true',
          '--env',
          'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/root/.local/bin:/root/.gemini/antigravity-cli/bin:/root/.gemini/antigravity/bin',
          '--env',
          'SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt',
          if (runtime.phoneStorageMounted) ...[
            '--env',
            'AGY_PHONE_STORAGE=/sdcard',
          ],
          if (safBridge != null) ...[
            '--env',
            'AGY_SAF_ROOT=/mnt/saf',
          ],
          '--',
          '/bin/bash',
        ];
        final hostEnv = <String, String>{
          'APPINE_PTY_ROWS': '$ptyRows',
          'APPINE_PTY_COLS': '$ptyCols',
          if (safBridge != null) 'AGY_SAF_BRIDGE_TOKEN': safBridge.token,
        };
        final proc = await Process.start(
          runtime.appineBinPath!,
          args,
          environment: hostEnv,
        );
        if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) {
          proc.kill(ProcessSignal.sighup);
          proc.kill(ProcessSignal.sigterm);
          return;
        }
        tab.localShell = proc;
        tab.subs.add(
          proc.stdout.listen((bytes) {
            tab.terminal.write(utf8.decode(bytes, allowMalformed: true));
          }),
        );
        tab.subs.add(
          proc.stderr.listen((bytes) {
            tab.terminal.write(
              utf8.decode(bytes, allowMalformed: true).replaceAll('\n', '\r\n'),
            );
          }),
        );
        tab.terminal.onOutput = (data) => _routeTerminalOutput(
          tab,
          data,
          (out) {
            try {
              proc.stdin.add(utf8.encode(out));
            } catch (_) {}
          },
        );
        _scheduleInitialCommand(tab, gen, initialCommand);
        unawaited(
          proc.exitCode.then((code) {
            if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) {
              return;
            }
            tab.terminal.write(
              tr(
                '\r\n[会话已结束，退出码 $code · 点击右上角重启]\r\n',
                '\r\n[Session exited with code $code · tap restart above]\r\n',
              ),
            );
          }),
        );
        return;
      } catch (e) {
        if (!mounted || gen != tab.attachGen) return;
        tab.terminal.write(
          tr(
            'Appine 终端启动失败，回退至本机 Shell：$e\r\n',
            'Appine failed, falling back to local shell: $e\r\n',
          ),
        );
      }
    }

    final useProotShell = runtime.executionMode == 'proot' &&
        runtime.prootInstalled &&
        (runtime.prootBinPath?.isNotEmpty ?? false) &&
        (runtime.prootRootfsPath?.isNotEmpty ?? false);

    if (useProotShell) {
      final home = runtime.homePath ?? '/data/local/tmp';
      final rootfs = runtime.prootRootfsPath!;
      final guestCwd = cwd.startsWith(home) ||
              (runtime.phoneStorageMounted &&
                  (cwd.startsWith('/storage/') || cwd.startsWith('/sdcard')))
          ? cwd
          : '/root/workspace';
      tab.terminal.write(
        tr(
          'PRoot Ubuntu 24.04 终端 · 工作区: $guestCwd\r\n',
          'PRoot Ubuntu 24.04 · cwd: $guestCwd\r\n',
        ),
      );
      tab.terminal.write(
        tr(
          '已启用 GNU bash / apt 与 Linux 版 agy。\r\n',
          'GNU bash / apt & Linux agy ready.\r\n',
        ),
      );
      try {
        final l2sDir = '$rootfs/.l2s';
        final prootTmp = '$home/.cache/proot-tmp';
        final guestTmp = '$home/.cache/tmp';
        for (final dir in [l2sDir, prootTmp, guestTmp]) {
          try {
            await Directory(dir).create(recursive: true);
          } catch (_) {}
        }
        final hasBash = await File('$rootfs/bin/bash').exists() ||
            await File('$rootfs/usr/bin/bash').exists();
        final guestShell = hasBash ? '/bin/bash' : '/bin/sh';
        final hasCaBundle =
            await File('$rootfs/etc/ssl/certs/ca-certificates.crt').exists();
        if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) return;
        final args = <String>[
          '--link2symlink',
          '-0',
          '-r',
          rootfs,
          '-w',
          guestCwd,
          '-b',
          '/dev',
          '-b',
          '/proc',
          '-b',
          '/sys',
          '-b',
          '$home:/root',
          '-b',
          '$home:$home',
          if (runtime.phoneStorageMounted) ...[
            '-b',
            '${runtime.phoneStoragePath}:/sdcard',
            '-b',
            '/storage',
          ],
          '/usr/bin/env',
          '-i',
          'HOME=/root',
          'USER=root',
          'TERM=xterm-256color',
          'LANG=C.UTF-8',
          'SHELL=$guestShell',
          'TMPDIR=/root/.cache/tmp',
          'ANTIGRAVITY_APP_DATA_DIR=/root/.gemini/antigravity-cli',
          'AGY_CLI_DISABLE_AUTO_UPDATE=true',
          'AGY_CLI_FORCE_FILE_TOKEN_STORAGE=true',
          'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/root/.local/bin:/root/.gemini/antigravity-cli/bin:/root/.gemini/antigravity/bin',
          if (hasCaBundle)
            'SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt',
          if (runtime.phoneStorageMounted) 'AGY_PHONE_STORAGE=/sdcard',
          guestShell,
        ];
        final hostEnv = <String, String>{
          'PROOT_TMP_DIR': prootTmp,
          'PROOT_L2S_DIR': l2sDir,
          if (runtime.prootLoaderPath != null)
            'PROOT_LOADER': runtime.prootLoaderPath!,
          if (runtime.prootLoader32Path != null)
            'PROOT_LOADER_32': runtime.prootLoader32Path!,
          if (runtime.prootLibPath != null)
            'LD_LIBRARY_PATH': runtime.prootLibPath!,
        };
        final proc = await Process.start(
          runtime.prootBinPath!,
          args,
          environment: hostEnv,
        );
        if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) {
          proc.kill();
          return;
        }
        tab.localShell = proc;
        tab.subs.add(
          proc.stdout.listen((bytes) {
            tab.terminal.write(
              utf8.decode(bytes, allowMalformed: true).replaceAll('\n', '\r\n'),
            );
          }),
        );
        tab.subs.add(
          proc.stderr.listen((bytes) {
            tab.terminal.write(
              utf8.decode(bytes, allowMalformed: true).replaceAll('\n', '\r\n'),
            );
          }),
        );
        tab.terminal.onOutput = (data) => _routeTerminalOutput(
          tab,
          data,
          (out) => _handleNonPtyOutput(tab, proc, out),
        );
        _scheduleInitialCommand(tab, gen, initialCommand);
        return;
      } catch (e) {
        if (!mounted || gen != tab.attachGen) return;
        tab.terminal.write(
          tr(
            'PRoot 终端启动失败，回退至本机 Shell：$e\r\n',
            'PRoot failed, falling back to local shell: $e\r\n',
          ),
        );
      }
    }

    tab.terminal.write(
      tr('本机 Shell · 工作区: $cwd\r\n', 'Local shell · cwd: $cwd\r\n'),
    );
    if (runtime.binPath != null && runtime.binPath!.isNotEmpty) {
      tab.terminal.write(
        tr(
          '已将 agy 加入 PATH，可直接输入 agy --version 等命令。\r\n',
          'agy added to PATH. Try running agy --version.\r\n',
        ),
      );
    }
    try {
      final shellBin = await File('/system/bin/sh').exists()
          ? '/system/bin/sh'
          : '/bin/sh';
      if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) return;
      final sysPath =
          Platform.environment['PATH'] ?? '/system/bin:/system/xbin:/bin';
      final home = runtime.homePath;
      final hasHome = home != null && home.isNotEmpty;
      final tmpDir = hasHome ? '$home/.cache/tmp' : Directory.systemTemp.path;
      if (hasHome) {
        try {
          await Directory(tmpDir).create(recursive: true);
        } catch (_) {}
      }
      final cliPluginBinDir = hasHome ? '$home/.gemini/antigravity-cli/bin' : '';
      final legacyPluginBinDir = hasHome ? '$home/.gemini/antigravity/bin' : '';
      final pathParts = <String>[
        if (runtime.binPath != null && runtime.binPath!.isNotEmpty)
          runtime.binPath!,
        if (cliPluginBinDir.isNotEmpty) cliPluginBinDir,
        if (legacyPluginBinDir.isNotEmpty) legacyPluginBinDir,
        sysPath,
      ];
      final env = <String, String>{
        if (hasHome) ...{
          'HOME': home,
          'XDG_CONFIG_HOME': '$home/.config',
          'XDG_CACHE_HOME': '$home/.cache',
          'XDG_DATA_HOME': '$home/.local/share',
          'ANTIGRAVITY_APP_DATA_DIR': '$home/.gemini/antigravity-cli',
        },
        'SHELL': shellBin,
        'TMPDIR': tmpDir,
        'AGY_CLI_DISABLE_AUTO_UPDATE': 'true',
        'AGY_CLI_FORCE_FILE_TOKEN_STORAGE': 'true',
        if (runtime.phoneStorageMounted)
          'AGY_PHONE_STORAGE': runtime.phoneStoragePath,
        'PATH': pathParts.join(':'),
        'TERM': 'xterm-256color',
      };
      final cwdExists = await Directory(cwd).exists();
      if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) return;
      final proc = await Process.start(
        shellBin,
        const [],
        workingDirectory: cwdExists ? cwd : null,
        environment: env,
      );
      if (!mounted || gen != tab.attachGen || !_tabs.contains(tab)) {
        proc.kill();
        return;
      }
      tab.localShell = proc;
      tab.subs.add(
        proc.stdout.listen((bytes) {
          tab.terminal.write(
            utf8.decode(bytes, allowMalformed: true).replaceAll('\n', '\r\n'),
          );
        }),
      );
      tab.subs.add(
        proc.stderr.listen((bytes) {
          tab.terminal.write(
            utf8.decode(bytes, allowMalformed: true).replaceAll('\n', '\r\n'),
          );
        }),
      );
      tab.terminal.onOutput = (data) => _routeTerminalOutput(
        tab,
        data,
        (out) => _handleNonPtyOutput(tab, proc, out),
      );
      _scheduleInitialCommand(tab, gen, initialCommand);
    } catch (e) {
      if (mounted && gen == tab.attachGen) {
        tab.terminal.write(
          tr('无法启动本机 Shell：$e\r\n', 'Cannot start local shell: $e\r\n'),
        );
      }
    }
  }

  void _handleNonPtyOutput(_TerminalTab tab, Process proc, String data) {
    tab.nonPtyLineBuffer.handleInput(
      data,
      writeStdin: (chunk) {
        try {
          proc.stdin.add(utf8.encode(chunk));
        } catch (_) {}
      },
      writeEcho: tab.terminal.write,
      onSigInt: () => proc.kill(ProcessSignal.sigint),
      onEof: () {
        try {
          proc.stdin.close();
        } catch (_) {}
      },
    );
  }

  void _sendRaw(String seq) {
    AppHaptics.tick();
    if (seq == '\x03' || seq == '\x1b') {
      _activeTab.imeController.discardComposing();
    } else {
      _activeTab.imeController.commitComposing();
    }
    if (seq == '\r') {
      _activeTab.terminal.keyInput(TerminalKey.enter);
      return;
    }
    _activeTab.terminal.onOutput?.call(seq);
  }

  Future<void> _copySelection() async {
    final tab = _activeTab;
    final selection = tab.controller.selection;
    String text = '';
    if (selection != null) {
      text = tab.terminal.buffer.getText(selection).trim();
    }
    if (text.isEmpty) {
      // Fallback: copy last up to 30 non-empty lines from terminal buffer.
      final lines = <String>[];
      final total = tab.terminal.buffer.lines.length;
      final start = math.max(0, total - 30);
      for (var i = start; i < total; i++) {
        final line = tab.terminal.buffer.lines[i].getText().trimRight();
        if (line.isNotEmpty) lines.add(line);
      }
      text = lines.join('\n').trim();
    }
    if (text.isEmpty) {
      if (mounted) showBriefNotice(context, context.tr('终端暂无可复制内容', 'Nothing to copy'));
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showBriefNotice(
        context,
        selection != null
            ? context.tr('已复制选中内容', 'Selection copied')
            : context.tr('已复制最近终端输出', 'Recent output copied'),
      );
    }
  }

  Future<void> _pasteClipboard() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text;
    if (text == null || text.isEmpty) {
      if (mounted) showBriefNotice(context, context.tr('剪贴板为空', 'Clipboard is empty'));
      return;
    }
    AppHaptics.tick();
    _activeTab.imeController.commitComposing();
    _activeTab.terminal.paste(text);
  }

  void _adjustFontSize(double delta) {
    setState(() {
      _fontSize = (_fontSize + delta).clamp(_minFontSize, _maxFontSize);
    });
  }

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.dispose();
    }
    _tabs.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasSsh = ref.watch(
      activeConnectionProvider.select((c) => c.value?.sshConnection != null),
    );
    final top = math.max(MediaQuery.paddingOf(context).top, 8.0);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bottomInset = keyboard > 0 ? keyboard : bottom;
    final scheme = Theme.of(context).colorScheme;
    final activeTab = _activeTab;

    const shortcuts = <(String, String)>[
      ('↵', '\r'),
      ('Esc', '\x1b'),
      ('Tab', '\t'),
      ('Ctrl+C', '\x03'),
      ('↑', '\x1b[A'),
      ('↓', '\x1b[B'),
      ('←', '\x1b[D'),
      ('→', '\x1b[C'),
      ('|', '|'),
      ('/', '/'),
      ('~', '~'),
      ('-', '-'),
    ];

    return AppBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  top + 96,
                  12,
                  bottomInset + 54,
                ),
                child: ClipRRect(
                  borderRadius: AppShape.radiusLg,
                  child: IndexedStack(
                    index: _activeIndex,
                    children: [
                      for (final tab in _tabs)
                        TerminalImeView(
                          key: ValueKey('term-tab-ime-${tab.id}'),
                          terminalViewKey: ValueKey('term-tab-view-${tab.id}'),
                          terminal: tab.terminal,
                          controller: tab.controller,
                          focusNode: tab.focusNode,
                          scrollController: tab.scrollController,
                          imeController: tab.imeController,
                          active: identical(tab, activeTab),
                          autofocus: identical(tab, activeTab),
                          padding: const EdgeInsets.all(10),
                          textStyle: TerminalStyle(fontSize: _fontSize),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // Floating mobile shortcut key bar with sticky Ctrl / Alt + Copy / Paste
            Positioned(
              left: 12,
              right: 12,
              bottom: bottomInset + 8,
              height: 40,
              child: GlassSurface(
                tier: GlassTier.chrome,
                borderRadius: AppShape.radiusMd,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _TermKeyChip(
                        key: const ValueKey('term-key-keyboard'),
                        label: '⌨',
                        active: keyboard > 0,
                        onTap: () {
                          AppHaptics.tick();
                          _activeTab.imeController.toggleKeyboard(context);
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _TermKeyChip(
                        key: const ValueKey('term-key-ctrl'),
                        label: 'Ctrl',
                        active: _ctrlActive,
                        onTap: () {
                          AppHaptics.tick();
                          setState(() => _ctrlActive = !_ctrlActive);
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _TermKeyChip(
                        key: const ValueKey('term-key-alt'),
                        label: 'Alt',
                        active: _altActive,
                        onTap: () {
                          AppHaptics.tick();
                          setState(() => _altActive = !_altActive);
                        },
                      ),
                    ),
                    for (final (label, seq) in shortcuts)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: _TermKeyChip(
                          key: label == '↵'
                              ? const ValueKey('term-key-enter')
                              : null,
                          label: label,
                          danger: label == 'Ctrl+C',
                          onTap: () => _sendRaw(seq),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _TermKeyChip(
                        key: const ValueKey('term-key-copy'),
                        label: context.tr('复制', 'Copy'),
                        onTap: () => unawaited(_copySelection()),
                      ),
                    ),
                    _TermKeyChip(
                      key: const ValueKey('term-key-paste'),
                      label: context.tr('粘贴', 'Paste'),
                      onTap: () => unawaited(_pasteClipboard()),
                    ),
                  ],
                ),
              ),
            ),
            // Floating glass top toolbar + multi-tab strip
            Positioned(
              left: 12,
              right: 12,
              top: top,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 52,
                    child: BackdropGroup(
                      child: Row(
                        children: [
                          GlassIconButton(
                            icon: AppIcons.back,
                            tooltip: context.tr('返回', 'Back'),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Center(
                              child: hasSsh
                                  ? SizedBox(
                                      width: 200,
                                      child: SegmentedPill<_TerminalMode>(
                                        selected: activeTab.mode,
                                        onChanged: (m) =>
                                            unawaited(_switchMode(m)),
                                        segments: [
                                          PillSegment(
                                            _TerminalMode.local,
                                            context.tr('本机 Shell', 'Local'),
                                          ),
                                          PillSegment(
                                            _TerminalMode.ssh,
                                            context.tr('SSH 终端', 'SSH'),
                                          ),
                                        ],
                                      ),
                                    )
                                  : Text(
                                      context.tr(
                                        '终端（${_tabs.length}）',
                                        'Terminal (${_tabs.length})',
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(color: scheme.onSurface),
                                    ),
                            ),
                          ),
                          _TermKeyChip(
                            label: 'A−',
                            onTap: () => _adjustFontSize(-1),
                          ),
                          const SizedBox(width: 4),
                          _TermKeyChip(
                            label: 'A+',
                            onTap: () => _adjustFontSize(1),
                          ),
                          const SizedBox(width: 6),
                          GlassIconButton(
                            icon: AppIcons.restart,
                            tooltip: context.tr('重启当前标签终端', 'Restart tab'),
                            onPressed: () async {
                              final tab = _activeTab;
                              await tab.detach();
                              tab.terminal.write(
                                tr(
                                  '\r\n--- 已重启终端 ---\r\n',
                                  '\r\n--- Terminal restarted ---\r\n',
                                ),
                              );
                              await _attach(tab, tab.mode);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 34,
                    child: Row(
                      children: [
                        Expanded(
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _tabs.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 6),
                            itemBuilder: (context, index) {
                              final tab = _tabs[index];
                              final selected = index == _activeIndex;
                              return _TermTabPill(
                                key: ValueKey('term-tab-${tab.id}'),
                                label: tab.title,
                                selected: selected,
                                canClose: _tabs.length > 1,
                                onTap: () =>
                                    setState(() => _activeIndex = index),
                                onClose: () => _closeTab(index),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 6),
                        Material(
                          color: scheme.primaryContainer.withValues(alpha: 0.72),
                          shape: Squircle.border(10),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('term-add-tab'),
                            onTap: () => _spawnTab(),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    AppIcons.add,
                                    size: 16,
                                    color: scheme.onPrimaryContainer,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    context.tr('新标签', 'New'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: scheme.onPrimaryContainer,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ],
                              ),
                            ),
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
      ),
    );
  }
}

class _TermTabPill extends StatelessWidget {
  const _TermTabPill({
    super.key,
    required this.label,
    required this.selected,
    required this.canClose,
    required this.onTap,
    required this.onClose,
  });

  final String label;
  final bool selected;
  final bool canClose;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.18)
          : scheme.surface.withValues(alpha: 0.55),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected
              ? scheme.primary.withValues(alpha: 0.55)
              : scheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, 0, canClose ? 4 : 10, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.terminal,
                size: 13,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.primary : scheme.onSurface,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (canClose) ...[
                const SizedBox(width: 2),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: onClose,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      AppIcons.close,
                      size: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TermKeyChip extends StatelessWidget {
  const _TermKeyChip({
    super.key,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool danger;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final bg = active
        ? scheme.primary.withValues(alpha: 0.24)
        : danger
        ? dsh.danger.withValues(alpha: 0.14)
        : scheme.onSurface.withValues(alpha: 0.06);
    final fg = active
        ? scheme.primary
        : danger
        ? dsh.danger
        : scheme.onSurface;
    return Material(
      color: bg,
      shape: Squircle.border(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Center(
            child: Text(
              label,
              style: AppType.monoLabel(
                color: fg,
              ).copyWith(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}
