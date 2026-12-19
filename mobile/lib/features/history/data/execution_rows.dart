import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../domain/workout_execution.dart';

/// Entity type of execution operations in the sync queue.
const workoutExecutionEntity = 'workout_execution';

WorkoutExecution decodeExecution(WorkoutExecutionRow row) => WorkoutExecution(
  id: row.id,
  workoutLocalId: row.planId,
  workoutVersion: row.workoutVersion,
  performedAt: fromMicros(row.performedAt),
  serverExecutionId: row.serverExecutionId,
  isSynced: row.isSynced,
);

WorkoutExecutionsCompanion encodeExecution(WorkoutExecution execution) =>
    WorkoutExecutionsCompanion.insert(
      id: execution.id,
      planId: execution.workoutLocalId,
      workoutVersion: execution.workoutVersion,
      performedAt: execution.performedAt.toUtc().microsecondsSinceEpoch,
      serverExecutionId: Value(execution.serverExecutionId),
      isSynced: Value(execution.isSynced),
    );
