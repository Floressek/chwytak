import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import '../network/mobile_api_client.dart';
import 'outbox_dao.dart';
import 'sync_operation.dart';

/// What to do with an operation whose push threw.
enum SyncErrorKind {
  /// The server holds a newer version; the user decides.
  conflict,

  /// Offline, timed out, signed out or a server error: retry later.
  transient,

  /// The API rejected the data or the row is corrupt; retrying cannot help.
  permanent,
}

SyncErrorKind classifySyncError(Object error) {
  if (error is NotSignedIn || error is SessionExpired) {
    return SyncErrorKind.transient;
  }
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (status == null) return SyncErrorKind.transient;
    if (status == 409) return SyncErrorKind.conflict;
    if (status == 401 || status == 408 || status == 429 || status >= 500) {
      return SyncErrorKind.transient;
    }
  }
  return SyncErrorKind.permanent;
}

/// Short error label stored with an operation; never request or response data.
String syncErrorLabel(Object error) => switch (error) {
  DioException(response: Response(:final statusCode?)) => 'http_$statusCode',
  DioException(:final type) => 'network_${type.name}',
  _ => error.runtimeType.toString(),
};

/// Sends queued operations in order. One bad or rejected operation is set
/// aside without blocking unrelated ones; later operations on the same
/// entity, and operations that depend on it, wait so their order holds.
class SyncCoordinator {
  SyncCoordinator({
    required this._outbox,
    required Iterable<SyncHandler> handlers,
    required this._isSignedIn,
    this._connectivity,
  }) : _handlers = {
         for (final handler in handlers) handler.entityType: handler,
       };

  final OutboxDao _outbox;
  final Map<String, SyncHandler> _handlers;
  final bool Function() _isSignedIn;
  final Connectivity? _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Future<void>? _running;
  var _holds = 0;
  bool _rerun = false;
  bool _disposed = false;

  /// Synchronizes whenever the device comes online.
  Future<void> start() async {
    final connectivity = _connectivity;
    if (connectivity == null) return;
    _subscription ??= connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
      onError: (Object _) {},
    );
    try {
      await _onConnectivityChanged(await connectivity.checkConnectivity());
    } catch (_) {
      // A connectivity plugin failure must not block local-only use.
    }
  }

  Future<void> _onConnectivityChanged(List<ConnectivityResult> results) async {
    if (results.any((item) => item != ConnectivityResult.none)) {
      await synchronizePendingChanges();
    }
  }

  /// Sends everything pending. A call during a run joins it and triggers one
  /// more pass, so operations queued meanwhile are not left behind.
  Future<void> synchronizePendingChanges() {
    final running = _running;
    if (running != null) {
      _rerun = true;
      return running;
    }
    return _running = _drain().whenComplete(() => _running = null);
  }

  /// Completes when no pass is running. Later passes do nothing while signed
  /// out, so after signing out this marks the last write of the queue.
  Future<void> idle() => _running ?? Future.value();

  /// Runs [action] once no pass is running, and keeps passes from sending
  /// anything until it ends. Calls made meanwhile do nothing, so the caller
  /// synchronizes afterwards.
  Future<T> hold<T>(Future<T> Function() action) async {
    _holds++;
    try {
      await idle();
      return await action();
    } finally {
      _holds--;
    }
  }

  Future<void> _drain() async {
    do {
      _rerun = false;
      await _pass();
    } while (_rerun && !_disposed);
  }

  Future<void> _pass() async {
    if (_disposed || _holds > 0 || !_isSignedIn()) return;
    final blocked = await _outbox.blockedEntityKeys();
    var createdAt = -1;
    var id = '';
    while (!_disposed) {
      final rows = await _outbox.pendingAfter(createdAt: createdAt, id: id);
      if (rows.isEmpty) return;
      for (final row in rows) {
        createdAt = row.createdAt;
        id = row.id;
        final key = syncEntityKey(row.entityType, row.entityId);
        if (blocked.contains(key)) continue;
        try {
          final handler = _handlers[row.entityType];
          if (handler == null) {
            throw UnsupportedError('No sync handler for ${row.entityType}');
          }
          final operation = SyncOperation.fromRow(row);
          if (handler.dependencies(operation).any(blocked.contains)) {
            blocked.add(key);
            continue;
          }
          await handler.push(operation);
          await _outbox.acknowledge(row.id);
        } on SyncNotReady {
          blocked.add(key);
        } catch (error) {
          switch (classifySyncError(error)) {
            case SyncErrorKind.conflict:
              await _outbox.markConflict(row.id);
              blocked.add(key);
            case SyncErrorKind.permanent:
              await _outbox.markFailed(row.id, syncErrorLabel(error));
              blocked.add(key);
            case SyncErrorKind.transient:
              // Later operations would most likely fail the same way.
              await _outbox.registerAttempt(row.id, syncErrorLabel(error));
              return;
          }
        }
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _subscription?.cancel();
    _subscription = null;
  }
}
