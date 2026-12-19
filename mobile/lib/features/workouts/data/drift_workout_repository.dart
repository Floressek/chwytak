import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/network/mobile_api_client.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../../core/sync/sync_operation.dart';
import '../../history/data/execution_rows.dart';
import '../../history/data/executions_dao.dart';
import '../domain/workout.dart';
import '../domain/workout_catalog.dart';
import '../domain/workout_repository.dart';
import 'workout_api_mapper.dart';
import 'workout_plan_rows.dart';
import 'workout_plans_dao.dart';

class DriftWorkoutRepository implements WorkoutRepository {
  DriftWorkoutRepository(this._db, this._api, {String Function()? newId})
    : _plans = WorkoutPlansDao(_db),
      _executions = ExecutionsDao(_db),
      _outbox = OutboxDao(_db),
      _newId = newId ?? const Uuid().v4;

  final AppDatabase _db;
  final MobileApiClient _api;
  final WorkoutPlansDao _plans;
  final ExecutionsDao _executions;
  final OutboxDao _outbox;
  final String Function() _newId;

  @override
  Stream<List<WorkoutTemplate>> watchAll() =>
      _plans.watchAll().map((rows) => rows.map(decodePlan).toList());

  @override
  Future<WorkoutTemplate?> getById(String id) async {
    final row = await _plans.byId(id);
    return row == null ? null : decodePlan(row);
  }

  @override
  Future<void> seedBuiltIns() => _db.transaction(() async {
    for (final plan in initialWorkouts) {
      await _plans.upsert(encodePlan(plan));
    }
    await _plans.deleteBundledExcept(initialWorkouts.map((plan) => plan.id));
  });

  @override
  Future<void> save(WorkoutTemplate plan) => _db.transaction(() async {
    await _plans.upsert(encodePlan(plan));
    if (plan.isSystem) return;
    // The payload is this edit's snapshot; several offline edits stay in order.
    await _outbox.enqueue(
      id: _newId(),
      entityType: workoutPlanEntity,
      entityId: plan.id,
      type: SyncOperationType.upsert,
      payload: plan.toJson(),
    );
  });

  @override
  Future<void> delete(WorkoutTemplate plan) => _db.transaction(() async {
    await _removeLocally(plan.id);
    if (plan.serverId case final serverId?) {
      await _outbox.enqueue(
        id: _newId(),
        entityType: workoutPlanEntity,
        entityId: plan.id,
        type: SyncOperationType.delete,
        payload: {'server_id': serverId},
      );
    }
  });

  /// Removes the plan, its history and everything queued for them. Older
  /// queued changes must not recreate a deleted plan.
  Future<void> _removeLocally(String planId) async {
    await _outbox.removeForEntity(workoutPlanEntity, planId);
    for (final executionId in await _executions.idsForPlan(planId)) {
      await _outbox.removeForEntity(workoutExecutionEntity, executionId);
    }
    await _executions.deleteForPlan(planId);
    await _plans.deleteById(planId);
  }

  @override
  Future<bool> hasUnsyncedChanges(String planId) =>
      _outbox.hasOpenOperations(workoutPlanEntity, planId);

  @override
  Future<List<Object>> refreshFromApi() async {
    final List<Map<String, dynamic>> items;
    try {
      items = await _api.getAll('/workouts');
    } catch (error) {
      return [error];
    }
    final errors = <Object>[];
    for (final item in items) {
      try {
        await _storeRemote(WorkoutApiMapper.fromApi(item));
      } catch (error) {
        errors.add(error);
      }
    }
    try {
      await _dropRemoved({for (final item in items) item['id'] as String});
    } catch (error) {
      errors.add(error);
    }
    return errors;
  }

  /// Removes plans the server no longer lists, e.g. deleted on another device
  /// or by an administrator, with their history. Plans with changes still
  /// waiting to be sent stay, so the user sees why they fail.
  Future<void> _dropRemoved(Set<String> listed) => _db.transaction(() async {
    for (final row in await _plans.withServerId()) {
      if (listed.contains(row.serverId) ||
          await _outbox.hasOpenOperations(workoutPlanEntity, row.id)) {
        continue;
      }
      await _removeLocally(row.id);
    }
  });

  /// Stores a downloaded plan under its local ID, unless the plan has local
  /// changes that have not reached the server.
  Future<void> _storeRemote(WorkoutTemplate remote) =>
      _db.transaction(() async {
        final row =
            await _plans.byServerId(remote.serverId!) ??
            await _plans.byId(remote.id);
        if (row == null) {
          await _plans.upsert(encodePlan(remote));
          return;
        }
        if (await _outbox.hasOpenOperations(workoutPlanEntity, row.id)) return;
        await _plans.upsert(encodePlan(_mergeRemote(decodePlan(row), remote)));
      });

  @override
  Future<List<WorkoutConflict>> conflicts() async {
    final result = <WorkoutConflict>[];
    for (final row in await _outbox.byStatus(SyncOperationStatus.conflict)) {
      if (row.entityType != workoutPlanEntity ||
          row.operation != SyncOperationType.upsert.name) {
        continue;
      }
      final plan = await _plans.byId(row.entityId);
      if (plan == null) continue;
      result.add(
        WorkoutConflict(
          operationId: row.id,
          planId: row.entityId,
          planName: plan.name,
        ),
      );
    }
    return result;
  }

  @override
  Future<void> resolveConflict(
    String operationId, {
    required bool keepLocal,
  }) async {
    final operation = await _outbox.byId(operationId);
    if (operation == null ||
        operation.entityType != workoutPlanEntity ||
        operation.status != SyncOperationStatus.conflict.name) {
      throw StateError('Ten konflikt nie dotyczy edycji planu treningowego.');
    }
    final local = await getById(operation.entityId);
    final serverId = local?.serverId;
    if (local == null || serverId == null) {
      throw StateError('Nie można pobrać wersji serwerowej dla tego planu.');
    }
    final response = await _api.get<Map<String, dynamic>>(
      '/workouts/$serverId',
    );
    final remote = WorkoutApiMapper.fromApi(_api.asJson(response.data));
    await _db.transaction(() async {
      if (keepLocal) {
        // The next upload is a new version on top of the server's active one.
        final base = remote.activeServerVersion ?? remote.serverVersion;
        await _plans.upsert(
          encodePlan(
            local.copyWith(serverVersion: base, activeServerVersion: base),
          ),
        );
        await _outbox.requeue(operationId);
      } else {
        await _plans.upsert(encodePlan(_mergeRemote(local, remote)));
        await _outbox.removeForEntity(workoutPlanEntity, local.id);
      }
    });
  }

  /// The server version under the local ID. Subtitle and goal are not part of
  /// the API, so the device keeps its own.
  static WorkoutTemplate _mergeRemote(
    WorkoutTemplate local,
    WorkoutTemplate remote,
  ) =>
      remote.copyWith(id: local.id, subtitle: local.subtitle, goal: local.goal);
}
