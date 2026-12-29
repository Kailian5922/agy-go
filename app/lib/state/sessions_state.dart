import 'dart:async';
import 'dart:convert';

import 'package:acp_client/acp_client.dart';
import 'package:agy_remote/agy_remote.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'runtime_state.dart';
import 'workspaces_state.dart';

/// Derives a concise human-readable title (Chinese or English) from a user's
/// opening prompt, stripping fenced code blocks, URLs, markdown syntax, and
/// boilerplate greetings while keeping manual renames untouched.
String deriveAutoSessionTitle(String rawPrompt) {
  var text = rawPrompt.trim();
  if (text.isEmpty) return '';
  // Remove fenced code blocks first so stack traces / code don't become titles.
  text = text.replaceAll(RegExp(r'```[\s\S]*?```'), ' ');
  // Remove markdown URLs `[label](url)` -> `label`, and bare URLs.
  text = text.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\(https?://[^\)]+\)'),
    (m) => m.group(1) ?? '',
  );
  text = text.replaceAll(RegExp(r'https?://\S+'), ' ');
  // Pick the first meaningful line.
  final lines = text
      .split(RegExp(r'\r?\n'))
      .map((l) => l.replaceFirst(RegExp(r'^\s*(?:[#>\-*+]+|\d+\.)\s*'), '').trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return '';
  var candidate = lines.first
      .replaceAll(RegExp(r'[`*_~]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Trim common conversational filler prefixes only when substantive text follows.
  final prefixRe = RegExp(
    r'^(?:你好[，,！!。.\s]*|请问一下[，,：:\s]*|请问[，,：:\s]*|麻烦帮我|麻烦你帮我|麻烦|请帮我|帮我|能不能帮我|可以帮我|请你|please\s+help\s+me\s+|can\s+you\s+|could\s+you\s+|please\s+)',
    caseSensitive: false,
  );
  for (var i = 0; i < 2; i++) {
    final stripped = candidate.replaceFirst(prefixRe, '').trim();
    if (stripped.length >= 2) {
      candidate = stripped;
    } else {
      break;
    }
  }
  candidate = candidate.replaceFirst(RegExp(r'[。？?！!，,；;：:\s]+$'), '').trim();
  if (candidate.isEmpty) return '';

  final cjkCount = RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF]').allMatches(candidate).length;
  final maxLen = cjkCount >= 2 ? 22 : 38;
  if (candidate.length <= maxLen) return candidate;
  return '${candidate.substring(0, maxLen).trimRight()}…';
}

class SessionsState {
  const SessionsState({
    this.sessions = const [],
    this.currentSessionId,
    this.loading = false,
    this.error,
    this.pinnedIds = const [],
    this.archivedIds = const [],
    this.deletedIds = const [],
    this.customTitles = const {},
    this.autoTitles = const {},
    this.sessionWorkspaces = const {},
    this.sessionCreatedAt = const {},
  });

  final List<AcpSessionInfo> sessions;
  final String? currentSessionId;
  final bool loading;
  final String? error;
  final List<String> pinnedIds;
  final List<String> archivedIds;

  /// Persisted deleted session IDs so conversations stay deleted across restarts
  /// even when an ACP engine does not advertise `session/delete`.
  final List<String> deletedIds;
  final Map<String, String> customTitles;

  /// Persisted locally derived titles used only when no manual rename or
  /// non-generic server title is present.
  final Map<String, String> autoTitles;

  /// Persisted `sessionId -> normalized workspace cwd` mapping so every
  /// conversation reliably matches its owning workspace scope.
  final Map<String, String> sessionWorkspaces;

  /// Persisted first-seen / creation timestamp per session for `创建时间` sorting.
  final Map<String, DateTime> sessionCreatedAt;

  AcpSessionInfo? get currentSession {
    final id = currentSessionId;
    if (id == null) return null;
    for (final s in sessions) {
      if (s.sessionId == id) return s;
    }
    return null;
  }

  String displayTitle(AcpSessionInfo s) {
    final custom = customTitles[s.sessionId]?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    final raw = s.title?.trim();
    if (raw != null &&
        raw.isNotEmpty &&
        !SessionsController.isUntitledRawTitle(raw)) {
      return raw;
    }
    final auto = autoTitles[s.sessionId]?.trim();
    if (auto != null && auto.isNotEmpty) return auto;
    if (raw != null && raw.isNotEmpty) return raw;
    return tr('新对话', 'New Chat');
  }

  String effectiveCwdOf(AcpSessionInfo s) {
    final live = s.cwd.trim();
    if (live.isNotEmpty) return normalizeWorkspacePath(live);
    final saved = sessionWorkspaces[s.sessionId]?.trim() ?? '';
    return saved.isEmpty ? '' : normalizeWorkspacePath(saved);
  }

  bool isPinned(String id) => pinnedIds.contains(id);
  bool isArchived(String id) => archivedIds.contains(id);
  bool isDeleted(String id) => deletedIds.contains(id);

  SessionsState copyWith({
    List<AcpSessionInfo>? sessions,
    String? currentSessionId,
    bool clearCurrent = false,
    bool? loading,
    String? error,
    bool clearError = false,
    List<String>? pinnedIds,
    List<String>? archivedIds,
    List<String>? deletedIds,
    Map<String, String>? customTitles,
    Map<String, String>? autoTitles,
    Map<String, String>? sessionWorkspaces,
    Map<String, DateTime>? sessionCreatedAt,
  }) => SessionsState(
    sessions: sessions ?? this.sessions,
    currentSessionId: clearCurrent
        ? null
        : (currentSessionId ?? this.currentSessionId),
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    pinnedIds: pinnedIds ?? this.pinnedIds,
    archivedIds: archivedIds ?? this.archivedIds,
    deletedIds: deletedIds ?? this.deletedIds,
    customTitles: customTitles ?? this.customTitles,
    autoTitles: autoTitles ?? this.autoTitles,
    sessionWorkspaces: sessionWorkspaces ?? this.sessionWorkspaces,
    sessionCreatedAt: sessionCreatedAt ?? this.sessionCreatedAt,
  );
}

class SessionsController extends Notifier<SessionsState> {
  static const _maxListPages = 10;
  static const _maxCachedSessions = 150;
  static const _maxUnregisteredWsQueries = 6;
  static const _globalListTimeout = Duration(seconds: 45);
  static const _workspaceListTimeout = Duration(seconds: 12);

  String _prefsKey = '';
  int _metaGen = 0;
  int _refreshSeq = 0;
  Future<void> _metaReady = Future.value();
  final Map<String, SessionsState> _hostCache = {};
  final Set<String> _createdInMemory = {};
  bool _refreshInFlight = false;
  HostConnection? _inFlightConn;
  HostConnection? _scheduledConn;
  bool _liveLoadedForConn = false;
  Set<String> _queriedWsPaths = {};

  @override
  SessionsState build() {
    final host = ref.watch(hostsProvider.select((h) => h.active));
    final key = 'agy.sessions.meta.${host.kind.name}.${host.id}';
    if (_prefsKey != key) {
      _createdInMemory.clear();
    }
    _prefsKey = key;
    final metaGen = ++_metaGen;
    _refreshSeq++;
    _refreshInFlight = false;
    _inFlightConn = null;
    _scheduledConn = null;
    _liveLoadedForConn = false;
    _queriedWsPaths = {};
    _metaReady = _loadMeta(key, metaGen);

    // Re-query sessions when workspaces gain new paths without canceling an
    // already in-flight or scheduled startup refresh or duplicating `session/list`.
    ref.listen<(bool, String)>(
      workspacesProvider.select(
        (w) => (w.loaded, w.workspaces.map((e) => e.path).join('|')),
      ),
      (prev, next) {
        if (prev == null || prev == next) return;
        final conn = ref.read(activeConnectionProvider).value;
        if (conn == null) return;
        if ((_refreshInFlight && identical(_inFlightConn, conn)) ||
            identical(_scheduledConn, conn)) {
          // `_refreshFor` reads `workspacesProvider` after global `session/list`
          // completes, so newly hydrated workspaces are picked up automatically.
          return;
        }
        final currentPaths = <String>{
          for (final ws in ref.read(workspacesProvider).workspaces)
            if (normalizeWorkspacePath(ws.path).isNotEmpty)
              normalizeWorkspacePath(ws.path),
        };
        if (_liveLoadedForConn && currentPaths.every(_queriedWsPaths.contains)) {
          return;
        }
        unawaited(_refreshFor(conn));
      },
    );

    final cached = _hostCache[key];
    final conn = ref.watch(activeConnectionProvider.select((a) => a.value));
    if (conn == null || !conn.initResult.capabilities.canListSessions) {
      return cached != null
          ? cached.copyWith(loading: false)
          : const SessionsState();
    }
    _scheduledConn = conn;
    Future<void>.microtask(() {
      if (identical(_scheduledConn, conn)) {
        _scheduledConn = null;
      }
      if (ref.mounted &&
          _metaGen == metaGen &&
          _prefsKey == key &&
          identical(ref.read(activeConnectionProvider).value, conn) &&
          !(_refreshInFlight && identical(_inFlightConn, conn))) {
        unawaited(_refreshFor(conn));
      }
    });
    return cached != null
        ? cached.copyWith(loading: true, clearError: true)
        : const SessionsState(loading: true);
  }

  void _setState(SessionsState next) {
    state = next;
    if (_prefsKey.isNotEmpty) {
      _hostCache[_prefsKey] = next;
    }
  }

  Future<void> _loadMeta(String key, int expectedGen) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null ||
          raw.isEmpty ||
          !ref.mounted ||
          _prefsKey != key ||
          _metaGen != expectedGen) {
        return;
      }
      final map = jsonDecode(raw) as Map<String, Object?>;
      final deleted =
          (map['deleted'] as List?)?.whereType<String>().toList() ?? const [];
      final deletedSet = {...deleted, ...state.deletedIds};
      final filteredSessions = deletedSet.isEmpty
          ? state.sessions
          : state.sessions
                .where((s) => !deletedSet.contains(s.sessionId))
                .toList();
      final clearCurrent =
          state.currentSessionId != null &&
          deletedSet.contains(state.currentSessionId);

      // Hydrate disk-cached session summaries on cold launch so the drawer renders
      // instantly (<50ms) instead of blocking on a skeleton during Appine cold boot.
      final diskCachedSessions = <AcpSessionInfo>[];
      final rawCached = map['cachedSessions'];
      if (rawCached is List) {
        for (final item in rawCached) {
          if (item is! Map) continue;
          final sid = item['id']?.toString().trim() ?? '';
          if (sid.isEmpty || deletedSet.contains(sid)) continue;
          final rawCwd = item['cwd']?.toString().trim() ?? '';
          final title = item['title']?.toString();
          final rawUpdated = item['updatedAt']?.toString();
          diskCachedSessions.add(
            AcpSessionInfo(
              sessionId: sid,
              cwd: rawCwd.isEmpty ? '' : normalizeWorkspacePath(rawCwd),
              title: title,
              updatedAt: rawUpdated != null ? DateTime.tryParse(rawUpdated) : null,
            ),
          );
        }
      }

      final hydratedSessions = _liveLoadedForConn || diskCachedSessions.isEmpty
          ? filteredSessions
          : () {
              final existingIds = {for (final s in filteredSessions) s.sessionId};
              return [
                ...filteredSessions,
                for (final s in diskCachedSessions)
                  if (!existingIds.contains(s.sessionId)) s,
              ];
            }();

      // Merge disk metadata with any mutations that happened before hydration
      // completed so neither disk data nor in-memory actions are lost.
      final diskWorkspaces = <String, String>{
        if (map['sessionWorkspaces'] is Map)
          for (final e in (map['sessionWorkspaces'] as Map).entries)
            if (e.key is String && e.value is String)
              e.key as String: normalizeWorkspacePath(e.value as String),
      };
      final diskCreatedAt = <String, DateTime>{
        if (map['sessionCreatedAt'] is Map)
          for (final e in (map['sessionCreatedAt'] as Map).entries)
            if (e.key is String && e.value is String)
              e.key as String: ?DateTime.tryParse(e.value as String),
      };
      final diskTitles = <String, String>{
        if (map['titles'] is Map)
          for (final e in (map['titles'] as Map).entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
      };
      final diskAutoTitles = <String, String>{
        if (map['autoTitles'] is Map)
          for (final e in (map['autoTitles'] as Map).entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
      };
      final diskPinned =
          (map['pinned'] as List?)?.whereType<String>().toList() ?? const [];
      final diskArchived =
          (map['archived'] as List?)?.whereType<String>().toList() ?? const [];

      _setState(
        state.copyWith(
          sessions: hydratedSessions,
          clearCurrent: clearCurrent,
          pinnedIds: [
            ...state.pinnedIds,
            for (final id in diskPinned)
              if (!state.pinnedIds.contains(id) && !deletedSet.contains(id)) id,
          ],
          archivedIds: [
            ...state.archivedIds,
            for (final id in diskArchived)
              if (!state.archivedIds.contains(id) && !deletedSet.contains(id))
                id,
          ],
          deletedIds: deletedSet.toList(),
          customTitles: {...diskTitles, ...state.customTitles},
          autoTitles: {...diskAutoTitles, ...state.autoTitles},
          sessionWorkspaces: {...diskWorkspaces, ...state.sessionWorkspaces},
          sessionCreatedAt: {...diskCreatedAt, ...state.sessionCreatedAt},
        ),
      );
    } catch (_) {}
  }

  Future<void> _saveMeta() async {
    final key = _prefsKey;
    final gen = _metaGen;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key || _metaGen != gen) return;
    // Encode the snapshot synchronously before awaiting SharedPreferences so a
    // concurrent host switch can never write Host B's state under Host A's key.
    final cachedSnapshot = [
      for (final s in state.sessions.take(_maxCachedSessions))
        {
          'id': s.sessionId,
          if (s.cwd.isNotEmpty) 'cwd': s.cwd,
          if (s.title != null && s.title!.isNotEmpty) 'title': s.title,
          if (s.updatedAt != null) 'updatedAt': s.updatedAt!.toIso8601String(),
        },
    ];
    final payload = jsonEncode({
      'pinned': state.pinnedIds,
      'archived': state.archivedIds,
      'deleted': state.deletedIds,
      'titles': state.customTitles,
      'autoTitles': state.autoTitles,
      'sessionWorkspaces': state.sessionWorkspaces,
      'sessionCreatedAt': {
        for (final e in state.sessionCreatedAt.entries)
          e.key: e.value.toIso8601String(),
      },
      'cachedSessions': cachedSnapshot,
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, payload);
    } catch (_) {}
  }

  Future<void> refresh() async {
    final conn = ref.read(activeConnectionProvider).value;
    if (conn == null) return;
    await _refreshFor(conn);
  }

  Future<List<AcpSessionInfo>> _listAllPages(
    HostConnection conn, {
    String? cwd,
    Duration timeout = _globalListTimeout,
  }) async {
    final collected = <AcpSessionInfo>[];
    String? cursor;
    for (var page = 0; page < _maxListPages; page++) {
      final res = await conn.client.listSessions(
        cwd: cwd,
        cursor: cursor,
        timeout: timeout,
      );
      collected.addAll(res.sessions);
      final next = res.nextCursor?.trim();
      if (next == null || next.isEmpty || next == cursor) break;
      cursor = next;
    }
    return collected;
  }

  bool _isTimeoutError(Object error) {
    if (error is TimeoutException) return true;
    final lower = error.toString().toLowerCase();
    return lower.contains('timed out') || lower.contains('deadline_exceeded');
  }

  Future<void> _refreshFor(HostConnection conn) async {
    final seq = ++_refreshSeq;
    final key = _prefsKey;
    _refreshInFlight = true;
    _inFlightConn = conn;
    // Wait for persisted sessionWorkspaces/deletedIds/pinnedIds before merging
    // or writing back to SharedPreferences (prevents wiping metadata on startup).
    await _metaReady;
    if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;

    if (!conn.initResult.capabilities.canListSessions) {
      _refreshInFlight = false;
      _setState(state.copyWith(loading: false, clearError: true));
      return;
    }
    _setState(state.copyWith(loading: true, clearError: true));
    try {
      final byId = <String, AcpSessionInfo>{};
      final deletedSet = state.deletedIds.toSet();
      void ingest(List<AcpSessionInfo> list, {String? fallbackCwd}) {
        for (final s in list) {
          if (deletedSet.contains(s.sessionId)) continue;
          final existing = byId[s.sessionId];
          final rawCwd = s.cwd.trim().isNotEmpty
              ? s.cwd.trim()
              : (existing?.cwd.trim().isNotEmpty == true
                    ? existing!.cwd.trim()
                    : (fallbackCwd ?? state.sessionWorkspaces[s.sessionId] ?? ''));
          final resolvedCwd = rawCwd.isEmpty
              ? ''
              : normalizeWorkspacePath(rawCwd);
          final resolvedTitle = s.title?.trim().isNotEmpty == true
              ? s.title
              : existing?.title;
          final resolvedUpdated = existing?.updatedAt == null
              ? s.updatedAt
              : (s.updatedAt == null
                    ? existing!.updatedAt
                    : (s.updatedAt!.isAfter(existing!.updatedAt!)
                          ? s.updatedAt
                          : existing.updatedAt));
          byId[s.sessionId] = AcpSessionInfo(
            sessionId: s.sessionId,
            cwd: resolvedCwd,
            title: resolvedTitle,
            updatedAt: resolvedUpdated,
          );
        }
      }

      List<AcpSessionInfo> buildMergedSnapshot() {
        // Re-check latest deletedIds in case deleteSession ran mid-refresh.
        final latestDeleted = state.deletedIds.toSet();
        final snapshot = Map<String, AcpSessionInfo>.from(byId)
          ..removeWhere((id, _) => latestDeleted.contains(id));

        // Preserve the active session and any session created in this runtime
        // session if `agy acp` has not flushed it onto disk yet.
        final keepIds = <String>{
          if (state.currentSessionId != null) state.currentSessionId!,
          ..._createdInMemory,
        };
        for (final s in state.sessions) {
          if (keepIds.contains(s.sessionId) &&
              !latestDeleted.contains(s.sessionId) &&
              !snapshot.containsKey(s.sessionId)) {
            snapshot[s.sessionId] = s;
          }
        }

        return snapshot.values.toList()
          ..sort((a, b) {
            final ta = a.updatedAt;
            final tb = b.updatedAt;
            if (ta == null && tb == null) return 0;
            if (ta == null) return 1;
            if (tb == null) return -1;
            return tb.compareTo(ta);
          });
      }

      bool publishSnapshot({required bool loading}) {
        final merged = buildMergedSnapshot();
        final nextWorkspaces = Map<String, String>.from(state.sessionWorkspaces);
        final nextCreatedAt = Map<String, DateTime>.from(state.sessionCreatedAt);
        var metaChanged = false;
        final observedNow = DateTime.now();
        for (final s in merged) {
          if (s.cwd.trim().isNotEmpty) {
            final norm = normalizeWorkspacePath(s.cwd);
            if (nextWorkspaces[s.sessionId] != norm) {
              nextWorkspaces[s.sessionId] = norm;
              metaChanged = true;
            }
          }
          if (!nextCreatedAt.containsKey(s.sessionId)) {
            nextCreatedAt[s.sessionId] = s.updatedAt ?? observedNow;
            metaChanged = true;
          }
        }
        final sessionsChanged =
            merged.length != state.sessions.length ||
            merged.indexed.any((e) {
              final cur = state.sessions[e.$1];
              return cur.sessionId != e.$2.sessionId ||
                  cur.title != e.$2.title ||
                  cur.cwd != e.$2.cwd ||
                  cur.updatedAt != e.$2.updatedAt;
            });
        _setState(
          state.copyWith(
            sessions: merged,
            sessionWorkspaces: nextWorkspaces,
            sessionCreatedAt: nextCreatedAt,
            loading: loading,
            clearError: true,
          ),
        );
        return metaChanged || sessionsChanged;
      }

      // 1. Global session listing (with 1 automatic retry on cold-boot timeout).
      List<AcpSessionInfo> globalSessions;
      try {
        globalSessions = await _listAllPages(conn, timeout: _globalListTimeout);
      } catch (e) {
        if (!_isTimeoutError(e) ||
            !ref.mounted ||
            seq != _refreshSeq ||
            _prefsKey != key) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;
        globalSessions = await _listAllPages(conn, timeout: _globalListTimeout);
      }
      if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;
      ingest(globalSessions);
      _liveLoadedForConn = true;

      // Progressive emission: show global conversations immediately instead of
      // keeping the drawer stuck in skeleton loading during per-workspace probes.
      var shouldSaveMeta = publishSnapshot(loading: false);

      // 2. Non-blocking per-workspace secondary discovery for registered
      // workspaces and a bounded set of historical workspace paths.
      final defaultNorm = normalizeWorkspacePath(conn.defaultCwd);
      final registeredPaths = <String>{
        for (final ws in ref.read(workspacesProvider).workspaces)
          if (normalizeWorkspacePath(ws.path).isNotEmpty)
            normalizeWorkspacePath(ws.path),
      };
      final wsPaths = <String>{};
      for (final p in registeredPaths) {
        if (globalSessions.isNotEmpty && p == defaultNorm) continue;
        wsPaths.add(p);
      }
      var extraCount = 0;
      for (final savedPath in state.sessionWorkspaces.values) {
        if (extraCount >= _maxUnregisteredWsQueries) break;
        final norm = normalizeWorkspacePath(savedPath);
        if (norm.isEmpty || wsPaths.contains(norm)) continue;
        if (globalSessions.isNotEmpty && norm == defaultNorm) continue;
        wsPaths.add(norm);
        extraCount++;
      }

      final beforeExtraCount = byId.length;
      var updatedExtra = false;
      for (final path in wsPaths) {
        if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;
        try {
          final wsSessions = await _listAllPages(
            conn,
            cwd: path,
            timeout: _workspaceListTimeout,
          );
          if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;
          if (wsSessions.isNotEmpty) {
            ingest(wsSessions, fallbackCwd: path);
            updatedExtra = true;
          }
        } catch (_) {
          // Ignore individual unreachable or slow directories; keep global results intact.
        }
      }
      _queriedWsPaths = {...registeredPaths, ...wsPaths};

      if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;
      if (updatedExtra || byId.length != beforeExtraCount) {
        shouldSaveMeta = publishSnapshot(loading: false) || shouldSaveMeta;
      }
      if (shouldSaveMeta) {
        unawaited(_saveMeta());
      }
    } catch (e) {
      if (!ref.mounted || seq != _refreshSeq || _prefsKey != key) return;
      _setState(state.copyWith(loading: false, error: e.toString()));
    } finally {
      if (seq == _refreshSeq) {
        _refreshInFlight = false;
      }
    }
  }

  void selectSession(String? sessionId) {
    _setState(
      state.copyWith(
        currentSessionId: sessionId,
        clearCurrent: sessionId == null,
      ),
    );
  }

  Future<void> batchArchive(Set<String> ids, bool archived) async {
    if (ids.isEmpty) return;
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    final remaining = state.archivedIds.where((id) => !ids.contains(id)).toList();
    final next = archived ? [...ids, ...remaining] : remaining;
    final clearCur = archived &&
        state.currentSessionId != null &&
        ids.contains(state.currentSessionId);
    _setState(state.copyWith(archivedIds: next, clearCurrent: clearCur));
    await _saveMeta();
  }

  Future<void> batchDelete(Set<String> ids) async {
    final key = _prefsKey;
    for (final id in ids.toList()) {
      if (!ref.mounted || _prefsKey != key) return;
      await deleteSession(id);
    }
  }

  /// Removes sessions whose owning workspace matches [workspacePath] without
  /// touching conversations owned by more specific registered child workspaces.
  Future<void> removeWorkspaceSessions(String workspacePath) async {
    final normWs = normalizeWorkspacePath(workspacePath);
    if (normWs.isEmpty) return;
    final workspaces = ref.read(workspacesProvider).workspaces;
    final ids = <String>{};
    for (final s in state.sessions) {
      final cwd = state.effectiveCwdOf(s);
      final inside =
          cwd == normWs ||
          (normWs == '/' ? cwd.startsWith('/') : cwd.startsWith('$normWs/'));
      if (!inside) continue;
      // If a more specific registered child workspace still owns this session,
      // never delete it when removing an ancestor directory.
      final owner = matchWorkspaceForCwd(cwd, workspaces);
      if (owner != null && normalizeWorkspacePath(owner.path) != normWs) {
        continue;
      }
      ids.add(s.sessionId);
    }
    if (ids.isNotEmpty) {
      await batchDelete(ids);
    }
  }

  void registerCreatedSession(AcpSessionInfo info, {bool select = true}) {
    _createdInMemory.add(info.sessionId);
    final normCwd = info.cwd.trim().isEmpty
        ? ''
        : normalizeWorkspacePath(info.cwd);
    final normalized = AcpSessionInfo(
      sessionId: info.sessionId,
      cwd: normCwd,
      title: info.title,
      updatedAt: info.updatedAt,
    );
    final next = [
      normalized,
      ...state.sessions.where((s) => s.sessionId != info.sessionId),
    ];
    final nextWorkspaces = Map<String, String>.from(state.sessionWorkspaces);
    if (normCwd.isNotEmpty) {
      nextWorkspaces[info.sessionId] = normCwd;
    }
    final nextCreatedAt = Map<String, DateTime>.from(state.sessionCreatedAt)
      ..putIfAbsent(info.sessionId, DateTime.now);

    _setState(
      state.copyWith(
        sessions: next,
        currentSessionId: select ? info.sessionId : state.currentSessionId,
        deletedIds: state.deletedIds.where((id) => id != info.sessionId).toList(),
        sessionWorkspaces: nextWorkspaces,
        sessionCreatedAt: nextCreatedAt,
      ),
    );
    unawaited(_saveMeta());
  }

  void updateSessionTitle(String sessionId, String title) {
    final next = [
      for (final s in state.sessions)
        if (s.sessionId == sessionId)
          AcpSessionInfo(
            sessionId: s.sessionId,
            cwd: s.cwd,
            title: title,
            updatedAt: DateTime.now(),
          )
        else
          s,
    ];
    _setState(state.copyWith(sessions: next));
  }

  Future<void> renameSession(String sessionId, String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return;
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    final nextTitles = Map<String, String>.from(state.customTitles)
      ..[sessionId] = clean;
    _setState(state.copyWith(customTitles: nextTitles));
    updateSessionTitle(sessionId, clean);
    await _saveMeta();
  }

  Future<void> togglePin(String sessionId) async {
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    final pinned = state.isPinned(sessionId);
    final next = [
      if (!pinned) sessionId,
      for (final id in state.pinnedIds)
        if (id != sessionId) id,
    ];
    _setState(state.copyWith(pinnedIds: next));
    await _saveMeta();
  }

  Future<void> batchSetPinned(Set<String> ids, bool pinned) async {
    if (ids.isEmpty) return;
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    final remaining = state.pinnedIds.where((id) => !ids.contains(id)).toList();
    final next = pinned ? [...ids, ...remaining] : remaining;
    _setState(state.copyWith(pinnedIds: next));
    await _saveMeta();
  }

  Future<void> setArchived(String sessionId, bool archived) async {
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    final next = [
      if (archived) sessionId,
      for (final id in state.archivedIds)
        if (id != sessionId) id,
    ];
    _setState(
      state.copyWith(
        archivedIds: next,
        clearCurrent: archived && state.currentSessionId == sessionId,
      ),
    );
    await _saveMeta();
  }

  /// Automatically derives and stores a concise session title from the user's
  /// first prompt as a fallback used when neither a manual rename (`customTitles`)
  /// nor a non-generic server title is present. Never overwrites manual renames.
  Future<void> applyAutoTitleIfNeeded(
    String sessionId,
    String userPrompt,
  ) async {
    final derived = deriveAutoSessionTitle(userPrompt);
    if (derived.isEmpty) return;
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    final custom = state.customTitles[sessionId]?.trim();
    if (custom != null && custom.isNotEmpty) return;
    final existingAuto = state.autoTitles[sessionId]?.trim();
    if (existingAuto != null && existingAuto.isNotEmpty) return;
    final nextAuto = Map<String, String>.from(state.autoTitles)
      ..[sessionId] = derived;
    _setState(state.copyWith(autoTitles: nextAuto));
    await _saveMeta();
  }

  static bool isUntitledRawTitle(String? raw) {
    final clean = raw?.trim() ?? '';
    if (clean.isEmpty) return true;
    final lower = clean.toLowerCase();
    return lower == 'untitled conversation' ||
        lower == '(untitled)' ||
        lower == 'untitled' ||
        lower == 'new chat' ||
        clean == '新对话';
  }

  /// Returns true when [session] has no real title (blank or `Untitled Conversation`),
  /// has no user custom title, is not pinned, and is not currently active or busy.
  bool isUntitledEmptyCandidate(
    AcpSessionInfo session, {
    Set<String> busyIds = const {},
  }) {
    final id = session.sessionId;
    if (id == state.currentSessionId) return false;
    if (busyIds.contains(id) || state.isPinned(id)) return false;
    final custom = state.customTitles[id]?.trim();
    if (custom != null && custom.isNotEmpty) return false;
    return isUntitledRawTitle(session.title);
  }

  List<AcpSessionInfo> findEmptyUntitledSessions({
    Set<String> busyIds = const {},
  }) => [
    for (final s in state.sessions)
      if (isUntitledEmptyCandidate(s, busyIds: busyIds)) s,
  ];

  /// Discovers all empty untitled conversation IDs across BOTH AGY Go's loaded
  /// `session/list` state and on-disk Antigravity CLI / official Web UI storage
  /// (`conversation_summaries.db`, `conversations/*.db`, protobuf summary maps,
  /// and `agy conversations list`), including sessions previously hidden locally
  /// or created outside AGY Go's current workspace scope.
  Future<List<String>> discoverEmptyConversationIds({
    Set<String> busyIds = const {},
  }) async {
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return const [];

    final excludeIds = <String>{
      ...busyIds,
      if (state.currentSessionId != null) state.currentSessionId!,
      ...state.pinnedIds,
      ...state.customTitles.keys,
    };
    final knownNonEmptyIds = <String>{
      for (final s in state.sessions)
        if (!isUntitledRawTitle(s.title)) s.sessionId,
    };

    final discovered = <String>{
      for (final s in findEmptyUntitledSessions(busyIds: busyIds)) s.sessionId,
    };

    final conn = ref.read(activeConnectionProvider).value;
    if (conn == null || conn.isLocal) {
      try {
        final res = await ref
            .read(runtimeChannelProvider)
            .scanEmptyConversations(
              excludeIds: excludeIds.toList(),
              knownNonEmptyIds: knownNonEmptyIds.toList(),
            );
        if (res['unsupported'] != true) {
          final rawIds = res['emptyIds'];
          if (rawIds is List) {
            for (final id in rawIds.whereType<String>()) {
              final clean = id.trim();
              if (clean.isNotEmpty &&
                  !excludeIds.contains(clean) &&
                  !knownNonEmptyIds.contains(clean)) {
                discovered.add(clean);
              }
            }
          }
        }
      } catch (_) {
        // Fall back gracefully to in-memory candidates if native scan fails.
      }
    }

    return discovered.toList();
  }

  /// Permanently purges empty untitled conversations (both from agy on disk via
  /// `agy conversations clean` + `#1984` summary / SQLite pruning and from AGY Go's list).
  Future<({int cleanedCount, int skippedNonEmpty, bool restartedRemoteControl})>
  cleanEmptySessions({
    Set<String> busyIds = const {},
    List<String>? candidateIds,
  }) async {
    final ids = candidateIds != null
        ? candidateIds.toSet().toList()
        : await discoverEmptyConversationIds(busyIds: busyIds);
    if (ids.isEmpty) {
      return (
        cleanedCount: 0,
        skippedNonEmpty: 0,
        restartedRemoteControl: false,
      );
    }
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) {
      return (
        cleanedCount: 0,
        skippedNonEmpty: 0,
        restartedRemoteControl: false,
      );
    }

    final conn = ref.read(activeConnectionProvider).value;
    var targetIds = ids;
    var skippedNonEmpty = 0;
    var restartedRemoteControl = false;

    if (conn == null || conn.isLocal) {
      final res = await ref
          .read(runtimeChannelProvider)
          .cleanConversations(ids, onlyEmpty: true);
      if (res['unsupported'] != true) {
        final cleanedRaw = res['cleanedIds'];
        if (cleanedRaw is List) {
          targetIds = cleanedRaw.whereType<String>().toList();
        }
        skippedNonEmpty = (res['skippedNonEmpty'] as num?)?.toInt() ?? 0;
        restartedRemoteControl = res['restartedRemoteControl'] == true;
      }
    } else if (conn.sshConnection != null) {
      try {
        await conn.sshConnection!.cleanRemoteConversations(ids);
      } catch (_) {}
    }

    if (!ref.mounted || _prefsKey != key) {
      return (
        cleanedCount: 0,
        skippedNonEmpty: skippedNonEmpty,
        restartedRemoteControl: restartedRemoteControl,
      );
    }

    final removedSet = targetIds.toSet();
    if (removedSet.isEmpty) {
      return (
        cleanedCount: 0,
        skippedNonEmpty: skippedNonEmpty,
        restartedRemoteControl: restartedRemoteControl,
      );
    }

    if (conn != null && conn.initResult.capabilities.canDeleteSession) {
      for (final id in targetIds) {
        try {
          await conn.client.deleteSession(id);
        } catch (_) {}
      }
    }

    if (!ref.mounted || _prefsKey != key) {
      return (
        cleanedCount: 0,
        skippedNonEmpty: skippedNonEmpty,
        restartedRemoteControl: restartedRemoteControl,
      );
    }

    for (final id in removedSet) {
      _createdInMemory.remove(id);
    }
    final nextSessions = state.sessions
        .where((s) => !removedSet.contains(s.sessionId))
        .toList();
    final nextTitles = Map<String, String>.from(state.customTitles)
      ..removeWhere((k, _) => removedSet.contains(k));
    final nextWorkspaces = Map<String, String>.from(state.sessionWorkspaces)
      ..removeWhere((k, _) => removedSet.contains(k));
    final nextCreatedAt = Map<String, DateTime>.from(state.sessionCreatedAt)
      ..removeWhere((k, _) => removedSet.contains(k));
    final nextDeleted = [
      ...state.deletedIds,
      for (final id in targetIds)
        if (!state.deletedIds.contains(id)) id,
    ];
    _setState(
      state.copyWith(
        sessions: nextSessions,
        pinnedIds: state.pinnedIds
            .where((id) => !removedSet.contains(id))
            .toList(),
        archivedIds: state.archivedIds
            .where((id) => !removedSet.contains(id))
            .toList(),
        deletedIds: nextDeleted,
        customTitles: nextTitles,
        sessionWorkspaces: nextWorkspaces,
        sessionCreatedAt: nextCreatedAt,
      ),
    );
    await _saveMeta();
    if ((conn == null || conn.isLocal) && removedSet.isNotEmpty && ref.mounted) {
      ref.read(localNativeConversationSeqProvider.notifier).bump();
    }
    if (conn != null && ref.mounted && _prefsKey == key) {
      unawaited(refresh());
    }
    return (
      cleanedCount: removedSet.length,
      skippedNonEmpty: skippedNonEmpty,
      restartedRemoteControl: restartedRemoteControl,
    );
  }

  Future<void> deleteSession(String sessionId) async {
    final key = _prefsKey;
    await _metaReady;
    if (!ref.mounted || _prefsKey != key) return;
    _createdInMemory.remove(sessionId);
    final conn = ref.read(activeConnectionProvider).value;
    if (conn != null && conn.initResult.capabilities.canDeleteSession) {
      try {
        await conn.client.deleteSession(sessionId);
      } on AcpRpcException catch (e) {
        if (!e.isUnknownSession && !e.isMethodNotFound) rethrow;
      }
    } else if (conn == null || conn.isLocal) {
      // `agy acp` does not yet implement `session/delete` (#1559); invoke
      // `agy conversations clean` + #1984 summary pruning so the conversation
      // is also removed from the official Web UI sidebar.
      unawaited(
        ref
            .read(runtimeChannelProvider)
            .cleanConversations([sessionId], onlyEmpty: false)
            .catchError((_) => const <String, Object?>{}),
      );
    } else if (conn.sshConnection != null) {
      unawaited(
        conn.sshConnection!
            .cleanRemoteConversations([sessionId])
            .catchError(
              (_) => const SshCommandOutput(stdout: '', stderr: '', exitCode: 1),
            ),
      );
    }
    if (!ref.mounted || _prefsKey != key) return;
    final next = state.sessions.where((s) => s.sessionId != sessionId).toList();
    final nextCurrent = state.currentSessionId == sessionId
        ? null
        : state.currentSessionId;
    final nextTitles = Map<String, String>.from(state.customTitles)
      ..remove(sessionId);
    final nextWorkspaces = Map<String, String>.from(state.sessionWorkspaces)
      ..remove(sessionId);
    final nextCreatedAt = Map<String, DateTime>.from(state.sessionCreatedAt)
      ..remove(sessionId);
    final nextDeleted = [
      ...state.deletedIds,
      if (!state.deletedIds.contains(sessionId)) sessionId,
    ];
    _setState(
      state.copyWith(
        sessions: next,
        currentSessionId: nextCurrent,
        clearCurrent: nextCurrent == null,
        pinnedIds: state.pinnedIds.where((id) => id != sessionId).toList(),
        archivedIds: state.archivedIds.where((id) => id != sessionId).toList(),
        deletedIds: nextDeleted,
        customTitles: nextTitles,
        sessionWorkspaces: nextWorkspaces,
        sessionCreatedAt: nextCreatedAt,
      ),
    );
    await _saveMeta();
    if ((conn == null || conn.isLocal) && ref.mounted) {
      ref.read(localNativeConversationSeqProvider.notifier).bump();
    }
  }
}

final sessionsProvider = NotifierProvider<SessionsController, SessionsState>(
  SessionsController.new,
);
