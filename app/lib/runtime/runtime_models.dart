import '../l10n/app_strings.dart';

/// Lifecycle of the on-device Android Antigravity CLI runtime.
enum RuntimePhase {
  notInstalled,
  installing,
  installed,
  starting,
  running,
  stopping,
  error;

  static RuntimePhase parse(Object? raw) => RuntimePhase.values.firstWhere(
    (p) => p.name == raw,
    orElse: () => RuntimePhase.error,
  );

  bool get isBusy =>
      this == installing || this == starting || this == stopping;
}

/// Lifecycle of the headless Antigravity Remote Control web tunnel.
enum RemoteControlPhase {
  stopped,
  starting,
  running,
  error;

  static RemoteControlPhase parse(Object? raw) =>
      RemoteControlPhase.values.firstWhere(
        (p) => p.name == raw,
        orElse: () => RemoteControlPhase.stopped,
      );

  bool get isBusy => this == starting;
  bool get isRunning => this == running;
}

/// Lifecycle of the local official Web UI (`agy --hub`).
enum HubPhase {
  stopped,
  starting,
  running,
  error;

  static HubPhase parse(Object? raw) => HubPhase.values.firstWhere(
    (p) => p.name == raw,
    orElse: () => HubPhase.stopped,
  );

  bool get isBusy => this == starting;
  bool get isRunning => this == running;
}

class RuntimeProgress {
  const RuntimeProgress({
    required this.stage,
    required this.fraction,
    required this.detail,
  });

  final String stage;
  final double fraction;
  final String detail;
}

class PhoneStorageStatus {
  const PhoneStorageStatus({
    this.granted = false,
    this.permission = false,
    this.legacy = false,
    this.guestPath = '/sdcard',
    this.hostPath = '/storage/emulated/0',
    this.outputPath = '/storage/emulated/0/Download/AGY-Go',
    this.supportsAllFilesAccess = false,
    this.needsAllFilesFallback = false,
  });

  factory PhoneStorageStatus.fromMap(Map<Object?, Object?> raw) =>
      PhoneStorageStatus(
        granted: raw['granted'] == true,
        permission: raw['permission'] == true,
        legacy: raw['legacy'] == true,
        guestPath: raw['guestPath'] as String? ?? '/sdcard',
        hostPath: raw['hostPath'] as String? ?? '/storage/emulated/0',
        outputPath:
            raw['outputPath'] as String? ?? '/storage/emulated/0/Download/AGY-Go',
        supportsAllFilesAccess: raw['supportsAllFilesAccess'] == true,
        needsAllFilesFallback: raw['needsAllFilesFallback'] == true,
      );

  final bool granted;
  final bool permission;
  final bool legacy;
  final String guestPath;
  final String hostPath;
  final String outputPath;
  final bool supportsAllFilesAccess;
  final bool needsAllFilesFallback;

  PhoneStorageStatus copyWith({
    bool? granted,
    bool? permission,
    bool? legacy,
    String? guestPath,
    String? hostPath,
    String? outputPath,
    bool? supportsAllFilesAccess,
    bool? needsAllFilesFallback,
  }) => PhoneStorageStatus(
    granted: granted ?? this.granted,
    permission: permission ?? this.permission,
    legacy: legacy ?? this.legacy,
    guestPath: guestPath ?? this.guestPath,
    hostPath: hostPath ?? this.hostPath,
    outputPath: outputPath ?? this.outputPath,
    supportsAllFilesAccess:
        supportsAllFilesAccess ?? this.supportsAllFilesAccess,
    needsAllFilesFallback: needsAllFilesFallback ?? this.needsAllFilesFallback,
  );
}

class SafMountInfo {
  const SafMountInfo({
    required this.id,
    required this.treeUri,
    required this.displayName,
    required this.authority,
    required this.guestPath,
    this.readOnly = false,
    this.createdAtMs = 0,
  });

  factory SafMountInfo.fromMap(Map<Object?, Object?> raw) {
    final id = raw['id'] as String? ?? '';
    return SafMountInfo(
      id: id,
      treeUri: raw['treeUri'] as String? ?? '',
      displayName: (raw['displayName'] as String?)?.trim().isNotEmpty == true
          ? (raw['displayName'] as String).trim()
          : id,
      authority: raw['authority'] as String? ?? '',
      guestPath: raw['guestPath'] as String? ?? '/mnt/saf/$id',
      readOnly: raw['readOnly'] == true,
      createdAtMs: (raw['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String treeUri;
  final String displayName;
  final String authority;
  final String guestPath;
  final bool readOnly;
  final int createdAtMs;
}

class RuntimeStatus {
  const RuntimeStatus({
    required this.phase,
    this.abi = 'unknown',
    this.appineSupported = false,
    this.appineBundled = false,
    this.appineRootfsBundled = false,
    this.appineInstalled = false,
    this.appineVersion,
    this.appineBinPath,
    this.appineStorePath,
    this.nativeSupported = true,
    this.nativeInstalled = false,
    this.nativeVersion,
    this.prootSupported = false,
    this.prootBundled = false,
    this.prootInstalled = false,
    this.prootAvailable = false,
    this.prootVersion,
    this.preferredBackend = 'appine',
    this.preferProot = false,
    this.executionMode = 'appine',
    this.installedVersion,
    this.workspacePath,
    this.homePath,
    this.binPath,
    this.prootBinPath,
    this.prootLoaderPath,
    this.prootLoader32Path,
    this.prootLibPath,
    this.prootRootfsPath,
    this.phoneStorageEnabled = false,
    this.maintenanceModeEnabled = false,
    this.phoneStorageGranted = false,
    this.phoneStorageMounted = false,
    this.phoneStoragePath = '/storage/emulated/0',
    this.safBridgePort,
    this.safBridgeToken,
    this.safMounts = const [],
    this.port,
    this.token,
    this.error,
    this.authMode = 'oauth',
    this.oauthLoggedIn = false,
    this.activeMainAgent = '',
    this.remoteControlPhase = RemoteControlPhase.stopped,
    this.remoteControlConfirmed = false,
    this.remoteControlDeviceName,
    this.remoteControlUrl,
    this.remoteControlError,
    this.remoteControlWarning,
    this.remoteControlLogs = const [],
    this.hubPhase = HubPhase.stopped,
    this.hubPort,
    this.hubUrl,
    this.hubError,
    this.hubWarning,
    this.hubLogs = const [],
  });

  const RuntimeStatus.initial() : this(phase: RuntimePhase.notInstalled);

  factory RuntimeStatus.fromMap(Map<Object?, Object?> raw) {
    final appineInst = raw['appineInstalled'] == true;
    final prootInst =
        raw['prootInstalled'] == true || raw['prootAvailable'] == true;
    final nativeInst = raw['nativeInstalled'] == true;
    final preferProot = raw['preferProot'] == true;
    final execMode = raw['executionMode'] as String? ??
        (preferProot ? 'proot' : 'appine');
    final prefBackend = raw['preferredBackend'] as String? ?? execMode;
    final rcLogsRaw = raw['remoteControlLogs'];
    final rcLogs = rcLogsRaw is List
        ? rcLogsRaw.whereType<String>().toList()
        : const <String>[];
    final hubLogsRaw = raw['hubLogs'];
    final hubLogs = hubLogsRaw is List
        ? hubLogsRaw.whereType<String>().toList()
        : const <String>[];
    final rcDeviceRaw = (raw['remoteControlDeviceName'] as String?)?.trim();
    final safMountsRaw = raw['safMounts'];
    final safMounts = safMountsRaw is List
        ? [
            for (final item in safMountsRaw)
              if (item is Map)
                SafMountInfo.fromMap(item),
          ]
        : const <SafMountInfo>[];
    return RuntimeStatus(
      phase: RuntimePhase.parse(raw['phase']),
      abi: raw['abi'] as String? ?? 'unknown',
      appineSupported: raw['appineSupported'] == true,
      appineBundled: raw['appineBundled'] == true,
      appineRootfsBundled: raw['appineRootfsBundled'] == true,
      appineInstalled: appineInst,
      appineVersion: raw['appineVersion'] as String?,
      appineBinPath: raw['appineBinPath'] as String?,
      appineStorePath: raw['appineStorePath'] as String?,
      nativeSupported: raw['nativeSupported'] == true,
      nativeInstalled: nativeInst,
      nativeVersion: raw['nativeVersion'] as String?,
      prootSupported: raw['prootSupported'] == true,
      prootBundled: raw['prootBundled'] == true,
      prootInstalled: prootInst,
      prootAvailable: prootInst,
      prootVersion: raw['prootVersion'] as String?,
      preferredBackend: prefBackend,
      preferProot: preferProot || prefBackend == 'proot',
      executionMode: execMode,
      installedVersion: raw['installedVersion'] as String?,
      workspacePath: raw['workspacePath'] as String?,
      homePath: raw['homePath'] as String?,
      binPath: raw['binPath'] as String?,
      prootBinPath: raw['prootBinPath'] as String?,
      prootLoaderPath: raw['prootLoaderPath'] as String?,
      prootLoader32Path: raw['prootLoader32Path'] as String?,
      prootLibPath: raw['prootLibPath'] as String?,
      prootRootfsPath: raw['prootRootfsPath'] as String?,
      phoneStorageEnabled: raw['phoneStorageEnabled'] == true,
      maintenanceModeEnabled: raw['maintenanceModeEnabled'] == true,
      phoneStorageGranted: raw['phoneStorageGranted'] == true,
      phoneStorageMounted: raw['phoneStorageMounted'] == true,
      phoneStoragePath:
          raw['phoneStoragePath'] as String? ?? '/storage/emulated/0',
      safBridgePort: (raw['safBridgePort'] as num?)?.toInt(),
      safBridgeToken: raw['safBridgeToken'] as String?,
      safMounts: safMounts,
      port: (raw['port'] as num?)?.toInt(),
      token: raw['token'] as String?,
      error: raw['error'] as String?,
      authMode: raw['authMode'] as String? ?? 'oauth',
      oauthLoggedIn: raw['oauthLoggedIn'] == true,
      activeMainAgent: (raw['activeMainAgent'] as String?)?.trim() ?? '',
      remoteControlPhase: RemoteControlPhase.parse(raw['remoteControlPhase']),
      remoteControlConfirmed: raw['remoteControlConfirmed'] == true,
      remoteControlDeviceName:
          (rcDeviceRaw != null && rcDeviceRaw.isNotEmpty) ? rcDeviceRaw : null,
      remoteControlUrl: raw['remoteControlUrl'] as String?,
      remoteControlError: raw['remoteControlError'] as String?,
      remoteControlWarning: raw['remoteControlWarning'] as String?,
      remoteControlLogs: rcLogs,
      hubPhase: HubPhase.parse(raw['hubPhase']),
      hubPort: (raw['hubPort'] as num?)?.toInt(),
      hubUrl: raw['hubUrl'] as String?,
      hubError: raw['hubError'] as String?,
      hubWarning: raw['hubWarning'] as String?,
      hubLogs: hubLogs,
    );
  }

  final RuntimePhase phase;
  final String abi;
  final bool appineSupported;
  final bool appineBundled;
  final bool appineRootfsBundled;
  final bool appineInstalled;
  final String? appineVersion;
  final String? appineBinPath;
  final String? appineStorePath;
  final bool nativeSupported;
  final bool nativeInstalled;
  final String? nativeVersion;
  final bool prootSupported;
  final bool prootBundled;
  final bool prootInstalled;
  final bool prootAvailable;
  final String? prootVersion;
  final String preferredBackend;
  final bool preferProot;
  final String executionMode;
  final String? installedVersion;
  final String? workspacePath;
  final String? homePath;
  final String? binPath;
  final String? prootBinPath;
  final String? prootLoaderPath;
  final String? prootLoader32Path;
  final String? prootLibPath;
  final String? prootRootfsPath;
  final bool phoneStorageEnabled;
  final bool maintenanceModeEnabled;
  final bool phoneStorageGranted;
  final bool phoneStorageMounted;
  final String phoneStoragePath;
  final int? safBridgePort;
  final String? safBridgeToken;
  final List<SafMountInfo> safMounts;
  final int? port;
  final String? token;
  final String? error;
  final String authMode;
  final bool oauthLoggedIn;
  final String activeMainAgent;
  final RemoteControlPhase remoteControlPhase;
  final bool remoteControlConfirmed;
  final String? remoteControlDeviceName;
  final String? remoteControlUrl;
  final String? remoteControlError;
  final String? remoteControlWarning;
  final List<String> remoteControlLogs;
  final HubPhase hubPhase;
  final int? hubPort;
  final String? hubUrl;
  final String? hubError;
  final String? hubWarning;
  final List<String> hubLogs;

  bool get isRunning =>
      phase == RuntimePhase.running && port != null && token != null;

  bool get isRemoteControlRunning =>
      remoteControlPhase == RemoteControlPhase.running;

  bool get isRemoteControlConfirmed =>
      isRemoteControlRunning && remoteControlConfirmed;

  bool get isHubRunning => hubPhase == HubPhase.running;

  bool get isAnyLocalBackendSupported =>
      appineSupported || nativeSupported || prootSupported;

  bool get isAnyBackendInstalled =>
      appineInstalled ||
      nativeInstalled ||
      prootInstalled ||
      phase == RuntimePhase.installed ||
      phase == RuntimePhase.running;

  String get executionModeDisplayLabel => switch (executionMode) {
    'appine' => 'Appine Debian 13',
    'proot' => 'PRoot Ubuntu',
    _ => tr('原生 Bionic', 'Native Bionic'),
  };
}

class RuntimeUpdateCheck {
  const RuntimeUpdateCheck({
    required this.latestVersion,
    required this.installedVersion,
    required this.platform,
    required this.updateAvailable,
  });

  factory RuntimeUpdateCheck.fromMap(Map<Object?, Object?> raw) =>
      RuntimeUpdateCheck(
        latestVersion: raw['latestVersion'] as String? ?? '',
        installedVersion: raw['installedVersion'] as String?,
        platform: raw['platform'] as String? ?? '',
        updateAvailable: raw['updateAvailable'] == true,
      );

  final String latestVersion;
  final String? installedVersion;
  final String platform;
  final bool updateAvailable;
}

sealed class RuntimeEvent {
  const RuntimeEvent();

  static RuntimeEvent? parse(Object? raw) {
    if (raw is! Map) return null;
    switch (raw['type']) {
      case 'status':
        final statusMap = raw['status'];
        if (statusMap is Map) {
          return RuntimeStatusEvent(RuntimeStatus.fromMap(statusMap));
        }
        return null;
      case 'progress':
        return RuntimeProgressEvent(
          RuntimeProgress(
            stage: raw['stage'] as String? ?? '',
            fraction: (raw['fraction'] as num?)?.toDouble() ?? 0.0,
            detail: raw['detail'] as String? ?? '',
          ),
        );
      case 'log':
        return RuntimeLogEvent(
          line: raw['line'] as String? ?? '',
          stream: raw['stream'] as String? ?? 'system',
        );
      case 'oauthUrl':
        final url = raw['url'] as String?;
        return url != null ? RuntimeOAuthUrlEvent(url) : null;
      case 'oauthDone':
        return RuntimeOAuthDoneEvent((raw['exitCode'] as num?)?.toInt() ?? -1);
      case 'pluginCmdLog':
        final opId = (raw['opId'] as String? ?? '').trim();
        final line = (raw['line'] as String? ?? '').trim();
        if (opId.isEmpty || line.isEmpty) return null;
        return RuntimePluginCmdLogEvent(
          opId: opId,
          stream: raw['stream'] as String? ?? 'stdout',
          line: line,
        );
      default:
        return null;
    }
  }
}

final class RuntimeStatusEvent extends RuntimeEvent {
  const RuntimeStatusEvent(this.status);
  final RuntimeStatus status;
}

final class RuntimeProgressEvent extends RuntimeEvent {
  const RuntimeProgressEvent(this.progress);
  final RuntimeProgress progress;
}

final class RuntimeLogEvent extends RuntimeEvent {
  const RuntimeLogEvent({required this.line, required this.stream});
  final String line;
  final String stream;
}

final class RuntimeOAuthUrlEvent extends RuntimeEvent {
  const RuntimeOAuthUrlEvent(this.url);
  final String url;
}

final class RuntimeOAuthDoneEvent extends RuntimeEvent {
  const RuntimeOAuthDoneEvent(this.exitCode);
  final int exitCode;
}

final class RuntimePluginCmdLogEvent extends RuntimeEvent {
  const RuntimePluginCmdLogEvent({
    required this.opId,
    required this.stream,
    required this.line,
  });

  final String opId;
  final String stream;
  final String line;
}
