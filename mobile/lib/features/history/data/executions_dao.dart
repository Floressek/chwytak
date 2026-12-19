import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

part 'executions_dao.g.dart';

/// Queries of recorded workouts; the repository maps rows to the domain.
@DriftAccessor(tables: [WorkoutExecutions])
class ExecutionsDao extends DatabaseAccessor<AppDatabase>
    with _$ExecutionsDaoMixin {
  ExecutionsDao(super.attachedDatabase);

  Stream<List<WorkoutExecutionRow>> watchAll() => (select(
    workoutExecutions,
  )..orderBy([(row) => OrderingTerm.desc(row.performedAt)])).watch();

  Future<WorkoutExecutionRow?> byId(String id) => (select(
    workoutExecutions,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<bool> hasServerExecution(String serverExecutionId) async =>
      await (select(workoutExecutions)
            ..where((row) => row.serverExecutionId.equals(serverExecutionId)))
          .getSingleOrNull() !=
      null;

  Future<List<String>> idsForPlan(String planId) async {
    final rows = await (select(
      workoutExecutions,
    )..where((row) => row.planId.equals(planId))).get();
    return [for (final row in rows) row.id];
  }

  Future<void> insert(WorkoutExecutionsCompanion row) =>
      into(workoutExecutions).insert(row, mode: InsertMode.insertOrIgnore);

  Future<void> markSynced(String id, String serverExecutionId) =>
      (update(workoutExecutions)..where((row) => row.id.equals(id))).write(
        WorkoutExecutionsCompanion(
          serverExecutionId: Value(serverExecutionId),
          isSynced: const Value(true),
        ),
      );

  Future<void> deleteForPlan(String planId) => (delete(
    workoutExecutions,
  )..where((row) => row.planId.equals(planId))).go();

  Future<void> deleteAll() => delete(workoutExecutions).go();
}
