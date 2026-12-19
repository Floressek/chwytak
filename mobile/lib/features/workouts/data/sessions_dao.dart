import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

part 'sessions_dao.g.dart';

/// Queries of workout sessions; the repository maps rows to the domain.
@DriftAccessor(tables: [WorkoutSessions])
class SessionsDao extends DatabaseAccessor<AppDatabase>
    with _$SessionsDaoMixin {
  SessionsDao(super.attachedDatabase);

  SimpleSelectStatement<$WorkoutSessionsTable, WorkoutSessionRow> _last() =>
      select(workoutSessions)
        ..orderBy([(row) => OrderingTerm.desc(row.startedAt)])
        ..limit(1);

  Stream<WorkoutSessionRow?> watchLast() => _last().watchSingleOrNull();

  Future<WorkoutSessionRow?> last() => _last().getSingleOrNull();

  Future<void> upsert(WorkoutSessionsCompanion row) =>
      into(workoutSessions).insertOnConflictUpdate(row);

  Future<void> deleteAll() => delete(workoutSessions).go();
}
