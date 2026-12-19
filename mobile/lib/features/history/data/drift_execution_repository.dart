import '../../../core/database/app_database.dart';
import '../../../core/network/mobile_api_client.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../../core/sync/sync_operation.dart';
import '../../workouts/data/workout_plan_rows.dart';
import '../../workouts/data/workout_plans_dao.dart';
import '../domain/execution_repository.dart';
import '../domain/workout_execution.dart';
import 'execution_rows.dart';
import 'executions_dao.dart';

class DriftExecutionRepository implements ExecutionRepository {
  DriftExecutionRepository(this._db, this._api)
    : _executions = ExecutionsDao(_db),
      _plans = WorkoutPlansDao(_db),
      _outbox = OutboxDao(_db);

  final AppDatabase _db;
  final MobileApiClient _api;
  final ExecutionsDao _executions;
  final WorkoutPlansDao _plans;
  final OutboxDao _outbox;

  @override
  Stream<List<WorkoutExecution>> watchAll() =>
      _executions.watchAll().map((rows) => rows.map(decodeExecution).toList());

  @override
  Future<WorkoutExecution?> getById(String id) async {
    final row = await _executions.byId(id);
    return row == null ? null : decodeExecution(row);
  }

  @override
  Future<void> record(WorkoutExecution execution) => _db.transaction(() async {
    if (await _executions.byId(execution.id) != null) return;
    await _executions.insert(encodeExecution(execution));
    // A stable operation ID doubles as the Idempotency-Key of the upload.
    await _outbox.enqueue(
      id: 'execution-${execution.id}',
      entityType: workoutExecutionEntity,
      entityId: execution.id,
      type: SyncOperationType.upsert,
      payload: {
        'plan_id': execution.workoutLocalId,
        // Queued plan edits create the version that was performed; the
        // upload reads it once they are sent.
        'workout_version':
            await _outbox.hasOpenOperations(
              workoutPlanEntity,
              execution.workoutLocalId,
            )
            ? null
            : execution.workoutVersion,
        'performed_at': execution.performedAt.toUtc().toIso8601String(),
      },
    );
  });

  @override
  Future<List<Object>> refreshFromApi() async {
    final List<Map<String, dynamic>> items;
    try {
      items = await _api.getAll('/executions');
    } catch (error) {
      return [error];
    }
    final errors = <Object>[];
    for (final item in items) {
      try {
        final serverId = item['id'] as String;
        if (await _executions.hasServerExecution(serverId)) continue;
        final serverPlanId = item['workout_id'] as String;
        final plan =
            await _plans.byServerId(serverPlanId) ??
            await _plans.byId(serverPlanId);
        // History of plans unknown on this device has nothing to show.
        if (plan == null) continue;
        await _executions.insert(
          encodeExecution(
            WorkoutExecution(
              id: 'server-$serverId',
              workoutLocalId: plan.id,
              workoutVersion: item['workout_version'] as int,
              performedAt: DateTime.parse(item['performed_at'] as String)
                  .toUtc(),
              serverExecutionId: serverId,
              isSynced: true,
            ),
          ),
        );
      } catch (error) {
        errors.add(error);
      }
    }
    return errors;
  }
}
