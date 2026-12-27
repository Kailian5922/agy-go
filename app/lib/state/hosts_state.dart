import 'dart:async';
import 'dart:convert';

import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';
import 'settings_state.dart';

/// Redacted presence flags for saved SSH host secrets (never carries plaintext).
class SshHostSecretPresence {
  const SshHostSecretPresence({
    this.hasPassword = false,
    this.hasPrivateKey = false,
    this.hasPassphrase = false,
  });

  final bool hasPassword;
  final bool hasPrivateKey;
  final bool hasPassphrase;
}

class HostsState {
  const HostsState({
    this.loaded = false,
    this.active = const HostRef.local(),
    this.sshHosts = const [],
  });

  final bool loaded;
  final HostRef active;
  final List<SshHostConfig> sshHosts;

  SshHostConfig? sshById(String id) {
    for (final h in sshHosts) {
      if (h.id == id) return h;
    }
    return null;
  }

  String activeLabel() {
    if (active.isLocal) return tr('本机引擎', 'Local Engine');
    final ssh = sshById(active.id);
    return ssh != null ? '${ssh.name} · SSH' : tr('SSH 远程', 'SSH Remote');
  }

  HostsState copyWith({
    bool? loaded,
    HostRef? active,
    List<SshHostConfig>? sshHosts,
  }) => HostsState(
    loaded: loaded ?? this.loaded,
    active: active ?? this.active,
    sshHosts: sshHosts ?? this.sshHosts,
  );
}

class HostsController extends Notifier<HostsState> {
  static const _kHosts = 'agy.sshHosts';
  static const _kActive = 'agy.activeHost';

  Future<void> _loadFuture = Future<void>.value();

  @override
  HostsState build() {
    _loadFuture = _load();
    return const HostsState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final rawList = prefs.getString(_kHosts);
      final hosts = <SshHostConfig>[];
      if (rawList != null && rawList.isNotEmpty) {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          for (final item in decoded.whereType<Map>()) {
            try {
              hosts.add(
                SshHostConfig.fromJson(Map<String, Object?>.from(item)),
              );
            } catch (_) {
              // Skip single corrupted host record without losing valid hosts.
            }
          }
        }
      }

      HostRef active = const HostRef.local();
      final rawActive = prefs.getString(_kActive);
      if (rawActive != null && rawActive.isNotEmpty) {
        try {
          final parsed = HostRef.fromJson(
            Map<String, Object?>.from(jsonDecode(rawActive) as Map),
          );
          if (parsed.isLocal || hosts.any((h) => h.id == parsed.id)) {
            active = parsed;
          }
        } catch (_) {}
      }

      if (!ref.mounted) return;
      state = HostsState(loaded: true, active: active, sshHosts: hosts);
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> selectHost(HostRef host) async {
    await _loadFuture;
    if (!ref.mounted) return;
    if (state.active == host) return;
    state = state.copyWith(active: host);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActive, jsonEncode(host.toJson()));
  }

  Future<void> saveSshHost(
    SshHostConfig config, {
    SshHostSecrets? secrets,
    bool clearPassword = false,
    bool clearPrivateKey = false,
    bool clearPassphrase = false,
  }) async {
    await _loadFuture;
    if (!ref.mounted) return;
    final next = List<SshHostConfig>.from(state.sshHosts);
    final idx = next.indexWhere((h) => h.id == config.id);
    if (idx >= 0) {
      next[idx] = config;
    } else {
      next.add(config);
    }
    state = state.copyWith(sshHosts: next);
    await _persistList(next);

    if (secrets != null || clearPassword || clearPrivateKey || clearPassphrase) {
      final storage = ref.read(secureStorageProvider);
      if (config.authMethod == SshAuthMethod.password) {
        if (secrets?.password != null) {
          await storage.write(
            key: _secretKey(config.id, 'password'),
            value: secrets!.password,
          );
        } else if (clearPassword) {
          await storage.delete(key: _secretKey(config.id, 'password'));
        }
        // Clear unused private-key credentials when switching to password auth.
        await storage.delete(key: _secretKey(config.id, 'key'));
        await storage.delete(key: _secretKey(config.id, 'passphrase'));
      } else {
        if (secrets?.privateKeyPem != null) {
          await storage.write(
            key: _secretKey(config.id, 'key'),
            value: secrets!.privateKeyPem,
          );
        } else if (clearPrivateKey) {
          await storage.delete(key: _secretKey(config.id, 'key'));
        }
        if (secrets?.passphrase != null) {
          await storage.write(
            key: _secretKey(config.id, 'passphrase'),
            value: secrets!.passphrase,
          );
        } else if (clearPassphrase) {
          await storage.delete(key: _secretKey(config.id, 'passphrase'));
        }
        // Clear unused password when switching to private-key auth.
        await storage.delete(key: _secretKey(config.id, 'password'));
      }
    }
  }

  Future<void> pinHostKey(String hostId, String fingerprint) async {
    await _loadFuture;
    if (!ref.mounted) return;
    final existing = state.sshById(hostId);
    if (existing == null) return;
    await saveSshHost(existing.copyWith(pinnedHostKeySha256: fingerprint));
  }

  Future<void> deleteSshHost(String hostId) async {
    await _loadFuture;
    if (!ref.mounted) return;
    final next = state.sshHosts.where((h) => h.id != hostId).toList();
    final nextActive =
        (!state.active.isLocal && state.active.id == hostId)
            ? const HostRef.local()
            : state.active;
    state = state.copyWith(sshHosts: next, active: nextActive);
    await _persistList(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActive, jsonEncode(nextActive.toJson()));
    final storage = ref.read(secureStorageProvider);
    await storage.delete(key: _secretKey(hostId, 'password'));
    await storage.delete(key: _secretKey(hostId, 'key'));
    await storage.delete(key: _secretKey(hostId, 'passphrase'));
  }

  Future<SshHostSecrets> loadSecrets(String hostId) async {
    final storage = ref.read(secureStorageProvider);
    return SshHostSecrets(
      password: await storage.read(key: _secretKey(hostId, 'password')),
      privateKeyPem: await storage.read(key: _secretKey(hostId, 'key')),
      passphrase: await storage.read(key: _secretKey(hostId, 'passphrase')),
    );
  }

  /// Checks which SSH credentials are stored for [hostId] without exposing
  /// plaintext secret values to UI editors (DSH Go v2.1.1 secret redaction).
  Future<SshHostSecretPresence> inspectSecretPresence(String hostId) async {
    final storage = ref.read(secureStorageProvider);
    final pw = await storage.read(key: _secretKey(hostId, 'password'));
    final key = await storage.read(key: _secretKey(hostId, 'key'));
    final pass = await storage.read(key: _secretKey(hostId, 'passphrase'));
    return SshHostSecretPresence(
      hasPassword: pw != null && pw.isNotEmpty,
      hasPrivateKey: key != null && key.trim().isNotEmpty,
      hasPassphrase: pass != null && pass.isNotEmpty,
    );
  }

  Future<void> _persistList(List<SshHostConfig> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kHosts,
      jsonEncode([for (final h in list) h.toJson()]),
    );
  }

  static String _secretKey(String id, String field) => 'agy.ssh.$id.$field';
}

final hostsProvider = NotifierProvider<HostsController, HostsState>(
  HostsController.new,
);
