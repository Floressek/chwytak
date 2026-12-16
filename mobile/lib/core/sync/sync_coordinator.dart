import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import '../../features/workouts/data/workout_api_mapper.dart';
import '../../features/workouts/domain/models.dart';
import '../database/app_database.dart';
import '../network/mobile_api_client.dart';

abstract interface class SyncTransport {
  bool get isConfigured;
  Future<Set<String>> pushPending(List<SyncOperationRow> operations);
}

/// Implements the existing FastAPI v1 contract. Only changed plans and
/// completed-execution records are sent; media is played from its temporary R2 URL.
class ApiSyncTransport implements SyncTransport {
  const ApiSyncTransport({required this.api, required this.database});

  final MobileApiClient api;
  final AppDatabase database;

  @override
  bool get isConfigured => api.isAuthenticated;

  @override
  Future<Set<String>> pushPending(List<SyncOperationRow> operations) async {
    final acknowledged = <String>{};
    for (final operation in operations) {
      final payload = jsonDecode(operation.payload) as Map<String, dynamic>;
      try {
        switch (operation.entityType) {
          case 'workout_plan':
            await _pushWorkoutPlan(operation, payload);
            break;
          case 'workout_execution':
            await _pushExecution(operation, payload);
            break;
          default:
            throw StateError(
              'Nieobsługiwany typ operacji: ${operation.entityType}',
            );
        }
        acknowledged.add(operation.id);
      } on DioException catch (error) {
        if (error.response?.statusCode == 409) {
          await database.markSyncConflict(operation.id);
          // Stop this batch at the conflict boundary. Later operations may
          // depend on this plan version (for example a completion record).
          break;
        }
        rethrow;
      }
    }
    return acknowledged;
  }

  Future<void> _pushWorkoutPlan(
    SyncOperationRow operation,
    Map<String, dynamic> payload,
  ) async {
    final action = payload['operation'] as String? ?? 'UPSERT';
    final localId = payload['entity_id'] as String;
    final data = payload['data'] as Map<String, dynamic>? ?? const {};
    if (action == 'DELETE') {
      final serverId = data['server_id'] as String?;
      if (serverId == null) return;
      try {
        await api.delete<void>('/workouts/$serverId');
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
      }
      return;
    }

    final local =
        await database.getWorkout(localId) ??
        WorkoutTemplate.fromJson(Map<String, Object?>.from(data));
    // Use this operation's content snapshot, but merge in the newest server
    // identity/version. This preserves order when several edits were made offline.
    final snapshot = WorkoutTemplate.fromJson(Map<String, Object?>.from(data));
    final outgoing = snapshot.copyWith(
      serverId: local.serverId,
      serverVersion: local.serverVersion,
      activeServerVersion: local.activeServerVersion,
      ownerId: local.ownerId,
      hangboardVersion: local.hangboardVersion,
    );
    final definition = WorkoutApiMapper.toDefinition(outgoing);
    final response = local.serverId == null
        ? await api.post<Map<String, dynamic>>(
            '/workouts',
            data: definition,
            headers: {'Idempotency-Key': operation.id},
          )
        : await api.post<Map<String, dynamic>>(
            '/workouts/${local.serverId}/versions',
            data: definition,
            headers: {
              'Idempotency-Key': operation.id,
              if (local.activeServerVersion != null ||
                  local.serverVersion != null)
                'If-Match':
                    '${local.activeServerVersion ?? local.serverVersion}',
            },
          );
    final body = Map<String, dynamic>.from(response.data!);
    final remote = WorkoutApiMapper.fromApi(body);
    final updated = local.copyWith(
      serverId: remote.serverId,
      serverVersion: remote.serverVersion,
      activeServerVersion: remote.activeServerVersion,
      ownerId: remote.ownerId,
      hangboardVersion: remote.hangboardVersion,
      hasVideo: remote.hasVideo,
      isSystem: remote.isSystem,
    );
    await database.saveWorkout(updated);
  }

  Future<void> _pushExecution(
    SyncOperationRow operation,
    Map<String, dynamic> payload,
  ) async {
    final data = payload['data'] as Map<String, dynamic>;
    final localId = data['workout_local_id'] as String;
    final conflicts = await database.getConflictSyncOperations();
    for (final conflict in conflicts) {
      try {
        final conflictPayload =
            jsonDecode(conflict.payload) as Map<String, dynamic>;
        if (conflictPayload['entity_type'] == 'workout_plan' &&
            conflictPayload['entity_id'] == localId) {
          throw StateError(
            'Historia tego treningu czeka na rozstrzygnięcie konfliktu jego wersji.',
          );
        }
      } on StateError {
        rethrow;
      } catch (_) {
        // Ignore unrelated malformed entries; the original row stays queued.
      }
    }
    final workout = await database.getWorkout(localId);
    if (workout == null) {
      throw StateError('Nie znaleziono lokalnego treningu dla wpisu historii.');
    }
    if (workout.serverId == null) {
      throw StateError(
        'Trening musi zostać zsynchronizowany przed wpisem historii.',
      );
    }
    final response = await api.post<Map<String, dynamic>>(
      '/executions',
      data: {
        'workout_id': workout.serverId,
        'workout_version':
            workout.activeServerVersion ?? workout.serverVersion ?? 1,
        'performed_at': data['performed_at'],
      },
      headers: {'Idempotency-Key': operation.id},
    );
    final execution = Map<String, dynamic>.from(response.data!);
    await database.markExecutionSynced(
      data['execution_local_id'] as String,
      serverExecutionId: execution['id'] as String,
      workoutVersion: workout.activeServerVersion ?? workout.serverVersion ?? 1,
    );
  }
}

class SyncCoordinator {
  factory SyncCoordinator({
    required AppDatabase database,
    required Connectivity connectivity,
    required SyncTransport transport,
    Future<void> Function()? onQueueChanged,
  }) => SyncCoordinator._(
    database: database,
    connectivity: connectivity,
    transport: transport,
    onQueueChanged: onQueueChanged,
  );

  SyncCoordinator._({
    required this._database,
    required this._connectivity,
    required this._transport,
    this.onQueueChanged,
  });

  final AppDatabase _database;
  final Connectivity _connectivity;
  final SyncTransport _transport;
  final Future<void> Function()? onQueueChanged;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _isSyncing = false;
  bool _disposed = false;

  Future<void> start() async {
    _subscription ??= _connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
      onError: (Object _) {},
    );
    try {
      await _onConnectivityChanged(await _connectivity.checkConnectivity());
    } catch (_) {
      // A connectivity plugin failure must not block local-only use.
    }
  }

  Future<void> _onConnectivityChanged(List<ConnectivityResult> results) async {
    final online = results.any((item) => item != ConnectivityResult.none);
    if (online && _transport.isConfigured) await synchronizePendingChanges();
  }

  Future<void> synchronizePendingChanges() async {
    if (_disposed || _isSyncing || !_transport.isConfigured) return;
    _isSyncing = true;
    try {
      while (!_disposed) {
        final batch = await _database.getPendingSyncOperations(limit: 100);
        if (batch.isEmpty) break;
        try {
          final allowedIds = batch.map((item) => item.id).toSet();
          final acknowledged = (await _transport.pushPending(batch))
              .intersection(allowedIds);
          for (final id in acknowledged) {
            await _database.acknowledgeSyncOperation(id);
          }
          if (acknowledged.isEmpty) break;
        } catch (_) {
          for (final operation in batch) {
            await _database.registerSyncAttempt(operation.id);
          }
          break;
        }
      }
    } finally {
      _isSyncing = false;
      await onQueueChanged?.call();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _subscription?.cancel();
    _subscription = null;
  }
}
