import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

part 'workout_plans_dao.g.dart';

/// Queries of stored plans; the repository maps rows to domain plans.
@DriftAccessor(tables: [WorkoutPlans])
class WorkoutPlansDao extends DatabaseAccessor<AppDatabase>
    with _$WorkoutPlansDaoMixin {
  WorkoutPlansDao(super.attachedDatabase);

  Stream<List<WorkoutPlanRow>> watchAll() => (select(
    workoutPlans,
  )..orderBy([(row) => OrderingTerm.asc(row.name)])).watch();

  Future<WorkoutPlanRow?> byId(String id) => (select(
    workoutPlans,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<WorkoutPlanRow?> byServerId(String serverId) => (select(
    workoutPlans,
  )..where((row) => row.serverId.equals(serverId))).getSingleOrNull();

  /// Plans the server knows: private ones uploaded and shared ones downloaded.
  Future<List<WorkoutPlanRow>> withServerId() =>
      (select(workoutPlans)..where((row) => row.serverId.isNotNull())).get();

  Future<void> upsert(WorkoutPlansCompanion row) =>
      into(workoutPlans).insertOnConflictUpdate(row);

  Future<void> deleteById(String id) =>
      (delete(workoutPlans)..where((row) => row.id.equals(id))).go();

  /// Drops bundled plans that are no longer shipped; downloaded shared plans
  /// have a server ID and stay.
  Future<void> deleteBundledExcept(Iterable<String> ids) =>
      (delete(workoutPlans)..where(
            (row) =>
                row.isSystem.equals(true) &
                row.serverId.isNull() &
                row.id.isNotIn(ids),
          ))
          .go();

  /// Removes one account's plans; shared plans stay.
  Future<void> deletePrivate() =>
      (delete(workoutPlans)..where((row) => row.isSystem.equals(false))).go();
}
