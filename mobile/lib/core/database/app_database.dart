import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../features/boards/domain/board_catalog.dart';
import '../../features/workouts/domain/models.dart';
import '../../features/workouts/domain/workout_catalog.dart';
part 'app_database.g.dart';

class BoardCacheRows extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class WorkoutTemplateRows extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  BoolColumn get isSystem => boolean()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class WorkoutSessionRows extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  TextColumn get status => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class WorkoutExecutionRows extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  IntColumn get performedAt => integer()();
  BoolColumn get isSynced => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class AppPreferenceRows extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

class SyncOperationRows extends Table {
  TextColumn get id => text()();
  TextColumn get entityType => text()();
  TextColumn get payload => text()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get createdAt => integer()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    BoardCacheRows,
    WorkoutTemplateRows,
    WorkoutSessionRows,
    WorkoutExecutionRows,
    AppPreferenceRows,
    SyncOperationRows,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'chwytak_local'));

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) => migrator.createAll(),
    onUpgrade: (migrator, from, to) async {
      if (from < 2) await migrator.createTable(workoutExecutionRows);
    },
  );

  Future<void> seedAndRefreshBuiltIns() async {
    // Seed the two local photo/geometry definitions only when absent. A board
    // fetched from the API may carry a newer published version and admin-approved
    // hold classifications; never replace that cache with the local draft on an
    // offline launch. Remove legacy board models outside the current MVP.
    await transaction(() async {
      final cachedRows = await select(boardCacheRows).get();
      final cachedIds = cachedRows.map((row) => row.id).toSet();
      for (final board in initialBoards) {
        if (cachedIds.contains(board.id)) continue;
        await into(boardCacheRows).insert(
          BoardCacheRowsCompanion.insert(
            id: board.id,
            payload: jsonEncode(board.toJson()),
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
      final supportedBoardIds = initialBoards.map((board) => board.id).toList();
      await (delete(
        boardCacheRows,
      )..where((row) => row.id.isNotIn(supportedBoardIds))).go();
    });

    // Refresh bundled templates, while preserving both user plans and shared
    // plans downloaded from the backend. Only remove obsolete, locally bundled
    // system templates (those without a server identity).
    await transaction(() async {
      for (final workout in initialWorkouts) {
        await saveWorkout(workout);
      }
      final supportedSystemWorkoutIds = initialWorkouts
          .map((workout) => workout.id)
          .toSet();
      final systemRows = await (select(
        workoutTemplateRows,
      )..where((row) => row.isSystem.equals(true))).get();
      for (final row in systemRows) {
        if (supportedSystemWorkoutIds.contains(row.id)) continue;
        try {
          final workout = WorkoutTemplate.fromJson(
            jsonDecode(row.payload) as Map<String, Object?>,
          );
          if (workout.serverId == null) {
            await (delete(
              workoutTemplateRows,
            )..where((item) => item.id.equals(row.id))).go();
          }
        } catch (_) {
          // Preserve malformed rows for diagnostics instead of deleting blindly.
        }
      }
    });
  }

  Future<void> saveBoard(BoardDefinition board) async {
    await into(boardCacheRows).insertOnConflictUpdate(
      BoardCacheRowsCompanion.insert(
        id: board.id,
        payload: jsonEncode(board.toJson()),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<List<BoardDefinition>> getBoards() async {
    final rows = await select(boardCacheRows).get();
    return rows
        .map(
          (row) => BoardDefinition.fromJson(
            (jsonDecode(row.payload) as Map<String, Object?>),
          ),
        )
        .toList();
  }

  Future<List<WorkoutTemplate>> getWorkouts() async {
    final rows = await select(workoutTemplateRows).get();
    return rows
        .map(
          (row) => WorkoutTemplate.fromJson(
            jsonDecode(row.payload) as Map<String, Object?>,
          ),
        )
        .toList();
  }

  Future<WorkoutTemplate?> getWorkout(String workoutId) async {
    final row = await (select(
      workoutTemplateRows,
    )..where((item) => item.id.equals(workoutId))).getSingleOrNull();
    if (row == null) return null;
    return WorkoutTemplate.fromJson(
      jsonDecode(row.payload) as Map<String, Object?>,
    );
  }

  Future<void> saveWorkout(WorkoutTemplate workout) async {
    await into(workoutTemplateRows).insertOnConflictUpdate(
      WorkoutTemplateRowsCompanion.insert(
        id: workout.id,
        payload: jsonEncode(workout.toJson()),
        isSystem: workout.isSystem,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Persists the local plan and its outbox operation atomically. A process
  /// crash cannot leave a changed plan without a corresponding sync record.
  Future<void> saveWorkoutAndEnqueueSync({
    required WorkoutTemplate workout,
    required String operationId,
    required Map<String, Object?> payload,
  }) async {
    await transaction(() async {
      await saveWorkout(workout);
      await _insertSyncOperation(
        id: operationId,
        entityType: 'workout_plan',
        payload: payload,
      );
    });
  }

  Future<void> deleteWorkout(String workoutId) async {
    await (delete(
      workoutTemplateRows,
    )..where((row) => row.id.equals(workoutId))).go();
  }

  /// Removes the local plan and queues the tombstone in one transaction.
  Future<void> deleteWorkoutAndEnqueueSync({
    required String workoutId,
    required String operationId,
    required Map<String, Object?> payload,
  }) async {
    await transaction(() async {
      await deleteWorkout(workoutId);
      await _insertSyncOperation(
        id: operationId,
        entityType: 'workout_plan',
        payload: payload,
      );
    });
  }

  Future<List<WorkoutSession>> getSessions() async {
    final rows = await select(workoutSessionRows).get();
    return rows
        .map(
          (row) => WorkoutSession.fromJson(
            jsonDecode(row.payload) as Map<String, Object?>,
          ),
        )
        .toList()
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  Future<void> saveSession(WorkoutSession session) async {
    await into(workoutSessionRows).insertOnConflictUpdate(
      WorkoutSessionRowsCompanion.insert(
        id: session.id,
        payload: jsonEncode(session.toJson()),
        status: session.status,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Persists the local session snapshot and its outbox operation atomically.
  Future<void> saveSessionAndEnqueueSync({
    required WorkoutSession session,
    required String operationId,
    required Map<String, Object?> payload,
  }) async {
    await transaction(() async {
      await saveSession(session);
      await _insertSyncOperation(
        id: operationId,
        entityType: 'workout_session',
        payload: payload,
      );
    });
  }

  Future<List<WorkoutExecution>> getExecutions() async {
    final rows = await (select(
      workoutExecutionRows,
    )..orderBy([(row) => OrderingTerm.desc(row.performedAt)])).get();
    return rows
        .map(
          (row) => WorkoutExecution.fromJson(
            jsonDecode(row.payload) as Map<String, Object?>,
          ),
        )
        .toList();
  }

  Future<WorkoutExecution?> getExecution(String executionId) async {
    final row = await (select(
      workoutExecutionRows,
    )..where((item) => item.id.equals(executionId))).getSingleOrNull();
    if (row == null) return null;
    return WorkoutExecution.fromJson(
      jsonDecode(row.payload) as Map<String, Object?>,
    );
  }

  Future<void> saveExecution(WorkoutExecution execution) async {
    await into(workoutExecutionRows).insertOnConflictUpdate(
      WorkoutExecutionRowsCompanion.insert(
        id: execution.id,
        payload: jsonEncode(execution.toJson()),
        performedAt: execution.performedAt.millisecondsSinceEpoch,
        isSynced: Value(execution.isSynced),
      ),
    );
  }

  /// A completed workout and its upload request are committed atomically.
  Future<void> saveExecutionAndEnqueueSync({
    required WorkoutExecution execution,
    required String operationId,
    required Map<String, Object?> payload,
  }) async {
    await transaction(() async {
      await saveExecution(execution);
      await _insertSyncOperation(
        id: operationId,
        entityType: 'workout_execution',
        payload: payload,
      );
    });
  }

  Future<void> markExecutionSynced(
    String localId, {
    required String serverExecutionId,
    required int workoutVersion,
  }) async {
    final rows = await (select(
      workoutExecutionRows,
    )..where((row) => row.id.equals(localId))).getSingleOrNull();
    if (rows == null) return;
    final execution =
        WorkoutExecution.fromJson(
          jsonDecode(rows.payload) as Map<String, Object?>,
        ).copyWith(
          serverExecutionId: serverExecutionId,
          workoutVersion: workoutVersion,
          isSynced: true,
        );
    await saveExecution(execution);
  }

  Future<String?> getPreference(String preferenceKey) async {
    final row =
        await (select(appPreferenceRows)
              ..where((preference) => preference.key.equals(preferenceKey)))
            .getSingleOrNull();
    return row?.value;
  }

  Future<void> setPreference(String preferenceKey, String value) async {
    await into(appPreferenceRows).insertOnConflictUpdate(
      AppPreferenceRowsCompanion.insert(key: preferenceKey, value: value),
    );
  }

  Future<void> deletePreference(String preferenceKey) async {
    await (delete(
      appPreferenceRows,
    )..where((preference) => preference.key.equals(preferenceKey))).go();
  }

  Future<WorkoutSession?> getLastSession() async {
    final sessions = await getSessions();
    return sessions.isEmpty ? null : sessions.first;
  }

  Future<void> enqueueSync({
    required String id,
    required String entityType,
    required Map<String, Object?> payload,
  }) => _insertSyncOperation(id: id, entityType: entityType, payload: payload);

  Future<void> _insertSyncOperation({
    required String id,
    required String entityType,
    required Map<String, Object?> payload,
  }) async {
    await into(syncOperationRows).insertOnConflictUpdate(
      SyncOperationRowsCompanion.insert(
        id: id,
        entityType: entityType,
        payload: jsonEncode(payload),
        createdAt: DateTime.now().microsecondsSinceEpoch,
      ),
    );
  }

  Future<List<SyncOperationRow>> getPendingSyncOperations({int limit = 50}) {
    return (select(syncOperationRows)
          ..where((row) => row.status.equals('pending'))
          ..orderBy([(row) => OrderingTerm.asc(row.createdAt)])
          ..limit(limit.clamp(1, 500).toInt()))
        .get();
  }

  Future<void> acknowledgeSyncOperation(String operationId) {
    return (delete(
      syncOperationRows,
    )..where((row) => row.id.equals(operationId))).go();
  }

  Future<bool> hasPendingSyncForWorkout(String workoutId) async {
    final rows =
        await (select(syncOperationRows)..where(
              (row) =>
                  row.status.equals('pending') | row.status.equals('conflict'),
            ))
            .get();
    for (final row in rows) {
      try {
        final payload = jsonDecode(row.payload) as Map<String, dynamic>;
        if (payload['entity_type'] == 'workout_plan' &&
            payload['entity_id'] == workoutId) {
          return true;
        }
      } catch (_) {
        // Ignore invalid payloads when checking another entity's pending state.
      }
    }
    return false;
  }

  Future<void> registerSyncAttempt(String operationId) async {
    final operation = await (select(
      syncOperationRows,
    )..where((row) => row.id.equals(operationId))).getSingleOrNull();
    if (operation == null) return;
    await (update(
      syncOperationRows,
    )..where((row) => row.id.equals(operationId))).write(
      SyncOperationRowsCompanion(
        status: const Value('pending'),
        attempts: Value(operation.attempts + 1),
      ),
    );
  }

  Future<void> markSyncConflict(String operationId) async {
    await (update(syncOperationRows)
          ..where((row) => row.id.equals(operationId)))
        .write(const SyncOperationRowsCompanion(status: Value('conflict')));
  }

  Future<void> requeueSyncOperation(String operationId) async {
    await (update(syncOperationRows)
          ..where((row) => row.id.equals(operationId)))
        .write(const SyncOperationRowsCompanion(status: Value('pending')));
  }

  Future<List<SyncOperationRow>> getConflictSyncOperations() {
    return (select(syncOperationRows)
          ..where((row) => row.status.equals('conflict'))
          ..orderBy([(row) => OrderingTerm.asc(row.createdAt)]))
        .get();
  }

  Future<void> removeSyncOperationsForWorkout(String workoutId) async {
    final rows = await select(syncOperationRows).get();
    for (final row in rows) {
      try {
        final payload = jsonDecode(row.payload) as Map<String, dynamic>;
        if (payload['entity_id'] == workoutId) {
          await acknowledgeSyncOperation(row.id);
        }
      } catch (_) {
        // Leave malformed entries for diagnostics; never remove an unknown payload.
      }
    }
  }

  Future<int> conflictSyncCount() async {
    final rows = await (select(
      syncOperationRows,
    )..where((row) => row.status.equals('conflict'))).get();
    return rows.length;
  }

  Future<int> pendingSyncCount() async {
    final rows = await (select(
      syncOperationRows,
    )..where((row) => row.status.equals('pending'))).get();
    return rows.length;
  }
}
