import 'dart:async';

import 'errors.dart';
import 'transport.dart';

typedef JsonRpcRequestHandler =
    FutureOr<Map<String, Object?>> Function(Map<String, Object?> params);
typedef JsonRpcNotificationHandler = void Function(Map<String, Object?> params);

/// Any JSON-RPC notification without a dedicated typed handler (e.g. `$/progress`,
/// `window/logMessage`, or vendor retry/status notices).
class AcpRawNotification {
  const AcpRawNotification({required this.method, required this.params});

  final String method;
  final Map<String, Object?> params;
}

/// Bidirectional JSON-RPC 2.0 peer running over an [AcpTransport].
class AcpJsonRpcPeer {
  AcpJsonRpcPeer(this.transport) {
    _sub = transport.incoming.listen(
      _onMessage,
      onError: _onTransportError,
      onDone: _onTransportDone,
    );
  }

  final AcpTransport transport;

  int _nextId = 1;
  bool _closed = false;
  bool _transportClosed = false;
  late final StreamSubscription<Map<String, Object?>> _sub;

  final _pending = <Object, _PendingCall>{};
  final _requestHandlers = <String, JsonRpcRequestHandler>{};
  final _notificationHandlers = <String, JsonRpcNotificationHandler>{};
  final _otherNotifications = StreamController<AcpRawNotification>.broadcast();
  final _closedCompleter = Completer<void>();

  bool get isClosed => _closed;
  Future<void> get done => _closedCompleter.future;

  /// Broadcast stream of notifications not matched by [onNotification].
  Stream<AcpRawNotification> get otherNotifications =>
      _otherNotifications.stream;

  /// Registers a handler for incoming JSON-RPC requests from the peer (e.g. `session/request_permission`).
  void onRequest(String method, JsonRpcRequestHandler handler) {
    _requestHandlers[method] = handler;
  }

  /// Registers a handler for incoming JSON-RPC notifications (e.g. `session/update`).
  void onNotification(String method, JsonRpcNotificationHandler handler) {
    _notificationHandlers[method] = handler;
  }

  /// Sends a JSON-RPC request and awaits its response.
  Future<Map<String, Object?>> sendRequest(
    String method, [
    Map<String, Object?>? params,
    Duration? timeout,
  ]) async {
    if (_closed) {
      throw AcpTransportException('Peer is closed (method: $method)');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = _PendingCall(method, completer);

    final envelope = <String, Object?>{
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      if (params != null) 'params': params,
    };

    final sw = timeout == null ? null : (Stopwatch()..start());
    try {
      final sendFuture = transport.send(envelope);
      if (timeout != null) {
        await sendFuture.timeout(
          timeout,
          onTimeout: () {
            throw AcpTransportException(
              'Request "$method" timed out while sending (${timeout.inMilliseconds}ms)',
            );
          },
        );
      } else {
        await sendFuture;
      }
    } catch (e) {
      _pending.remove(id);
      unawaited(completer.future.catchError((_) => const <String, Object?>{}));
      rethrow;
    }

    if (timeout == null) {
      return completer.future;
    }
    final remaining = timeout - sw!.elapsed;
    if (remaining <= Duration.zero) {
      _pending.remove(id);
      unawaited(completer.future.catchError((_) => const <String, Object?>{}));
      throw AcpTransportException(
        'Request "$method" timed out after ${timeout.inMilliseconds}ms',
      );
    }
    return completer.future.timeout(
      remaining,
      onTimeout: () {
        _pending.remove(id);
        throw AcpTransportException(
          'Request "$method" timed out after ${timeout.inMilliseconds}ms',
        );
      },
    );
  }

  /// Sends a fire-and-forget JSON-RPC notification.
  Future<void> sendNotification(
    String method, [
    Map<String, Object?>? params,
  ]) async {
    if (_closed) {
      throw AcpTransportException('Peer is closed (notification: $method)');
    }
    await transport.send(<String, Object?>{
      'jsonrpc': '2.0',
      'method': method,
      if (params != null) 'params': params,
    });
  }

  void _onMessage(Map<String, Object?> msg) {
    final hasId = msg.containsKey('id') && msg['id'] != null;
    final method = msg['method'];

    if (method is String) {
      final rawParams = msg['params'];
      final params = rawParams is Map
          ? Map<String, Object?>.from(rawParams)
          : const <String, Object?>{};
      if (hasId) {
        unawaited(_dispatchIncomingRequest(msg['id']!, method, params));
      } else {
        final handler = _notificationHandlers[method];
        if (handler != null) {
          try {
            handler(params);
          } catch (_) {
            // Isolate notification handler errors from the transport loop.
          }
        } else if (!_otherNotifications.isClosed) {
          _otherNotifications.add(
            AcpRawNotification(method: method, params: params),
          );
        }
      }
      return;
    }

    if (hasId) {
      final pending = _pending.remove(msg['id']!);
      if (pending == null) return;
      try {
        if (msg['error'] is Map) {
          final err = Map<String, Object?>.from(msg['error']! as Map);
          final rawCode = err['code'];
          final code = rawCode is num
              ? rawCode.toInt()
              : (rawCode is String ? int.tryParse(rawCode) ?? -32603 : -32603);
          final message = err['message']?.toString() ?? 'Unknown JSON-RPC error';
          if (!pending.completer.isCompleted) {
            pending.completer.completeError(
              AcpRpcException(
                code: code,
                message: message,
                data: err['data'],
                method: pending.method,
              ),
            );
          }
        } else if (msg.containsKey('result')) {
          final result = msg['result'];
          if (!pending.completer.isCompleted) {
            pending.completer.complete(
              result is Map
                  ? Map<String, Object?>.from(result)
                  : const <String, Object?>{},
            );
          }
        } else {
          if (!pending.completer.isCompleted) {
            pending.completer.completeError(
              AcpProtocolException(
                'Malformed JSON-RPC response missing result and error (method: ${pending.method})',
              ),
            );
          }
        }
      } catch (e, st) {
        if (!pending.completer.isCompleted) {
          pending.completer.completeError(
            AcpProtocolException(
              'Failed to parse JSON-RPC response (method: ${pending.method})',
              cause: e,
            ),
            st,
          );
        }
      }
    }
  }

  Future<void> _dispatchIncomingRequest(
    Object id,
    String method,
    Map<String, Object?> params,
  ) async {
    final handler = _requestHandlers[method];
    if (handler == null) {
      await _safeSend(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, Object?>{
          'code': AcpRpcException.methodNotFoundCode,
          'message': 'Method not implemented by client: $method',
        },
      });
      return;
    }

    try {
      final result = await handler(params);
      await _safeSend(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      });
    } on AcpRpcException catch (e) {
      await _safeSend(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, Object?>{
          'code': e.code,
          'message': e.message,
          if (e.data != null) 'data': e.data,
        },
      });
    } catch (e) {
      await _safeSend(<String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, Object?>{
          'code': -32603,
          'message': e.toString(),
        },
      });
    }
  }

  Future<void> _safeSend(Map<String, Object?> message) async {
    if (_closed) return;
    try {
      await transport.send(message);
    } catch (_) {}
  }

  void _onTransportError(Object error, StackTrace stack) {
    _failAllPending(
      error is AcpException
          ? error
          : AcpTransportException('Transport error', cause: error),
    );
  }

  void _onTransportDone() {
    _closed = true;
    _failAllPending(const AcpTransportException('ACP connection closed'));
    if (!_otherNotifications.isClosed) {
      unawaited(_otherNotifications.close());
    }
    if (!_closedCompleter.isCompleted) _closedCompleter.complete();
  }

  void _failAllPending(AcpException error) {
    if (_pending.isEmpty) return;
    final calls = _pending.values.toList();
    _pending.clear();
    for (final call in calls) {
      if (!call.completer.isCompleted) {
        call.completer.completeError(error);
      }
    }
  }

  Future<void> close() async {
    if (_transportClosed) return;
    _transportClosed = true;
    _closed = true;
    await _sub.cancel();
    await transport.close();
    _failAllPending(const AcpTransportException('ACP peer closed'));
    if (!_otherNotifications.isClosed) await _otherNotifications.close();
    if (!_closedCompleter.isCompleted) _closedCompleter.complete();
  }
}

class _PendingCall {
  _PendingCall(this.method, this.completer);
  final String method;
  final Completer<Map<String, Object?>> completer;
}
