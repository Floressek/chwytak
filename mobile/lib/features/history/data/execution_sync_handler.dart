import '../../../core/database/app_database.dart';
import '../../../core/network/mobile_api_client.dart';
import '../../../core/sync/sync_operation.dart';
import '../../workouts/data/workout_plan_rows.dart';
import '../../workouts/data/workout_plans_dao.dart';
import 'execution_rows.dart';
import 'executions_dao.dart';

/// Uploads a recorded workout once its plan exists on the server.
class ExecutionSyncHandler implements SyncHandler {
  ExecutionSyncHandler(AppDatabase db, this._api)
    : _plans = WorkoutPlansDao(db),
      _executions = ExecutionsDao(db);

  final MobileApiClient _api;
  final WorkoutPlansDao _plans;
  final ExecutionsDao _executions;

  @override
  String get entityType => workoutExecutionEntity;

  @override
  Iterable<String> dependencies(SyncOperation operation) => [
    syncEntityKey(workoutPlanEntity, operation.payload['plan_id'] as String),
  ];

  @override
  Future<void> push(SyncOperation operation) async {
    final planId = operation.payload['plan_id'] as String;
    final plan = await _plans.byId(planId);
    if (plan == null) {
      throw StateError('The plan of this execution no longer exists.');
    }
    final serverPlanId = plan.serverId;
    if (serverPlanId == null) {
      throw const SyncNotReady('The plan has not reached the server yet.');
    }
    // The version performed, not the plan's current one: history is pinned.
    // Without one, the plan had edits queued when the workout ended; they
    // are sent before this entry, so the plan's version now is the one
    // performed.
    final version =
        operation.payload['workout_version'] as int? ??
        decodePlan(plan).executionVersion;
    final response = await _api.post<Map<String, dynamic>>(
      '/executions',
      data: {
        'workout_id': serverPlanId,
        'workout_version': version,
        'performed_at': operation.payload['performed_at'],
      },
      headers: {'Idempotency-Key': operation.id},
    );
    final body = _api.asJson(response.data);
    await _executions.markSynced(
      operation.entityId,
      body['id'] as String,
      workoutVersion: body['workout_version'] as int? ?? version,
    );
  }
}
