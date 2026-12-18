// Per-session config persistence (LRU), 3-state controls projection,
// bypass permission safety boundary, and stderr secret redaction.
//
// Inspired by DSH Go's AcpConfig / AgentChatControls / session-modes design:
// - Remembers `{mode, model, effort}` per sessionId (LRU up to 200 entries)
//   and restores them in strict `mode -> model -> thought_level` order.
// - Projects chat controls cleanly across three distinct stages:
//   `active` (live RPC session), `asleep` (saved session with per-session
//   pending mode, never borrowing global defaults), and `fresh` (virtual new
//   chat using learned catalog + global defaults).
// - Enforces a hard safety boundary so interactive user-question / plan-exit
//   tools are NEVER silently auto-approved even under `alwaysProceed`.

import 'dart:collection';
import 'dart:convert';

import 'package:acp_client/acp_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../share/conversation_export.dart';
import 'chat_state.dart';
import 'settings_state.dart';

/// Persisted per-session control preferences (`mode`, `model`, `thoughtLevel`).
@immutable
class SessionConfigRecord {
  const SessionConfigRecord({
    this.modeId,
    this.modelId,
    this.thoughtLevel,
    this.updatedAtMs = 0,
  });

  factory SessionConfigRecord.fromJson(Map<String, Object?> json) {
    final mode = json['modeId'];
    final model = json['modelId'];
    final thought = json['thoughtLevel'];
    final updated = json['updatedAtMs'];
    return SessionConfigRecord(
      modeId: mode is String && mode.trim().isNotEmpty ? mode.trim() : null,
      modelId: model is String && model.trim().isNotEmpty ? model.trim() : null,
      thoughtLevel: thought is String && thought.trim().isNotEmpty
          ? thought.trim()
          : null,
      updatedAtMs: updated is num ? updated.toInt() : 0,
    );
  }

  final String? modeId;
  final String? modelId;
  final String? thoughtLevel;
  final int updatedAtMs;

  bool get isEmpty =>
      (modeId == null || modeId!.isEmpty) &&
      (modelId == null || modelId!.isEmpty) &&
      (thoughtLevel == null || thoughtLevel!.isEmpty);

  SessionConfigRecord copyWith({
    String? modeId,
    String? modelId,
    String? thoughtLevel,
    int? updatedAtMs,
  }) => SessionConfigRecord(
    modeId: modeId ?? this.modeId,
    modelId: modelId ?? this.modelId,
    thoughtLevel: thoughtLevel ?? this.thoughtLevel,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    if (modeId != null) 'modeId': modeId,
    if (modelId != null) 'modelId': modelId,
    if (thoughtLevel != null) 'thoughtLevel': thoughtLevel,
    'updatedAtMs': updatedAtMs,
  };

  @override
  bool operator ==(Object other) =>
      other is SessionConfigRecord &&
      other.modeId == modeId &&
      other.modelId == modelId &&
      other.thoughtLevel == thoughtLevel &&
      other.updatedAtMs == updatedAtMs;

  @override
  int get hashCode => Object.hash(modeId, modelId, thoughtLevel, updatedAtMs);
}

/// Ordered restore step computed from a saved [SessionConfigRecord].
enum SessionRestoreKind { mode, model, thoughtLevel }

@immutable
class SessionRestoreStep {
  const SessionRestoreStep({
    required this.kind,
    required this.value,
    this.configId,
  });

  final SessionRestoreKind kind;
  final String value;

  /// ACP config option ID (for [SessionRestoreKind.model] / [SessionRestoreKind.thoughtLevel]).
  final String? configId;

  @override
  bool operator ==(Object other) =>
      other is SessionRestoreStep &&
      other.kind == kind &&
      other.value == value &&
      other.configId == configId;

  @override
  int get hashCode => Object.hash(kind, value, configId);
}

/// LRU memory of per-session `{mode, model, thoughtLevel}` selections.
///
/// Keeps at most [maxEntries] (default 200) sessions in MRU order and supports
/// compact JSON serialization for `SharedPreferences` persistence.
class SessionConfigMemory {
  SessionConfigMemory({this.maxEntries = 200});

  static const prefsKey = 'agy.sessionConfigMemory.v1';

  final int maxEntries;
  final LinkedHashMap<String, SessionConfigRecord> _entries =
      LinkedHashMap<String, SessionConfigRecord>();

  int get length => _entries.length;

  Iterable<String> get sessionIds => _entries.keys;

  SessionConfigRecord? get(String sessionId) {
    final key = sessionId.trim();
    if (key.isEmpty) return null;
    final rec = _entries.remove(key);
    if (rec != null) {
      _entries[key] = rec;
    }
    return rec;
  }

  /// Records any non-empty subset of `{modeId, modelId, thoughtLevel}` for
  /// [sessionId], refreshing its LRU recency and evicting oldest entries above
  /// [maxEntries].
  SessionConfigRecord? remember(
    String sessionId, {
    String? modeId,
    String? modelId,
    String? thoughtLevel,
    int? nowMs,
  }) {
    final key = sessionId.trim();
    if (key.isEmpty) return null;
    final cleanMode = modeId?.trim();
    final cleanModel = modelId?.trim();
    final cleanThought = thoughtLevel?.trim();
    if ((cleanMode == null || cleanMode.isEmpty) &&
        (cleanModel == null || cleanModel.isEmpty) &&
        (cleanThought == null || cleanThought.isEmpty)) {
      return _entries[key];
    }

    final existing = _entries.remove(key) ?? const SessionConfigRecord();
    final merged = existing.copyWith(
      modeId: (cleanMode != null && cleanMode.isNotEmpty) ? cleanMode : null,
      modelId: (cleanModel != null && cleanModel.isNotEmpty)
          ? cleanModel
          : null,
      thoughtLevel: (cleanThought != null && cleanThought.isNotEmpty)
          ? cleanThought
          : null,
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    _entries[key] = merged;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return merged;
  }

  void remove(String sessionId) {
    _entries.remove(sessionId.trim());
  }

  void clear() {
    _entries.clear();
  }

  /// Serializes entries in LRU -> MRU order so restoring preserves eviction order.
  String serialize() {
    final ordered = <Map<String, Object?>>[
      for (final e in _entries.entries)
        <String, Object?>{'sid': e.key, ...e.value.toJson()},
    ];
    return jsonEncode(<String, Object?>{'v': 1, 'items': ordered});
  }

  /// Loads persisted records from [rawJson] without clobbering newer in-memory
  /// entries already recorded during the current app run.
  void restoreFromJson(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return;
      final items = decoded['items'];
      if (items is! List) return;
      final restored = <String, SessionConfigRecord>{};
      for (final raw in items) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final sid = map['sid'];
        if (sid is! String || sid.trim().isEmpty) continue;
        final rec = SessionConfigRecord.fromJson(map);
        if (rec.isEmpty) continue;
        restored[sid.trim()] = rec;
      }
      // Keep already-recorded in-memory entries on top (higher priority / newer).
      for (final existing in _entries.entries) {
        restored.remove(existing.key);
        restored[existing.key] = existing.value;
      }
      _entries
        ..clear()
        ..addAll(restored);
      while (_entries.length > maxEntries) {
        _entries.remove(_entries.keys.first);
      }
    } catch (_) {
      // Ignore malformed persisted payload cleanly.
    }
  }

  /// Computes the strictly ordered restore sequence (`mode -> model -> thought_level`)
  /// filtered against currently advertised options so invalid or already-active
  /// values are skipped without emitting unnecessary RPCs.
  static List<SessionRestoreStep> planOrderedRestore({
    required SessionConfigRecord saved,
    AcpSessionModeState? modes,
    List<AcpConfigOption> configOptions = const [],
  }) {
    final steps = <SessionRestoreStep>[];

    // 1. Mode first (switching mode may influence available models/options).
    final desiredMode = saved.modeId?.trim();
    if (desiredMode != null && desiredMode.isNotEmpty && modes != null) {
      final supported = modes.availableModes.any((m) => m.id == desiredMode);
      if (supported && modes.currentModeId != desiredMode) {
        steps.add(
          SessionRestoreStep(kind: SessionRestoreKind.mode, value: desiredMode),
        );
      }
    }

    // 2. Model second (switching model can change available thought_level values).
    final desiredModel = saved.modelId?.trim();
    final modelOpt = configOptions.where((o) => o.isModelOption).firstOrNull;
    var modelWillChange = false;
    if (desiredModel != null && desiredModel.isNotEmpty && modelOpt != null) {
      final supported =
          modelOpt.options.isEmpty ||
          modelOpt.options.any((v) => v.value == desiredModel);
      if (supported && modelOpt.currentValue?.toString() != desiredModel) {
        modelWillChange = true;
        steps.add(
          SessionRestoreStep(
            kind: SessionRestoreKind.model,
            value: desiredModel,
            configId: modelOpt.id,
          ),
        );
      }
    }

    // 3. Thought level / effort last (validated against current options, or
    //    deferred for re-validation after the model switch returns new options).
    final desiredThought = saved.thoughtLevel?.trim();
    final thoughtOpt = configOptions
        .where((o) => o.isThoughtLevelOption)
        .firstOrNull;
    if (desiredThought != null && desiredThought.isNotEmpty) {
      if (thoughtOpt != null) {
        final supported =
            thoughtOpt.options.isEmpty ||
            thoughtOpt.options.any((v) => v.value == desiredThought);
        if (supported &&
            (modelWillChange ||
                thoughtOpt.currentValue?.toString() != desiredThought)) {
          steps.add(
            SessionRestoreStep(
              kind: SessionRestoreKind.thoughtLevel,
              value: desiredThought,
              configId: thoughtOpt.id,
            ),
          );
        }
      } else if (modelWillChange) {
        // The target model may expose a thought_level selector after switching.
        steps.add(
          SessionRestoreStep(
            kind: SessionRestoreKind.thoughtLevel,
            value: desiredThought,
          ),
        );
      }
    }

    return steps;
  }
}

/// Three-state lifecycle of the chat controls bar (mode / model / effort).
enum ChatControlsStage {
  /// Connected to a live ACP session (either active conversation or warm draft).
  active,

  /// Viewing a saved session whose ACP session is not currently live/awake.
  /// Shows session-scoped pending selections without borrowing global defaults.
  asleep,

  /// Virtual new chat with no session ID yet; uses learned catalog + global defaults.
  fresh,
}

/// Unified 3-state projection for the mode / model / effort controls bar.
@immutable
class ChatControlsSnapshot {
  const ChatControlsSnapshot({
    required this.stage,
    required this.learned,
    this.sessionId,
    this.effectiveModeId,
    this.effectiveModelId,
    this.effectiveThoughtLevel,
    this.pendingModeId,
    this.availableModes = const [],
    this.modelOption,
    this.thoughtLevelOption,
  });

  final ChatControlsStage stage;

  /// True once the model/config catalog has been learned from ACP or disk cache.
  final bool learned;
  final String? sessionId;
  final String? effectiveModeId;
  final String? effectiveModelId;
  final String? effectiveThoughtLevel;

  /// Per-session pending mode queued while [stage] is [ChatControlsStage.asleep].
  final String? pendingModeId;
  final List<AcpSessionMode> availableModes;
  final AcpConfigOption? modelOption;
  final AcpConfigOption? thoughtLevelOption;

  bool get isActive => stage == ChatControlsStage.active;
  bool get isAsleep => stage == ChatControlsStage.asleep;
  bool get isFresh => stage == ChatControlsStage.fresh;

  @override
  bool operator ==(Object other) =>
      other is ChatControlsSnapshot &&
      other.stage == stage &&
      other.learned == learned &&
      other.sessionId == sessionId &&
      other.effectiveModeId == effectiveModeId &&
      other.effectiveModelId == effectiveModelId &&
      other.effectiveThoughtLevel == effectiveThoughtLevel &&
      other.pendingModeId == pendingModeId &&
      listEquals(other.availableModes, availableModes) &&
      other.modelOption == modelOption &&
      other.thoughtLevelOption == thoughtLevelOption;

  @override
  int get hashCode => Object.hash(
    stage,
    learned,
    sessionId,
    effectiveModeId,
    effectiveModelId,
    effectiveThoughtLevel,
    pendingModeId,
    Object.hashAll(availableModes),
    modelOption,
    thoughtLevelOption,
  );
}

/// Pure 3-state projection resolving what the composer controls should display.
///
/// - [ChatControlsStage.active]: live RPC session (`activeRpcSessionId != null`).
///   Uses live transcript modes & configOptions directly.
/// - [ChatControlsStage.asleep]: saved session (`sessionId != null`) whose RPC
///   session is still loading or disconnected. Uses ONLY session-scoped saved or
///   pending values—never silently borrows global defaults onto an asleep session.
/// - [ChatControlsStage.fresh]: virtual new chat (`sessionId == null && draftSessionId == null`).
///   Uses the learned catalog plus global user preferences (`preferredModelId`,
///   `preferredThoughtLevel`, `defaultAgentMode`).
ChatControlsSnapshot resolveChatControlsSnapshot({
  required String? sessionId,
  required String? draftSessionId,
  required bool isLoadingSession,
  required AcpSessionModeState? modes,
  required List<AcpConfigOption> configOptions,
  required AgyAgentMode? sessionAgentMode,
  required AgyAgentMode defaultAgentMode,
  required String? preferredModelId,
  required String? preferredThoughtLevel,
  SessionConfigRecord? savedSessionConfig,
}) {
  final modelOpt = configOptions.where((o) => o.isModelOption).firstOrNull;
  final thoughtOpt = configOptions
      .where((o) => o.isThoughtLevelOption)
      .firstOrNull;
  final learned = configOptions.isNotEmpty || modes != null;
  final availableModes = modes?.availableModes ?? const <AcpSessionMode>[];

  final hasSession = sessionId != null && sessionId.isNotEmpty;
  final hasDraft = draftSessionId != null && draftSessionId.isNotEmpty;

  // Stage 1: Saved session that is not yet live/awake.
  if (hasSession && isLoadingSession) {
    final pendingMode = savedSessionConfig?.modeId ?? sessionAgentMode?.name;
    return ChatControlsSnapshot(
      stage: ChatControlsStage.asleep,
      learned: learned,
      sessionId: sessionId,
      effectiveModeId: modes?.currentModeId ?? savedSessionConfig?.modeId,
      effectiveModelId:
          modelOpt?.currentValue?.toString() ?? savedSessionConfig?.modelId,
      effectiveThoughtLevel:
          thoughtOpt?.currentValue?.toString() ??
          savedSessionConfig?.thoughtLevel,
      pendingModeId: pendingMode,
      availableModes: availableModes,
      modelOption: modelOpt,
      thoughtLevelOption: thoughtOpt,
    );
  }

  // Stage 2: Active live RPC session (real session or pre-warmed draft).
  if (hasSession || hasDraft) {
    return ChatControlsSnapshot(
      stage: ChatControlsStage.active,
      learned: learned,
      sessionId: sessionId ?? draftSessionId,
      effectiveModeId:
          modes?.currentModeId ??
          sessionAgentMode?.name ??
          savedSessionConfig?.modeId,
      effectiveModelId:
          modelOpt?.currentValue?.toString() ?? savedSessionConfig?.modelId,
      effectiveThoughtLevel:
          thoughtOpt?.currentValue?.toString() ??
          savedSessionConfig?.thoughtLevel,
      availableModes: availableModes,
      modelOption: modelOpt,
      thoughtLevelOption: thoughtOpt,
    );
  }

  // Stage 3: Fresh virtual new chat (uses learned catalog + global defaults).
  return ChatControlsSnapshot(
    stage: ChatControlsStage.fresh,
    learned: learned,
    effectiveModeId:
        modes?.currentModeId ??
        sessionAgentMode?.name ??
        defaultAgentMode.name,
    effectiveModelId: modelOpt?.currentValue?.toString() ?? preferredModelId,
    effectiveThoughtLevel:
        thoughtOpt?.currentValue?.toString() ?? preferredThoughtLevel,
    availableModes: availableModes,
    modelOption: modelOpt,
    thoughtLevelOption: thoughtOpt,
  );
}

/// Riverpod provider projecting the 3-state controls snapshot for the current chat.
final chatControlsProvider = Provider.autoDispose<ChatControlsSnapshot>((ref) {
  final chat = ref.watch(
    chatProvider.select(
      (c) => (
        sessionId: c.sessionId,
        draftSessionId: c.draftSessionId,
        isLoadingSession: c.isLoadingSession,
        modes: c.transcript.modes,
        configOptions: c.transcript.configOptions,
        sessionAgentMode: c.sessionAgentMode,
      ),
    ),
  );
  final settings = ref.watch(
    settingsProvider.select(
      (s) => (
        agentMode: s.agentMode,
        preferredModelId: s.preferredModelId,
        preferredThoughtLevel: s.preferredThoughtLevel,
      ),
    ),
  );
  final saved = chat.sessionId != null
      ? ref
            .read(chatProvider.notifier)
            .savedSessionConfigFor(chat.sessionId!)
      : null;

  return resolveChatControlsSnapshot(
    sessionId: chat.sessionId,
    draftSessionId: chat.draftSessionId,
    isLoadingSession: chat.isLoadingSession,
    modes: chat.modes,
    configOptions: chat.configOptions,
    sessionAgentMode: chat.sessionAgentMode,
    defaultAgentMode: settings.agentMode,
    preferredModelId: settings.preferredModelId,
    preferredThoughtLevel: settings.preferredThoughtLevel,
    savedSessionConfig: saved,
  );
});

/// Interactive tool names that require explicit human input or plan confirmation
/// and must NEVER be silently auto-approved even in `alwaysProceed` /
/// `allowAllForSession` (bypass) mode.
const Set<String> _nonAutoApprovableToolNames = {
  'askuserquestion',
  'ask_user_question',
  'ask_user',
  'askuser',
  'ask_question',
  'askquestion',
  'request_user_input',
  'requestuserinput',
  'user_input',
  'exitplanmode',
  'exit_plan_mode',
  'enterplanmode',
  'enter_plan_mode',
  'confirm_plan',
  'approve_plan',
  'plan_approval',
};

/// Returns `false` when [toolCall] is an interactive user-question, plan-exit,
/// or mode-switch prompt that must ALWAYS surface to the user for explicit
/// decision—even when auto-approve / bypass permissions is enabled.
bool isAutoApprovableToolCall(AcpToolCall toolCall) {
  if (toolCall.kind == AcpToolKind.switchMode) return false;
  final normalizedName = (toolCall.name ?? '').trim().toLowerCase();
  if (normalizedName.isNotEmpty &&
      _nonAutoApprovableToolNames.contains(normalizedName)) {
    return false;
  }
  final normalizedTitle = toolCall.title.trim().toLowerCase();
  if (normalizedTitle.isNotEmpty &&
      _nonAutoApprovableToolNames.contains(normalizedTitle)) {
    return false;
  }
  if (normalizedName.contains('ask_user') ||
      normalizedName.contains('askuser') ||
      normalizedName.contains('exit_plan') ||
      normalizedName.contains('exitplan') ||
      normalizedName.contains('request_user_input')) {
    return false;
  }
  return true;
}

/// Redacts explicit runtime secret literals (such as `GEMINI_API_KEY`) as well
/// as standard token/key patterns from CLI stderr and diagnostic log lines.
String redactSensitiveStderrLine(
  String line, {
  Iterable<String> extraSecrets = const [],
}) {
  if (line.isEmpty) return line;
  var out = line;
  for (final secret in extraSecrets) {
    final trimmed = secret.trim();
    if (trimmed.length >= 6 && out.contains(trimmed)) {
      out = out.replaceAll(trimmed, '[REDACTED_SECRET]');
    }
  }
  return ConversationExport.redactSecrets(out);
}
