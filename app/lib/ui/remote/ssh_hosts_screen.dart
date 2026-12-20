// Adapted from DSH Go (AGPL-3.0) — see THIRD_PARTY_NOTICES.md.

import 'dart:async';

import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/empty_view.dart';
import '../common/list_page_row.dart';
import '../common/segmented_pill.dart';
import '../common/status_chip.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';

class SshHostsScreen extends ConsumerWidget {
  const SshHostsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hosts = ref.watch(hostsProvider);

    return AppPage.list(
      title: 'SSH 远程主机',
      subtitle: const Text('通过 SSH exec 通道直接连接电脑或服务器上的 agy acp'),
      actions: [
        GlassIconButton(
          icon: AppIcons.add,
          tooltip: '添加主机',
          onPressed: () => _openEditor(context),
        ),
      ],
      children: [
        if (hosts.sshHosts.isEmpty)
          EmptyView(
            icon: AppIcons.sshHost,
            title: '还没有远程主机',
            message: '添加 Mac、Linux 电脑或云服务器后，即可随时切换连接远端 Antigravity CLI',
            action: FilledButton.icon(
              onPressed: () => _openEditor(context),
              icon: const Icon(AppIcons.add, size: 18),
              label: const Text('添加 SSH 主机'),
            ),
          )
        else
          ListPageCard(
            children: [
              for (final h in hosts.sshHosts)
                ListPageRow(
                  icon: AppIcons.sshHost,
                  title: h.name,
                  subtitle: '${h.authority} · ${h.agyCommand} acp',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!hosts.active.isLocal && hosts.active.id == h.id)
                        const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: StatusChip(tone: StatusTone.ok, label: '当前'),
                        ),
                      IconButton(
                        icon: const Icon(AppIcons.edit, size: 18),
                        tooltip: '编辑',
                        onPressed: () => _openEditor(context, existing: h),
                      ),
                      IconButton(
                        icon: Icon(
                          AppIcons.delete,
                          size: 18,
                          color: DshColors.of(context).danger,
                        ),
                        tooltip: '删除',
                        onPressed: () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('删除 SSH 主机'),
                              content: Text('确定删除「${h.name}」（${h.authority}）及已保存的凭据吗？'),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(false),
                                  child: const Text('取消'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.of(ctx).pop(true),
                                  child: const Text('删除'),
                                ),
                              ],
                            ),
                          );
                          if (confirmed == true) {
                            await ref
                                .read(hostsProvider.notifier)
                                .deleteSshHost(h.id);
                          }
                        },
                      ),
                    ],
                  ),
                  onTap: () async {
                    await ref
                        .read(hostsProvider.notifier)
                        .selectHost(HostRef.ssh(h.id));
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _openEditor(BuildContext context, {SshHostConfig? existing}) {
    return showAppSheet<void>(
      context,
      isScrollControlled: true,
      builder: (_) => _SshHostEditorSheet(existing: existing),
    );
  }
}

class _SshHostEditorSheet extends ConsumerStatefulWidget {
  const _SshHostEditorSheet({this.existing});

  final SshHostConfig? existing;

  @override
  ConsumerState<_SshHostEditorSheet> createState() =>
      _SshHostEditorSheetState();
}

class _SshHostEditorSheetState extends ConsumerState<_SshHostEditorSheet> {
  final _nameCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '22');
  final _userCtrl = TextEditingController();
  final _cwdCtrl = TextEditingController();
  final _agyCmdCtrl = TextEditingController(text: 'agy');
  final _passwordCtrl = TextEditingController();
  final _privateKeyCtrl = TextEditingController();
  final _passphraseCtrl = TextEditingController();
  SshAuthMethod _authMethod = SshAuthMethod.password;
  SshHostSecretPresence _savedSecrets = const SshHostSecretPresence();
  bool _clearPassword = false;
  bool _clearPrivateKey = false;
  bool _clearPassphrase = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _nameCtrl.text = e.name;
      _hostCtrl.text = e.host;
      _portCtrl.text = '${e.port}';
      _userCtrl.text = e.username;
      _cwdCtrl.text = e.workingDirectory ?? '';
      _agyCmdCtrl.text = e.agyCommand;
      _authMethod = e.authMethod;
      unawaited(_loadSecretPresence(e.id));
    }
  }

  Future<void> _loadSecretPresence(String hostId) async {
    final presence = await ref
        .read(hostsProvider.notifier)
        .inspectSecretPresence(hostId);
    if (!mounted) return;
    setState(() => _savedSecrets = presence);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _cwdCtrl.dispose();
    _agyCmdCtrl.dispose();
    _passwordCtrl.dispose();
    _privateKeyCtrl.dispose();
    _passphraseCtrl.dispose();
    super.dispose();
  }

  Widget _secretStatusRow({
    required bool hasSaved,
    required bool markedClear,
    required VoidCallback onToggleClear,
  }) {
    if (!hasSaved) return const SizedBox.shrink();
    final dsh = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 4),
      child: Row(
        children: [
          Icon(
            markedClear ? AppIcons.warning : AppIcons.done,
            size: 14,
            color: markedClear ? dsh.danger : dsh.textTertiary,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              markedClear ? '保存后将清除已存凭据' : '已安全保存（留空保留不变，不回显明文）',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: markedClear ? dsh.danger : dsh.textTertiary,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: onToggleClear,
            child: Text(markedClear ? '撤销清除' : '清除'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: inset),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(widget.existing == null ? '添加 SSH 主机' : '编辑 SSH 主机'),
              const SizedBox(height: 8),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '名称',
                  hintText: '例如：家里 Mac / 实验室服务器',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: '主机地址',
                        hintText: '192.168.1.10 或域名',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '端口'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _userCtrl,
                decoration: const InputDecoration(labelText: '用户名'),
              ),
              const SizedBox(height: 12),
              SegmentedPill<SshAuthMethod>(
                expand: true,
                segments: const [
                  PillSegment(SshAuthMethod.password, '密码认证'),
                  PillSegment(SshAuthMethod.privateKey, '私钥 PEM'),
                ],
                selected: _authMethod,
                onChanged: (m) => setState(() => _authMethod = m),
              ),
              const SizedBox(height: 10),
              if (_authMethod == SshAuthMethod.password) ...[
                TextField(
                  controller: _passwordCtrl,
                  obscureText: true,
                  onChanged: (v) {
                    if (v.isNotEmpty && _clearPassword) {
                      setState(() => _clearPassword = false);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: _savedSecrets.hasPassword
                        ? '密码（留空保持不变）'
                        : '密码',
                    hintText: _savedSecrets.hasPassword
                        ? '输入新密码以覆盖'
                        : null,
                  ),
                ),
                _secretStatusRow(
                  hasSaved: _savedSecrets.hasPassword,
                  markedClear: _clearPassword,
                  onToggleClear: () => setState(() {
                    _clearPassword = !_clearPassword;
                    if (_clearPassword) _passwordCtrl.clear();
                  }),
                ),
              ] else ...[
                TextField(
                  controller: _privateKeyCtrl,
                  maxLines: 4,
                  onChanged: (v) {
                    if (v.trim().isNotEmpty && _clearPrivateKey) {
                      setState(() => _clearPrivateKey = false);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: _savedSecrets.hasPrivateKey
                        ? 'SSH 私钥（留空保持不变）'
                        : 'SSH 私钥 (OpenSSH / PEM)',
                    hintText: _savedSecrets.hasPrivateKey
                        ? '粘贴新私钥以替换已存私钥'
                        : '-----BEGIN OPENSSH PRIVATE KEY-----',
                  ),
                ),
                _secretStatusRow(
                  hasSaved: _savedSecrets.hasPrivateKey,
                  markedClear: _clearPrivateKey,
                  onToggleClear: () => setState(() {
                    _clearPrivateKey = !_clearPrivateKey;
                    if (_clearPrivateKey) _privateKeyCtrl.clear();
                  }),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _passphraseCtrl,
                  obscureText: true,
                  onChanged: (v) {
                    if (v.isNotEmpty && _clearPassphrase) {
                      setState(() => _clearPassphrase = false);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: _savedSecrets.hasPassphrase
                        ? '私钥口令（留空保持不变）'
                        : '私钥口令（可选）',
                    hintText: _savedSecrets.hasPassphrase
                        ? '输入新口令以覆盖'
                        : null,
                  ),
                ),
                _secretStatusRow(
                  hasSaved: _savedSecrets.hasPassphrase,
                  markedClear: _clearPassphrase,
                  onToggleClear: () => setState(() {
                    _clearPassphrase = !_clearPassphrase;
                    if (_clearPassphrase) _passphraseCtrl.clear();
                  }),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _cwdCtrl,
                decoration: const InputDecoration(
                  labelText: '默认工作目录（可选）',
                  hintText: '留空自动使用远端 \$HOME',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _agyCmdCtrl,
                decoration: const InputDecoration(
                  labelText: 'agy 命令路径',
                  hintText: 'agy',
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _save,
                child: const Text('保存主机'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    final host = _hostCtrl.text.trim();
    final user = _userCtrl.text.trim();
    if (host.isEmpty || user.isEmpty) return;

    final existing = widget.existing;
    final parsedPort = int.tryParse(_portCtrl.text.trim()) ?? 22;
    final port = (parsedPort >= 1 && parsedPort <= 65535) ? parsedPort : 22;
    final endpointChanged =
        existing != null && (existing.host != host || existing.port != port);
    final id = existing?.id ?? 'ssh_${DateTime.now().microsecondsSinceEpoch}';
    final config = SshHostConfig(
      id: id,
      name: _nameCtrl.text.trim().isEmpty ? host : _nameCtrl.text.trim(),
      host: host,
      port: port,
      username: user,
      authMethod: _authMethod,
      workingDirectory: _cwdCtrl.text.trim().isEmpty
          ? null
          : _cwdCtrl.text.trim(),
      agyCommand: _agyCmdCtrl.text.trim().isEmpty
          ? 'agy'
          : _agyCmdCtrl.text.trim(),
      pinnedHostKeySha256: endpointChanged
          ? null
          : existing?.pinnedHostKeySha256,
    );

    final secrets = SshHostSecrets(
      password: _passwordCtrl.text.isEmpty ? null : _passwordCtrl.text,
      privateKeyPem: _privateKeyCtrl.text.trim().isEmpty
          ? null
          : _privateKeyCtrl.text.trim(),
      passphrase: _passphraseCtrl.text.isEmpty ? null : _passphraseCtrl.text,
    );

    await ref.read(hostsProvider.notifier).saveSshHost(
      config,
      secrets: secrets,
      clearPassword: _clearPassword,
      clearPrivateKey: _clearPrivateKey,
      clearPassphrase: _clearPassphrase,
    );
    if (mounted) Navigator.of(context).pop();
  }
}
