import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';

import '../database/app_database.dart';
import 'sync_operation.dart';

part 'outbox_dao.g.dart';

/// Queue operations. Writers call [enqueue] inside the transaction that
/// changes the local data, so a change never exists without its operation.
@DriftAccessor(tables: [SyncOperations])
class OutboxDao extends DatabaseAccessor<AppDatabase> with _$OutboxDaoMixin {
  OutboxDao(super.attachedDatabase);

  static const _open = ['pending', 'conflict', 'failed'];

  /// Adds an operation at the end of the queue; enqueuing the same [id] again
  /// replaces it and moves it to the end.
  Future<void> enqueue({
    required String id,
    required String entityType,
    required String entityId,
    required SyncOperationType type,
    required Map<String, Object?> payload,
  }) => transaction(() async {
    final latest = syncOperations.createdAt.max();
    final last = await (selectOnly(
      syncOperations,
    )..addColumns([latest])).map((row) => row.read(latest)).getSingle();
    // Strictly increasing, so two changes within one clock tick, or after
    // the clock moved back, keep the order they were made in.
    final createdAt = math.max(nowMicros(), (last ?? -1) + 1);
    await into(syncOperations).insertOnConflictUpdate(
      SyncOperationsCompanion.insert(
        id: id,
        entityType: entityType,
        entityId: entityId,
        operation: type.name,
        payload: jsonEncode(payload),
        createdAt: createdAt,
      ),
    );
  });

  /// Pending operations in queue order, after the given position.
  Future<List<SyncOperationRow>> pendingAfter({
    required int createdAt,
    required String id,
    int limit = 100,
  }) =>
      (select(syncOperations)
            ..where(
              (row) =>
                  row.status.equals(SyncOperationStatus.pending.name) &
                  (row.createdAt.isBiggerThanValue(createdAt) |
                      (row.createdAt.equals(createdAt) &
                          row.id.isBiggerThanValue(id))),
            )
            ..orderBy([
              (row) => OrderingTerm.asc(row.createdAt),
              (row) => OrderingTerm.asc(row.id),
            ])
            ..limit(limit))
          .get();

  /// Entities whose earlier operation waits for the user.
  Future<Set<String>> blockedEntityKeys() async {
    final rows =
        await (selectOnly(syncOperations, distinct: true)
              ..addColumns([syncOperations.entityType, syncOperations.entityId])
              ..where(
                syncOperations.status.isIn([
                  SyncOperationStatus.conflict.name,
                  SyncOperationStatus.failed.name,
                ]),
              ))
            .get();
    return {
      for (final row in rows)
        syncEntityKey(
          row.read(syncOperations.entityType)!,
          row.read(syncOperations.entityId)!,
        ),
    };
  }

  Future<void> acknowledge(String id) =>
      (delete(syncOperations)..where((row) => row.id.equals(id))).go();

  Future<void> markConflict(String id) =>
      _setStatus(id, SyncOperationStatus.conflict, error: 'conflict');

  Future<void> markFailed(String id, String error) =>
      _setStatus(id, SyncOperationStatus.failed, error: error);

  /// Records a transient failure; the operation stays pending.
  Future<void> registerAttempt(String id, String error) => customUpdate(
    'UPDATE sync_operations SET attempts = attempts + 1, last_error = ? '
    'WHERE id = ?',
    variables: [Variable.withString(error), Variable.withString(id)],
    updates: {syncOperations},
  );

  Future<void> requeue(String id) =>
      _setStatus(id, SyncOperationStatus.pending);

  /// Gives failed operations another try after the cause was fixed.
  Future<void> requeueFailed() =>
      (update(
            syncOperations,
          )..where((row) => row.status.equals(SyncOperationStatus.failed.name)))
          .write(
            SyncOperationsCompanion(
              status: Value(SyncOperationStatus.pending.name),
            ),
          );

  /// Drops failed operations; their local changes stay on this device only.
  Future<void> discardFailed() => (delete(
    syncOperations,
  )..where((row) => row.status.equals(SyncOperationStatus.failed.name))).go();

  /// True while any change of the entity has not reached the server.
  Future<bool> hasOpenOperations(String entityType, String entityId) async {
    final row =
        await (select(syncOperations)
              ..where(
                (item) =>
                    item.entityType.equals(entityType) &
                    item.entityId.equals(entityId) &
                    item.status.isIn(_open),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Future<void> removeForEntity(String entityType, String entityId) =>
      (delete(syncOperations)..where(
            (row) =>
                row.entityType.equals(entityType) &
                row.entityId.equals(entityId),
          ))
          .go();

  /// Removes the whole queue, for example when the user signs out.
  Future<void> clear() => delete(syncOperations).go();

  Future<List<SyncOperationRow>> byStatus(SyncOperationStatus status) =>
      (select(syncOperations)
            ..where((row) => row.status.equals(status.name))
            ..orderBy([(row) => OrderingTerm.asc(row.createdAt)]))
          .get();

  Future<SyncOperationRow?> byId(String id) => (select(
    syncOperations,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  /// Live counts by status, computed in SQL.
  Stream<SyncStatus> watchStatus() =>
      _statusQuery().watch().map(_statusFromRows);

  /// Current counts by status, as one query.
  Future<SyncStatus> status() => _statusQuery().get().then(_statusFromRows);

  late final _count = syncOperations.id.count();

  JoinedSelectStatement<$SyncOperationsTable, SyncOperationRow>
  _statusQuery() => selectOnly(syncOperations)
    ..addColumns([syncOperations.status, _count])
    ..groupBy([syncOperations.status]);

  SyncStatus _statusFromRows(List<TypedResult> rows) {
    final byStatus = {
      for (final row in rows)
        row.read(syncOperations.status)!: row.read(_count)!,
    };
    return SyncStatus(
      pending: byStatus[SyncOperationStatus.pending.name] ?? 0,
      conflicts: byStatus[SyncOperationStatus.conflict.name] ?? 0,
      failed: byStatus[SyncOperationStatus.failed.name] ?? 0,
    );
  }

  Future<void> _setStatus(
    String id,
    SyncOperationStatus status, {
    String? error,
  }) => (update(syncOperations)..where((row) => row.id.equals(id))).write(
    SyncOperationsCompanion(
      status: Value(status.name),
      lastError: error == null ? const Value.absent() : Value(error),
    ),
  );
}
