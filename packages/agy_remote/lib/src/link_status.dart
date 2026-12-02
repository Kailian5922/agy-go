enum HostLinkPhase {
  idle,
  connecting,
  connected,
  reconnecting,
  failed,
}

class HostLinkStatus {
  const HostLinkStatus({
    required this.phase,
    this.detail,
    this.error,
  });

  static const idle = HostLinkStatus(phase: HostLinkPhase.idle);

  final HostLinkPhase phase;
  final String? detail;
  final String? error;

  bool get isConnected => phase == HostLinkPhase.connected;

  HostLinkStatus copyWith({
    HostLinkPhase? phase,
    String? detail,
    String? error,
  }) => HostLinkStatus(
    phase: phase ?? this.phase,
    detail: detail ?? this.detail,
    error: error ?? this.error,
  );

  @override
  bool operator ==(Object other) =>
      other is HostLinkStatus &&
      other.phase == phase &&
      other.detail == detail &&
      other.error == error;

  @override
  int get hashCode => Object.hash(phase, detail, error);
}
