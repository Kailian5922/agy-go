import 'dart:async';

import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import 'runtime_models.dart';

/// Platform channel bridge to Android's Kotlin `RuntimePlugin`.
class RuntimeChannel {
  const RuntimeChannel();

  static const _methods = MethodChannel('agy/runtime');
  static const _events = EventChannel('agy/runtime/events');

  Future<RuntimeStatus> getStatus() async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>('getStatus');
      if (raw == null) return const RuntimeStatus.initial();
      return RuntimeStatus.fromMap(raw);
    } on MissingPluginException {
      return const RuntimeStatus(
        phase: RuntimePhase.notInstalled,
        nativeSupported: false,
        error: 'Local runtime is only available on Android devices.',
      );
    }
  }

  Future<List<String>> getLogs() async {
    try {
      final raw = await _methods.invokeMethod<List<Object?>>('getLogs');
      return raw?.whereType<String>().toList() ?? const [];
    } on MissingPluginException {
      return const [];
    }
  }

  Future<void> install({String? mode}) async {
    try {
      await _methods.invokeMethod<void>(
        'install',
        mode != null ? {'mode': mode} : null,
      );
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<RuntimeUpdateCheck> checkUpdate() async {
    final raw = await _methods.invokeMethod<Map<Object?, Object?>>('checkUpdate');
    return RuntimeUpdateCheck.fromMap(raw ?? const {});
  }

  Future<void> start({
    bool? phoneStorage,
    List<String>? extraBinds,
    String? workingDir,
  }) async {
    await _methods.invokeMethod<void>('start', {
      'phoneStorage': ?phoneStorage,
      'extraBinds': ?extraBinds,
      'workingDir': ?workingDir,
    });
  }

  Future<void> stop() async {
    await _methods.invokeMethod<void>('stop');
  }

  /// Restarts only the `agy acp` process (keeping local `agy --hub`, Remote
  /// Control, and `AgyService` untouched) so native chat reloads on-disk
  /// conversation and plugin/auth updates written by local Hub.
  Future<void> restartAcp() async {
    try {
      await _methods.invokeMethod<void>('restartAcp');
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> reset({bool keepHome = true}) async {
    await _methods.invokeMethod<void>('reset', {'keepHome': keepHome});
  }

  Future<void> setAuthConfig({
    required String mode,
    required String apiKey,
    required String baseUrl,
  }) async {
    try {
      await _methods.invokeMethod<void>('setAuthConfig', {
        'mode': mode,
        'apiKey': apiKey,
        'baseUrl': baseUrl,
      });
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> setExecutionPolicy({
    required String agentMode,
    required String toolPermission,
    required String artifactReviewPolicy,
    required bool allowNonWorkspaceAccess,
    required String queuedMessages,
    String activeMainAgent = '',
  }) async {
    try {
      await _methods.invokeMethod<void>('setExecutionPolicy', {
        'agentMode': agentMode,
        'toolPermission': toolPermission,
        'artifactReviewPolicy': artifactReviewPolicy,
        'allowNonWorkspaceAccess': allowNonWorkspaceAccess,
        'queuedMessages': queuedMessages,
        'activeMainAgent': activeMainAgent,
      });
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> setRuntimeMode(String mode) async {
    try {
      await _methods.invokeMethod<void>('setRuntimeMode', {'mode': mode});
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> setPreferProot(bool enabled) async {
    try {
      await _methods.invokeMethod<void>('setPreferProot', {'enabled': enabled});
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<PhoneStorageStatus> storageStatus() async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>('storageStatus');
      return PhoneStorageStatus.fromMap(raw ?? const {});
    } on MissingPluginException {
      return const PhoneStorageStatus();
    }
  }

  Future<PhoneStorageStatus> requestStorage() async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>('requestStorage');
      return PhoneStorageStatus.fromMap(raw ?? const {});
    } on MissingPluginException {
      return const PhoneStorageStatus();
    }
  }

  Future<bool> openAllFilesAccess() async {
    try {
      return await _methods.invokeMethod<bool>('openAllFilesAccess') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<PhoneStorageStatus> setPhoneStorage(bool enabled) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'setPhoneStorage',
        {'enabled': enabled},
      );
      return PhoneStorageStatus.fromMap(raw ?? const {});
    } on MissingPluginException {
      return const PhoneStorageStatus();
    }
  }

  Future<void> setWorkspaceBinds(List<String> paths) async {
    try {
      await _methods.invokeMethod<void>('setWorkspaceBinds', {'paths': paths});
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<RuntimeStatus?> setMaintenanceMode(bool enabled) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'setMaintenanceMode',
        {'enabled': enabled},
      );
      return raw == null ? null : RuntimeStatus.fromMap(raw);
    } on MissingPluginException {
      return null;
    }
  }

  Future<Map<String, Object?>> repairExtensionsConfig({
    bool clearPlugins = true,
    bool clearMcp = false,
  }) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'repairExtensionsConfig',
        {'clearPlugins': clearPlugins, 'clearMcp': clearMcp},
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries) entry.key.toString(): entry.value,
      };
    } on MissingPluginException {
      return const {};
    }
  }

  Future<SafMountInfo?> pickSafDirectory() async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'pickSafDirectory',
      );
      if (raw == null) return null;
      return SafMountInfo.fromMap(raw);
    } on MissingPluginException {
      return null;
    }
  }

  Future<List<SafMountInfo>> listSafMounts() async {
    try {
      final raw = await _methods.invokeMethod<List<Object?>>('listSafMounts');
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map) SafMountInfo.fromMap(item),
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  Future<bool> removeSafMount(String id) async {
    try {
      return await _methods.invokeMethod<bool>('removeSafMount', {'id': id}) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<({int port, String token})?> ensureSafBridge() async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'ensureSafBridge',
      );
      final port = (raw?['port'] as num?)?.toInt();
      final token = raw?['token'] as String?;
      if (port == null || port <= 0 || token == null || token.isEmpty) {
        return null;
      }
      return (port: port, token: token);
    } on MissingPluginException {
      return null;
    }
  }

  Future<List<Map<String, Object?>>> safList(String path) async {
    final raw = await _methods.invokeMethod<List<Object?>>(
      'safList',
      {'path': path},
    );
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          {
            for (final e in item.entries)
              if (e.key is String) e.key! as String: e.value,
          },
    ];
  }

  Future<Uint8List> safReadBytes(
    String path, {
    int maxBytes = 4 * 1024 * 1024,
  }) async {
    final raw = await _methods.invokeMethod<Uint8List>(
      'safReadBytes',
      {'path': path, 'maxBytes': maxBytes},
    );
    return raw ?? Uint8List(0);
  }

  Future<void> safWriteBytes(String path, Uint8List bytes) async {
    await _methods.invokeMethod<void>(
      'safWriteBytes',
      {'path': path, 'bytes': bytes},
    );
  }

  Future<String> safMkdir(String parentPath, String name) async {
    final created = await _methods.invokeMethod<String>(
      'safMkdir',
      {'parentPath': parentPath, 'name': name},
    );
    return created ??
        (parentPath.endsWith('/') ? '$parentPath$name' : '$parentPath/$name');
  }

  Future<void> safDelete(String path) async {
    await _methods.invokeMethod<void>('safDelete', {'path': path});
  }

  Future<void> startOAuthLogin() async {
    await _methods.invokeMethod<void>('startOAuthLogin');
  }

  Future<void> submitOAuthCode(String code) async {
    await _methods.invokeMethod<void>('submitOAuthCode', {'code': code});
  }

  Future<Map<String, Object?>> fetchQuota() async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>('fetchQuota');
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    } on MissingPluginException {
      return const {'unsupported': true};
    }
  }

  /// Executes a vetted `agy plugin <args...>` subcommand through the active
  /// Android runtime backend (Appine, PRoot, or Native Bionic).
  Future<Map<String, Object?>> runPluginCommand(
    List<String> args, {
    int timeoutSeconds = 120,
    String? opId,
  }) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'runPluginCommand',
        {
          'args': args,
          'timeoutSeconds': timeoutSeconds,
          if (opId != null && opId.isNotEmpty) 'opId': opId,
        },
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    } on MissingPluginException {
      return const {'unsupported': true};
    }
  }

  /// Requests immediate cancellation of a running/queued `agy plugin` command
  /// identified by [opId] (or all tracked plugin commands when omitted).
  Future<bool> cancelPluginCommand({String? opId}) async {
    try {
      final res = await _methods.invokeMethod<bool>(
        'cancelPluginCommand',
        opId != null && opId.isNotEmpty ? {'opId': opId} : null,
      );
      return res == true;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> startRemoteControl() async {
    try {
      await _methods.invokeMethod<void>('startRemoteControl');
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> stopRemoteControl() async {
    try {
      await _methods.invokeMethod<void>('stopRemoteControl');
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> startHub({int port = 4400, String? workingDir}) async {
    try {
      await _methods.invokeMethod<void>('startHub', {
        'port': port,
        'workingDir': ?workingDir,
      });
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<void> stopHub() async {
    try {
      await _methods.invokeMethod<void>('stopHub');
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<String?> mintHubUrl({
    String? route,
    String? hostTheme,
    String? workspaceUri,
  }) async {
    try {
      return await _methods.invokeMethod<String>('mintHubUrl', {
        'route': ?route,
        'hostTheme': ?hostTheme,
        'workspaceUri': ?workspaceUri,
      });
    } on MissingPluginException {
      return null;
    }
  }

  Future<Map<String, Object?>> scanEmptyConversations({
    List<String> excludeIds = const [],
    List<String> knownNonEmptyIds = const [],
  }) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'scanEmptyConversations',
        {
          'excludeIds': excludeIds,
          'knownNonEmptyIds': knownNonEmptyIds,
        },
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    } on MissingPluginException {
      return const {'unsupported': true, 'emptyIds': <String>[]};
    }
  }

  Future<Map<String, Object?>> cleanConversations(
    List<String> sessionIds, {
    bool onlyEmpty = true,
  }) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'cleanConversations',
        {'sessionIds': sessionIds, 'onlyEmpty': onlyEmpty},
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    } on MissingPluginException {
      return const {'unsupported': true, 'cleanedCount': 0};
    }
  }

  Future<Map<String, Object?>> runScheduledPrompt({
    required String taskId,
    required String name,
    required String prompt,
    required String workspacePath,
    required String permission,
  }) async {
    try {
      final raw = await _methods.invokeMethod<Map<Object?, Object?>>(
        'runScheduledPrompt',
        {
          'taskId': taskId,
          'name': name,
          'prompt': prompt,
          'workspacePath': workspacePath,
          'permission': permission,
        },
      );
      if (raw == null) return const {'ok': false, 'error': 'empty response'};
      return {
        for (final entry in raw.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    } on MissingPluginException {
      return {
        'ok': false,
        'error': tr('仅在 Android 设备的本机引擎上支持定时任务执行', 'Scheduled tasks are only supported on the Android Local Engine'),
      };
    }
  }

  Future<void> syncSchedules(List<Map<String, Object?>> tasks) async {
    try {
      await _methods.invokeMethod<void>('syncSchedules', {'tasks': tasks});
    } on MissingPluginException {
      // Non-Android desktop/test environments.
    }
  }

  Future<List<Map<String, Object?>>> takeScheduleRunLogs() async {
    try {
      final raw = await _methods.invokeMethod<List<Object?>>(
        'takeScheduleRunLogs',
      );
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            {
              for (final e in item.entries)
                if (e.key is String) e.key! as String: e.value,
            },
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  Stream<RuntimeEvent> events() {
    try {
      return _events
          .receiveBroadcastStream()
          .map(RuntimeEvent.parse)
          .where((e) => e != null)
          .cast<RuntimeEvent>();
    } catch (_) {
      return const Stream.empty();
    }
  }
}
