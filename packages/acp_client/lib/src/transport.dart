import 'dart:async';
import 'dart:convert';

import 'errors.dart';

/// Pluggable duplex JSON-RPC 2.0 transport for ACP (`agy acp` stdio, loopback socket, SSH exec).
abstract class AcpTransport {
  /// Short label for diagnostics (`loopback`, `ssh`, `memory`, ...).
  String get kind;

  /// Incoming decoded JSON-RPC objects (requests, responses, notifications).
  Stream<Map<String, Object?>> get incoming;

  /// Optional diagnostic lines emitted on stderr (not JSON-RPC frames).
  Stream<String> get stderrLines => const Stream.empty();

  /// Sends one JSON-RPC message object (serialized as a single NDJSON line).
  Future<void> send(Map<String, Object?> message);

  /// Closes the transport and releases underlying sockets/processes. Idempotent.
  Future<void> close();
}

/// NDJSON (`\n`-delimited UTF-8 JSON) framing adapter over raw byte streams.
///
/// Works identically for SSH exec channels, local TCP loopback sockets, or stdio pipes.
class LineStreamAcpTransport extends AcpTransport {
  LineStreamAcpTransport({
    required this.kind,
    required Stream<List<int>> inputBytes,
    required Future<void> Function(List<int> bytes) writeBytes,
    required Future<void> Function() onClose,
    Stream<List<int>>? stderrBytes,
    void Function(String nonJsonLine)? onNonJsonLine,
    int maxLineBytes = 8 * 1024 * 1024,
    int maxStderrLineBytes = 64 * 1024,
  }) : _inputBytes = inputBytes,
       _stderrBytes = stderrBytes,
       _writeBytes = writeBytes,
       _onClose = onClose,
       _onNonJsonLine = onNonJsonLine,
       _maxLineBytes = maxLineBytes,
       _maxStderrLineBytes = maxStderrLineBytes {
    _incoming = StreamController<Map<String, Object?>>.broadcast(
      onListen: _flushEarlyIncoming,
    );
    _stderr = StreamController<String>.broadcast(
      onListen: _flushEarlyStderr,
    );
    _startReading();
  }

  @override
  final String kind;

  final Stream<List<int>> _inputBytes;
  final Stream<List<int>>? _stderrBytes;
  final Future<void> Function(List<int> bytes) _writeBytes;
  final Future<void> Function() _onClose;
  final void Function(String nonJsonLine)? _onNonJsonLine;
  final int _maxLineBytes;
  final int _maxStderrLineBytes;

  late final StreamController<Map<String, Object?>> _incoming;
  late final StreamController<String> _stderr;
  final List<Map<String, Object?>> _earlyIncoming = <Map<String, Object?>>[];
  final List<(Object, StackTrace?)> _earlyIncomingErrors =
      <(Object, StackTrace?)>[];
  final List<String> _earlyStderr = <String>[];
  bool _earlyIncomingDone = false;
  StreamSubscription<List<int>>? _inSub;
  StreamSubscription<List<int>>? _errSub;
  Future<void> _writeQueue = Future<void>.value();
  int _pendingWrites = 0;
  bool _closed = false;
  Future<void>? _closeFuture;

  @override
  Stream<Map<String, Object?>> get incoming => _incoming.stream;

  @override
  Stream<String> get stderrLines => _stderr.stream;

  void _startReading() {
    final stdoutSplitter = _BoundedByteLineAccumulator(
      maxBytes: _maxLineBytes,
      onLine: _handleLine,
      onOverflow: () {
        _emitIncomingError(
          AcpProtocolException(
            'Incoming NDJSON frame exceeded $_maxLineBytes bytes',
          ),
        );
      },
    );
    _inSub = _inputBytes.listen(
      stdoutSplitter.addChunk,
      onError: (Object error, StackTrace stack) {
        _emitIncomingError(
          AcpTransportException('Transport read failed', cause: error),
          stack,
        );
      },
      onDone: () {
        stdoutSplitter.finish();
        if (_incoming.hasListener) {
          if (!_incoming.isClosed) unawaited(_incoming.close());
        } else {
          _earlyIncomingDone = true;
        }
      },
    );

    final errBytes = _stderrBytes;
    if (errBytes != null) {
      final stderrSplitter = _BoundedByteLineAccumulator(
        maxBytes: _maxStderrLineBytes,
        onLine: _emitStderr,
      );
      _errSub = errBytes.listen(
        stderrSplitter.addChunk,
        onError: (_) {},
        onDone: () {
          stderrSplitter.finish();
          if (!_stderr.isClosed) unawaited(_stderr.close());
        },
      );
    }
  }

  void _emitIncoming(Map<String, Object?> frame) {
    if (_incoming.isClosed) return;
    if (_incoming.hasListener) {
      _incoming.add(frame);
    } else if (_earlyIncoming.length < 256) {
      _earlyIncoming.add(frame);
    }
  }

  void _emitIncomingError(Object error, [StackTrace? stack]) {
    if (_incoming.isClosed) return;
    if (_incoming.hasListener) {
      _incoming.addError(error, stack);
    } else if (_earlyIncomingErrors.length < 16) {
      _earlyIncomingErrors.add((error, stack));
    }
  }

  void _flushEarlyIncoming() {
    if (_incoming.isClosed) return;
    if (_earlyIncoming.isNotEmpty) {
      final buffered = List<Map<String, Object?>>.from(_earlyIncoming);
      _earlyIncoming.clear();
      for (final frame in buffered) {
        if (!_incoming.isClosed) _incoming.add(frame);
      }
    }
    if (_earlyIncomingErrors.isNotEmpty) {
      final bufferedErrors = List<(Object, StackTrace?)>.from(
        _earlyIncomingErrors,
      );
      _earlyIncomingErrors.clear();
      for (final (error, stack) in bufferedErrors) {
        if (!_incoming.isClosed) _incoming.addError(error, stack);
      }
    }
    if (_earlyIncomingDone && !_incoming.isClosed) {
      _earlyIncomingDone = false;
      unawaited(_incoming.close());
    }
  }

  void _emitStderr(String line) {
    if (_stderr.isClosed) return;
    if (_stderr.hasListener) {
      _stderr.add(line);
    } else if (_earlyStderr.length < 64) {
      _earlyStderr.add(line);
    }
  }

  void _flushEarlyStderr() {
    if (_earlyStderr.isEmpty || _stderr.isClosed) return;
    final buffered = List<String>.from(_earlyStderr);
    _earlyStderr.clear();
    for (final line in buffered) {
      if (!_stderr.isClosed) _stderr.add(line);
    }
  }

  void _handleLine(String rawLine) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) return;
    if (!trimmed.startsWith('{')) {
      // Some shells / banners print plain text before JSON-RPC starts; route to stderr/callback.
      _onNonJsonLine?.call(rawLine);
      _emitStderr(rawLine);
      return;
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        _emitIncoming(Map<String, Object?>.from(decoded));
      } else {
        _onNonJsonLine?.call(rawLine);
        _emitStderr(rawLine);
      }
    } catch (_) {
      _onNonJsonLine?.call(rawLine);
      _emitStderr(rawLine);
    }
  }

  @override
  Future<void> send(Map<String, Object?> message) {
    if (_closed) {
      return Future<void>.error(
        const AcpTransportException('Cannot send on a closed transport'),
      );
    }
    if (_pendingWrites >= _maxPendingWrites) {
      return Future<void>.error(
        const AcpTransportException('Transport write queue overflow'),
      );
    }
    final List<int> bytes;
    try {
      bytes = utf8.encode('${jsonEncode(message)}\n');
    } catch (e, st) {
      return Future<void>.error(
        AcpProtocolException('Failed to encode JSON-RPC message', cause: e),
        st,
      );
    }
    _pendingWrites++;
    final completer = Completer<void>();
    // Serialize all socket/sink writes strictly in FIFO order so concurrent RPCs
    // (e.g. session/close + session/load, or session/cancel + session/prompt)
    // never overlap IOSink.flush() and throw "StreamSink is bound to a stream".
    _writeQueue = _writeQueue.then((_) async {
      _pendingWrites--;
      if (_closed) {
        completer.completeError(
          const AcpTransportException('Cannot send on a closed transport'),
        );
        return;
      }
      try {
        await _writeBytes(bytes);
        completer.complete();
      } catch (e, st) {
        completer.completeError(
          AcpTransportException('Transport write failed', cause: e),
          st,
        );
      }
    });
    return completer.future;
  }

  @override
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closed = true;
    return _closeFuture = _performClose();
  }

  Future<void> _performClose() async {
    await _inSub?.cancel();
    await _errSub?.cancel();
    try {
      await _onClose();
    } catch (_) {}
    _earlyIncoming.clear();
    _earlyStderr.clear();
    if (!_incoming.isClosed) await _incoming.close();
    if (!_stderr.isClosed) await _stderr.close();
  }

  static const int _maxPendingWrites = 1024;
}

class _BoundedByteLineAccumulator {
  _BoundedByteLineAccumulator({
    required this.maxBytes,
    required this.onLine,
    this.onOverflow,
  });

  final int maxBytes;
  final void Function(String line) onLine;
  final void Function()? onOverflow;

  final List<int> _buf = <int>[];
  bool _discarding = false;

  void addChunk(List<int> chunk) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (chunk[i] == 0x0A) {
        if (!_discarding) {
          final sliceEnd = (i > start && chunk[i - 1] == 0x0D) ? i - 1 : i;
          if (_buf.isEmpty) {
            if (sliceEnd - start > maxBytes) {
              onOverflow?.call();
            } else {
              onLine(
                utf8.decode(chunk.sublist(start, sliceEnd), allowMalformed: true),
              );
            }
          } else {
            if (_buf.length + (sliceEnd - start) > maxBytes) {
              _buf.clear();
              onOverflow?.call();
            } else {
              _buf.addAll(chunk.sublist(start, sliceEnd));
              if (_buf.isNotEmpty && _buf.last == 0x0D) _buf.removeLast();
              onLine(utf8.decode(_buf, allowMalformed: true));
              _buf.clear();
            }
          }
        } else {
          _discarding = false;
        }
        start = i + 1;
      }
    }
    if (start < chunk.length && !_discarding) {
      final remLen = chunk.length - start;
      if (_buf.length + remLen > maxBytes) {
        _buf.clear();
        _discarding = true;
        onOverflow?.call();
      } else {
        _buf.addAll(chunk.sublist(start));
      }
    }
  }

  void finish() {
    if (!_discarding && _buf.isNotEmpty) {
      if (_buf.last == 0x0D) _buf.removeLast();
      onLine(utf8.decode(_buf, allowMalformed: true));
    }
    _buf.clear();
    _discarding = false;
  }
}

/// Connected pair of in-memory [AcpTransport] endpoints for deterministic tests.
class MemoryAcpTransport extends AcpTransport {
  MemoryAcpTransport._(this._incoming, this._peerIncoming);

  final StreamController<Map<String, Object?>> _incoming;
  final StreamController<Map<String, Object?>> _peerIncoming;
  bool _closed = false;

  static (MemoryAcpTransport client, MemoryAcpTransport agent) pair() {
    final toClient = StreamController<Map<String, Object?>>.broadcast();
    final toAgent = StreamController<Map<String, Object?>>.broadcast();
    return (
      MemoryAcpTransport._(toClient, toAgent),
      MemoryAcpTransport._(toAgent, toClient),
    );
  }

  @override
  String get kind => 'memory';

  @override
  Stream<Map<String, Object?>> get incoming => _incoming.stream;

  @override
  Future<void> send(Map<String, Object?> message) async {
    if (_closed || _peerIncoming.isClosed) {
      throw const AcpTransportException('Memory transport closed');
    }
    // Round-trip through JSON to enforce true wire fidelity in tests.
    final copy = Map<String, Object?>.from(
      jsonDecode(jsonEncode(message)) as Map<String, dynamic>,
    );
    _peerIncoming.add(copy);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_incoming.isClosed) await _incoming.close();
    if (!_peerIncoming.isClosed) await _peerIncoming.close();
  }
}
