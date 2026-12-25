import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../runtime/runtime_channel.dart';
import '../runtime/runtime_models.dart';
import 'settings_state.dart';

final runtimeChannelProvider = Provider<RuntimeChannel>(
  (ref) => const RuntimeChannel(),
);

/// Broadcast event bus carrying live redacted `agy plugin` stdout/stderr lines
/// from Android's `RuntimeController` to `PluginMarketplaceNotifier` without
/// opening a second Android `EventChannel` sink.
final pluginCmdLogControllerProvider =
    Provider<StreamController<RuntimePluginCmdLogEvent>>((ref) {
      final ctrl = StreamController<RuntimePluginCmdLogEvent>.broadcast();
      ref.onDispose(ctrl.close);
      return ctrl;
    });

class LocalRuntimeState {
  const LocalRuntimeState({
    this.hydrated = false,
    this.status = const RuntimeStatus.initial(),
    this.storage = const PhoneStorageStatus(),
    this.progress,
    this.logs = const [],
    this.logSeq = 0,
    this.lastLogLine,
    this.pendingOAuthUrl,
    this.updateCheck,
    this.checkingUpdate = false,
  });

  final bool hydrated;
  final RuntimeStatus status;
  final PhoneStorageStatus storage;
  final RuntimeProgress? progress;
  final List<String> logs;
  final int logSeq;
  final String? lastLogLine;
  final String? pendingOAuthUrl;
  final RuntimeUpdateCheck? updateCheck;
  final bool checkingUpdate;

  LocalRuntimeState copyWith({
    bool? hydrated,
    RuntimeStatus? status,
    PhoneStorageStatus? storage,
    RuntimeProgress? progress,
    bool clearProgress = false,
    List<String>? logs,
    int? logSeq,
    String? lastLogLine,
    String? pendingOAuthUrl,
    bool clearOAuthUrl = false,
    RuntimeUpdateCheck? updateCheck,
    bool? checkingUpdate,
  }) => LocalRuntimeState(
    hydrated: hydrated ?? this.hydrated,
    status: status ?? this.status,
    storage: storage ?? this.storage,
    progress: clearProgress ? null : (progress ?? this.progress),
    logs: logs ?? this.logs,
    logSeq: logSeq ?? this.logSeq,
    lastLogLine: lastLogLine ?? this.lastLogLine,
    pendingOAuthUrl: clearOAuthUrl
        ? null
        : (pendingOAuthUrl ?? this.pendingOAuthUrl),
    updateCheck: updateCheck ?? this.updateCheck,
    checkingUpdate: checkingUpdate ?? this.checkingUpdate,
  );
}

class LocalRuntimeController extends Notifier<LocalRuntimeState> {
  static const _maxLogs = 400;
  static const _autoUpdateCheckPrefsKey = 'agy.cli.lastAutoUpdateCheckMs';
  static const _autoUpdateCheckInterval = Duration(hours: 6);
  StreamSubscription<RuntimeEvent>? _sub;
  bool _autoStartTried = false;
  bool _autoUpdateCheckScheduled = false;

  @override
  LocalRuntimeState build() {
    final channel = ref.read(runtimeChannelProvider);

    ref.listen<AppSettings>(settingsProvider, (prev, next) {
      if (!next.loaded) return;
      if (prev == null ||
          prev.loaded != next.loaded ||
          prev.authMode != next.authMode ||
          prev.apiKey != next.apiKey ||
          prev.customBaseUrl != next.customBaseUrl) {
        unawaited(
          channel.setAuthConfig(
            mode: next.authMode.wireValue,
            apiKey: next.apiKey,
            baseUrl: next.customBaseUrl,
          ),
        );
      }
      if (prev == null ||
          prev.loaded != next.loaded ||
          prev.agentMode != next.agentMode ||
          prev.activeMainAgent != next.activeMainAgent ||
          prev.toolPermission != next.toolPermission ||
          prev.artifactReviewPolicy != next.artifactReviewPolicy ||
          prev.allowNonWorkspaceAccess != next.allowNonWorkspaceAccess ||
          prev.queuedBehavior != next.queuedBehavior) {
        unawaited(
          channel.setExecutionPolicy(
            agentMode: next.agentMode.wireValue,
            toolPermission: next.toolPermission.wireValue,
            artifactReviewPolicy: next.artifactReviewPolicy.wireValue,
            allowNonWorkspaceAccess: next.allowNonWorkspaceAccess,
            queuedMessages: next.queuedBehavior.wireValue,
            activeMainAgent: next.activeMainAgent,
          ),
        );
      }
      if (prev == null || prev.phoneStorage != next.phoneStorage) {
        unawaited(channel.setPhoneStorage(next.phoneStorage));
      }
      if (prev == null ||
          prev.loaded != next.loaded ||
          prev.localRuntimeMode != next.localRuntimeMode) {
        unawaited(
          channel
              .setRuntimeMode(next.localRuntimeMode.wireValue)
              .then((_) async {
                if (!ref.mounted) return;
                if (prev?.loaded != true && next.loaded && state.hydrated) {
                  final refreshed = await channel.getStatus();
                  if (!ref.mounted) return;
                  state = state.copyWith(status: refreshed);
                  await _maybeAutoStart();
                }
              }),
        );
      } else if (prev.loaded != true && next.loaded && state.hydrated) {
        unawaited(_maybeAutoStart());
      }
    });

    _sub = channel.events().listen(_onEvent, onError: (_) {});
    ref.onDispose(() {
      unawaited(_sub?.cancel());
      _sub = null;
    });

    unawaited(_hydrate(channel));
    return const LocalRuntimeState();
  }

  Future<void> _hydrate(RuntimeChannel channel) async {
    final status = await channel.getStatus();
    final logs = await channel.getLogs();
    final storage = await channel.storageStatus();
    if (!ref.mounted) return;
    state = state.copyWith(status: status, logs: logs, storage: storage);

    final settings = ref.read(settingsProvider);
    if (settings.loaded) {
      await channel.setAuthConfig(
        mode: settings.authMode.wireValue,
        apiKey: settings.apiKey,
        baseUrl: settings.customBaseUrl,
      );
      await channel.setExecutionPolicy(
        agentMode: settings.agentMode.wireValue,
        toolPermission: settings.toolPermission.wireValue,
        artifactReviewPolicy: settings.artifactReviewPolicy.wireValue,
        allowNonWorkspaceAccess: settings.allowNonWorkspaceAccess,
        queuedMessages: settings.queuedBehavior.wireValue,
        activeMainAgent: settings.activeMainAgent,
      );
      await channel.setPhoneStorage(settings.phoneStorage);
      await channel.setRuntimeMode(settings.localRuntimeMode.wireValue);
    }

    final syncedStatus = await channel.getStatus();
    if (!ref.mounted) return;
    state = state.copyWith(hydrated: true, status: syncedStatus);

    await _maybeAutoStart();
    unawaited(_maybeBackgroundCheckUpdate());
  }

  Future<void> _maybeBackgroundCheckUpdate() async {
    if (_autoUpdateCheckScheduled || !ref.mounted || !state.hydrated) return;
    final st = state.status;
    final hasInstalled =
        st.installedVersion != null ||
        st.appineInstalled ||
        st.prootInstalled ||
        st.nativeInstalled;
    if (!hasInstalled || st.phase == RuntimePhase.installing) return;
    _autoUpdateCheckScheduled = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastMs = prefs.getInt(_autoUpdateCheckPrefsKey) ?? 0;
      if (lastMs > 0 && nowMs - lastMs < _autoUpdateCheckInterval.inMilliseconds) {
        return;
      }
      await prefs.setInt(_autoUpdateCheckPrefsKey, nowMs);
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    await checkUpdate(silent: true);
  }

  Future<void> _maybeAutoStart() async {
    if (_autoStartTried || !ref.mounted || !state.hydrated) return;
    final settings = ref.read(settingsProvider);
    if (!settings.loaded) return;
    final syncedStatus = state.status;
    if (settings.autoStartLocalEngine &&
        (settings.runtimeModeChosen ||
            !syncedStatus.isAnyLocalBackendSupported) &&
        syncedStatus.phase == RuntimePhase.installed) {
      _autoStartTried = true;
      await start();
    }
  }

  void _onEvent(RuntimeEvent event) {
    if (!ref.mounted) return;
    switch (event) {
      case RuntimeStatusEvent(:final status):
        state = state.copyWith(
          status: status,
          storage: state.storage.copyWith(
            granted: status.phoneStorageGranted,
            hostPath: status.phoneStoragePath,
          ),
          clearProgress: status.phase != RuntimePhase.installing,
        );
      case RuntimeProgressEvent(:final progress):
        state = state.copyWith(progress: progress);
      case RuntimeLogEvent(:final line):
        final next = List<String>.from(state.logs)..add(line);
        if (next.length > _maxLogs) {
          next.removeRange(0, next.length - _maxLogs);
        }
        state = state.copyWith(
          logs: next,
          logSeq: state.logSeq + 1,
          lastLogLine: line,
        );
      case RuntimeOAuthUrlEvent(:final url):
        state = state.copyWith(pendingOAuthUrl: url);
      case RuntimeOAuthDoneEvent(:final exitCode):
        state = state.copyWith(clearOAuthUrl: true);
        if (exitCode == 0) {
          unawaited(_restartAfterOAuthLogin());
        }
      case RuntimePluginCmdLogEvent():
        final bus = ref.read(pluginCmdLogControllerProvider);
        if (!bus.isClosed) {
          bus.add(event);
        }
    }
  }

  Future<void> _restartAfterOAuthLogin() async {
    if (!ref.mounted) return;
    final phase = state.status.phase;
    if (phase == RuntimePhase.running || phase == RuntimePhase.starting) {
      await stop();
      if (!ref.mounted) return;
      await start();
    } else if (phase == RuntimePhase.installed || phase == RuntimePhase.error) {
      await start();
    }
  }

  Future<void> refreshStorage() async {
    final channel = ref.read(runtimeChannelProvider);
    final storage = await channel.storageStatus();
    final status = await channel.getStatus();
    if (!ref.mounted) return;
    state = state.copyWith(storage: storage, status: status);
  }

  Future<PhoneStorageStatus> requestStorage() async {
    final channel = ref.read(runtimeChannelProvider);
    final storage = await channel.requestStorage();
    final status = await channel.getStatus();
    if (ref.mounted) {
      state = state.copyWith(storage: storage, status: status);
    }
    return storage;
  }

  Future<bool> openAllFilesAccess() =>
      ref.read(runtimeChannelProvider).openAllFilesAccess();

  Future<SafMountInfo?> pickSafDirectory() async {
    final channel = ref.read(runtimeChannelProvider);
    final mount = await channel.pickSafDirectory();
    final status = await channel.getStatus();
    if (ref.mounted) {
      state = state.copyWith(status: status);
    }
    return mount;
  }

  Future<bool> removeSafMount(String id) async {
    final channel = ref.read(runtimeChannelProvider);
    final removed = await channel.removeSafMount(id);
    final status = await channel.getStatus();
    if (ref.mounted) {
      state = state.copyWith(status: status);
    }
    return removed;
  }

  Future<({int port, String token})?> ensureSafBridge() async {
    final cur = state.status;
    if (cur.safBridgePort != null &&
        cur.safBridgePort! > 0 &&
        (cur.safBridgeToken?.isNotEmpty ?? false)) {
      return (port: cur.safBridgePort!, token: cur.safBridgeToken!);
    }
    final channel = ref.read(runtimeChannelProvider);
    final bridge = await channel.ensureSafBridge();
    final status = await channel.getStatus();
    if (ref.mounted) {
      state = state.copyWith(status: status);
    }
    return bridge;
  }

  Future<void> setPhoneStorage(bool enabled) async {
    await ref.read(settingsProvider.notifier).setPhoneStorage(enabled);
    final channel = ref.read(runtimeChannelProvider);
    final storage = await channel.setPhoneStorage(enabled);
    final status = await channel.getStatus();
    if (!ref.mounted) return;
    state = state.copyWith(storage: storage, status: status);
    // In Appine and PRoot container modes bind mounts are fixed at launch; restart so new mounts apply immediately.
    if (status.phase == RuntimePhase.running &&
        (status.executionMode == 'proot' || status.executionMode == 'appine')) {
      await stop();
      await start();
    }
  }

  /// Persists [agentName] (empty string = official default), pushes it to the
  /// Android runtime policy, and smoothly hot-restarts local `agy acp` if running
  /// so `--agent <name>` takes effect immediately for new sessions.
  Future<bool> switchMainAgent(String agentName) async {
    final clean = normalizeMainAgentName(agentName);
    await ref.read(settingsProvider.notifier).setActiveMainAgent(clean);
    if (!ref.mounted) return false;
    final settings = ref.read(settingsProvider);
    final channel = ref.read(runtimeChannelProvider);
    await channel.setExecutionPolicy(
      agentMode: settings.agentMode.wireValue,
      toolPermission: settings.toolPermission.wireValue,
      artifactReviewPolicy: settings.artifactReviewPolicy.wireValue,
      allowNonWorkspaceAccess: settings.allowNonWorkspaceAccess,
      queuedMessages: settings.queuedBehavior.wireValue,
      activeMainAgent: clean,
    );
    final status = await channel.getStatus();
    if (!ref.mounted) return false;
    state = state.copyWith(status: status);
    if (status.phase == RuntimePhase.running) {
      await stop();
      if (!ref.mounted) return false;
      await start();
      return true;
    }
    return false;
  }

  Future<void> installOrUpdate({LocalRuntimeMode? mode}) async {
    final target = mode ?? ref.read(settingsProvider).localRuntimeMode;
    await ref
        .read(settingsProvider.notifier)
        .setLocalRuntimeMode(target, markChosen: true);
    await ref.read(runtimeChannelProvider).install(mode: target.wireValue);
  }

  /// Switches between Appine Debian 13, Native Android Bionic, and PRoot Ubuntu Linux modes,
  /// persisting the preference, refreshing engine status, and optionally
  /// installing or restarting the engine immediately.
  Future<void> switchRuntimeMode(
    LocalRuntimeMode mode, {
    bool autoInstall = false,
    bool autoStartIfInstalled = true,
  }) async {
    await ref
        .read(settingsProvider.notifier)
        .setLocalRuntimeMode(mode, markChosen: true);
    final channel = ref.read(runtimeChannelProvider);
    await channel.setRuntimeMode(mode.wireValue);
    final nextStatus = await channel.getStatus();
    if (!ref.mounted) return;
    state = state.copyWith(status: nextStatus);
    if (autoInstall && nextStatus.phase == RuntimePhase.notInstalled) {
      await channel.install(mode: mode.wireValue);
    } else if (autoStartIfInstalled &&
        nextStatus.phase == RuntimePhase.installed) {
      await start();
    }
  }

  Future<void> start({List<String>? extraBinds, String? workingDir}) async {
    final settings = ref.read(settingsProvider);
    final channel = ref.read(runtimeChannelProvider);
    final resolvedDir =
        workingDir ?? await _resolvePersistedLocalWorkingDir();
    await channel.setAuthConfig(
      mode: settings.authMode.wireValue,
      apiKey: settings.apiKey,
      baseUrl: settings.customBaseUrl,
    );
    await channel.start(
      phoneStorage: settings.phoneStorage,
      extraBinds: extraBinds,
      workingDir: resolvedDir,
    );
  }

  Future<String?> _resolvePersistedLocalWorkingDir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('agy.workspaces.local.local');
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final selectedId = map['selectedId'] as String?;
      final list = map['workspaces'];
      if (list is! List) return null;
      String? firstPath;
      for (final item in list.whereType<Map>()) {
        final path = (item['path'] as String?)?.trim() ?? '';
        if (path.isEmpty) continue;
        firstPath ??= path;
        if (selectedId != null && item['id'] == selectedId) {
          return path;
        }
      }
      return firstPath;
    } catch (_) {
      return null;
    }
  }

  Future<void> stop() async {
    await ref.read(runtimeChannelProvider).stop();
  }

  Future<void> restart({List<String>? extraBinds, String? workingDir}) async {
    await stop();
    await start(extraBinds: extraBinds, workingDir: workingDir);
  }

  /// Restarts only `agy acp` while keeping `agy --hub` and foreground service
  /// alive so native chat reloads conversations and plugin auth written by Hub.
  Future<void> restartAcp() async {
    await ref.read(runtimeChannelProvider).restartAcp();
  }

  Future<void> reset({bool keepHome = true}) async {
    await ref.read(runtimeChannelProvider).reset(keepHome: keepHome);
  }

  Future<void> setMaintenanceMode(bool enabled) async {
    final channel = ref.read(runtimeChannelProvider);
    final updated = await channel.setMaintenanceMode(enabled);
    final status = updated ?? await channel.getStatus();
    if (ref.mounted) {
      state = state.copyWith(status: status);
    }
  }

  Future<Map<String, Object?>> repairExtensionsConfig({
    bool clearPlugins = true,
    bool clearMcp = false,
  }) async {
    final channel = ref.read(runtimeChannelProvider);
    final res = await channel.repairExtensionsConfig(
      clearPlugins: clearPlugins,
      clearMcp: clearMcp,
    );
    final status = await channel.getStatus();
    if (ref.mounted) {
      state = state.copyWith(status: status);
    }
    return res;
  }

  Future<void> setPreferProot(bool enabled) async {
    await switchRuntimeMode(
      enabled ? LocalRuntimeMode.proot : LocalRuntimeMode.nativeBionic,
      autoInstall: false,
      autoStartIfInstalled: true,
    );
  }

  Future<void> startOAuthLogin() async {
    state = state.copyWith(clearOAuthUrl: true);
    await ref.read(runtimeChannelProvider).startOAuthLogin();
  }

  Future<void> submitOAuthCode(String code) async {
    await ref.read(runtimeChannelProvider).submitOAuthCode(code);
  }

  Future<void> checkUpdate({bool silent = false}) async {
    if (!silent) {
      state = state.copyWith(checkingUpdate: true);
    }
    try {
      final result = await ref.read(runtimeChannelProvider).checkUpdate();
      if (!ref.mounted) return;
      state = state.copyWith(
        updateCheck: result,
        checkingUpdate: silent ? state.checkingUpdate : false,
      );
    } catch (_) {
      if (!ref.mounted) return;
      if (!silent) {
        state = state.copyWith(checkingUpdate: false);
      }
    }
  }
}

final localRuntimeProvider =
    NotifierProvider<LocalRuntimeController, LocalRuntimeState>(
      LocalRuntimeController.new,
    );

/// Monotonic revision bumped whenever the native Android client mutates a local
/// conversation (creating a session, sending/completing a prompt, or deleting/
/// cleaning sessions). `HubController` compares this against the revision
/// captured when local `agy --hub` booted to detect stale Hub caches.
class LocalNativeConversationSeq extends Notifier<int> {
  @override
  int build() => 0;

  void bump() {
    state = state + 1;
  }
}

final localNativeConversationSeqProvider =
    NotifierProvider<LocalNativeConversationSeq, int>(
      LocalNativeConversationSeq.new,
    );
