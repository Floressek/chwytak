import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

// Tables hold primitive columns only, so this file never imports a feature.
// Feature repositories map rows to domain models. Times are microseconds
// since the epoch in UTC, which keeps sub-second precision.

/// A hangboard's geometry is one JSON document; there are few boards.
@DataClassName('BoardRow')
class Boards extends Table {
  TextColumn get id => text()();
  IntColumn get serverVersion => integer()();
  TextColumn get payload => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A plan's content is a JSON document; the columns are what the app filters,
/// joins and looks up by.
@DataClassName('WorkoutPlanRow')
@TableIndex(name: 'workout_plans_board_id', columns: {#boardId})
class WorkoutPlans extends Table {
  TextColumn get id => text()();
  TextColumn get serverId => text().nullable().unique()();
  TextColumn get boardId => text()();

  /// Shared plans (bundled or downloaded) survive signing out.
  BoolColumn get isSystem => boolean()();
  TextColumn get ownerId => text().nullable()();
  TextColumn get name => text()();
  TextColumn get payload => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('WorkoutSessionRow')
@TableIndex(name: 'workout_sessions_started_at', columns: {#startedAt})
class WorkoutSessions extends Table {
  TextColumn get id => text()();
  TextColumn get planId => text()();
  TextColumn get boardId => text()();
  IntColumn get startedAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get exerciseIndex => integer()();
  IntColumn get setNumber => integer()();
  IntColumn get repNumber => integer()();
  TextColumn get phase => text()();
  BoolColumn get isPaused => boolean()();
  IntColumn get phaseEndsAt => integer().nullable()();
  IntColumn get pausedRemainingSeconds => integer().nullable()();
  IntColumn get completedAt => integer().nullable()();
  TextColumn get status => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => const [
    'CHECK (exercise_index >= 0 AND set_number >= 1 AND rep_number >= 1)',
    "CHECK (phase IN ('warmup', 'hang', 'repRest', 'setRest', "
        "'exerciseRest', 'completed'))",
    "CHECK (status IN ('active', 'completed', 'recorded'))",
  ];
}

@DataClassName('WorkoutExecutionRow')
@TableIndex(name: 'workout_executions_performed_at', columns: {#performedAt})
@TableIndex(name: 'workout_executions_plan_id', columns: {#planId})
class WorkoutExecutions extends Table {
  TextColumn get id => text()();
  TextColumn get planId => text()();
  IntColumn get workoutVersion => integer()();
  IntColumn get performedAt => integer()();
  TextColumn get serverExecutionId => text().nullable().unique()();
  BoolColumn get isSynced => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => const ['CHECK (workout_version >= 1)'];
}

@DataClassName('PreferenceRow')
class Preferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// The outbox: each row is one change waiting for the API, written in the
/// same transaction as the local change it describes.
@DataClassName('SyncOperationRow')
@TableIndex(name: 'sync_operations_status', columns: {#status, #createdAt})
@TableIndex(name: 'sync_operations_entity', columns: {#entityType, #entityId})
class SyncOperations extends Table {
  TextColumn get id => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operation => text()();
  TextColumn get status => text().withDefault(const Constant('pending'))();

  /// The data sent to the API; the columns above are what the queue filters.
  TextColumn get payload => text()();
  IntColumn get createdAt => integer()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// Error type of the last failed attempt, for diagnostics; never a message
  /// that could contain request data.
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => const [
    "CHECK (operation IN ('upsert', 'delete'))",
    "CHECK (status IN ('pending', 'conflict', 'failed'))",
  ];
}

@DriftDatabase(
  tables: [
    Boards,
    WorkoutPlans,
    WorkoutSessions,
    WorkoutExecutions,
    Preferences,
    SyncOperations,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Opens the on-device database, or [executor] such as an in-memory one.
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'chwytak_local'));

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) => migrator.createAll(),
    onUpgrade: (migrator, from, to) async {
      // Until the first release the local cache is rebuilt, not migrated.
      // Tables of earlier schemas have other names, so drop whatever exists.
      final tables = await customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%'",
      ).get();
      for (final table in tables) {
        await migrator.deleteTable(table.read<String>('name'));
      }
      await migrator.createAll();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}

/// Current time in the unit the tables store.
int nowMicros() => DateTime.now().toUtc().microsecondsSinceEpoch;

/// Converts a stored time back to a UTC [DateTime].
DateTime fromMicros(int value) =>
    DateTime.fromMicrosecondsSinceEpoch(value, isUtc: true);
