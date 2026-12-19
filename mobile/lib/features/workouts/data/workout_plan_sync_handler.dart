import 'package:dio/dio.dart';

import '../../../core/database/app_database.dart';
import '../../../core/network/mobile_api_client.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../../core/sync/sync_operation.dart';
import '../../history/data/executions_dao.dart';
import '../domain/workout.dart';
import 'workout_api_mapper.dart';
import 'workout_plan_rows.dart';
import 'workout_plans_dao.dart';

/// Creates a private plan, adds a version to it or deletes it on the server,
/// then stores the server identity locally.
class WorkoutPlanSyncHandler implements SyncHandler {
  WorkoutPlanSyncHandler(this._db, this._api)
    : _plans = WorkoutPlansDao(_db),
      _executions = ExecutionsDao(_db),
      _outbox = OutboxDao(_db);

  final AppDatabase _db;
  final MobileApiClient _api;
  final WorkoutPlansDao _plans;
  final ExecutionsDao _executions;
  final OutboxDao _outbox;

  @override
  String get entityType => workoutPlanEntity;

  @override
  Iterable<String> dependencies(SyncOperation operation) => const [];

  @override
  Future<void> push(SyncOperation operation) async {
    if (operation.type == SyncOperationType.delete) {
      await _delete(operation.payload['server_id'] as String?);
      return;
    }
    final row = await _plans.byId(operation.entityId);
    final local = row == null ? null : decodePlan(row);
    // This edit's content, board version included, with the newest server
    // identity, so several offline edits become consecutive versions.
    final snapshot = WorkoutTemplate.fromJson(operation.payload);
    final base = local ?? snapshot;
    final outgoing = snapshot.copyWith(
      serverId: base.serverId,
      serverVersion: base.serverVersion,
      activeServerVersion: base.activeServerVersion,
      ownerId: base.ownerId,
    );
    final definition = WorkoutApiMapper.toDefinition(outgoing);
    final serverId = outgoing.serverId;
    final expectedVersion =
        outgoing.activeServerVersion ?? outgoing.serverVersion;
    final response = serverId == null
        ? await _api.post<Map<String, dynamic>>(
            '/workouts',
            data: definition,
            headers: {'Idempotency-Key': operation.id},
          )
        : await _api.post<Map<String, dynamic>>(
            '/workouts/$serverId/versions',
            data: definition,
            headers: {
              'Idempotency-Key': operation.id,
              'If-Match': ?expectedVersion?.toString(),
            },
          );
    final remote = WorkoutApiMapper.fromApi(_api.asJson(response.data));
    await _storeServerIdentity(operation, remote, created: serverId == null);
  }

  /// The plan may have changed or been deleted while the request was in
  /// flight, so the current row is read again and gains only the server
  /// identity; its content stays as the user last saved it.
  Future<void> _storeServerIdentity(
    SyncOperation operation,
    WorkoutTemplate remote, {
    required bool created,
  }) => _db.transaction(() async {
    final row = await _plans.byId(operation.entityId);
    if (row == null) {
      // Deleted before the server knew it; remove the copy just created.
      if (created) {
        await _outbox.enqueue(
          id: 'delete-${operation.id}',
          entityType: workoutPlanEntity,
          entityId: operation.entityId,
          type: SyncOperationType.delete,
          payload: {'server_id': remote.serverId},
        );
      }
      return;
    }
    // A refresh may already have downloaded what this request created, e.g.
    // after its response was lost; that copy gives way to this plan.
    final copy = await _plans.byServerId(remote.serverId!);
    if (copy != null && copy.id != row.id) {
      await _executions.movePlan(from: copy.id, to: row.id);
      await _plans.deleteById(copy.id);
    }
    await _plans.upsert(
      encodePlan(
        decodePlan(row).copyWith(
          serverId: remote.serverId,
          serverVersion: remote.serverVersion,
          activeServerVersion: remote.activeServerVersion,
          ownerId: remote.ownerId,
          hasVideo: remote.hasVideo,
          isSystem: remote.isSystem,
        ),
      ),
    );
  });

  Future<void> _delete(String? serverId) async {
    if (serverId == null) return;
    try {
      await _api.delete<void>('/workouts/$serverId');
    } on DioException catch (error) {
      // Already gone on the server.
      if (error.response?.statusCode != 404) rethrow;
    }
  }
}
