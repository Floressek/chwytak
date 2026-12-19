import 'dart:convert';

import '../database/app_database.dart';

enum SyncOperationType { upsert, delete }

/// `pending` waits for the API; `conflict` and `failed` wait for the user and
/// hold back later operations on the same entity.
enum SyncOperationStatus { pending, conflict, failed }

/// Identifies one synced entity, such as `workout_plan:<local id>`.
String syncEntityKey(String entityType, String entityId) =>
    '$entityType:$entityId';

/// One queued change, decoded from its outbox row.
class SyncOperation {
  const SyncOperation({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.type,
    required this.payload,
  });

  /// Throws [FormatException] or a type error for a corrupt row; the
  /// coordinator then marks only that row as failed.
  factory SyncOperation.fromRow(SyncOperationRow row) => SyncOperation(
    id: row.id,
    entityType: row.entityType,
    entityId: row.entityId,
    type: SyncOperationType.values.byName(row.operation),
    payload: jsonDecode(row.payload) as Map<String, dynamic>,
  );

  /// Also the `Idempotency-Key`, so a retried request cannot apply twice.
  final String id;
  final String entityType;
  final String entityId;
  final SyncOperationType type;
  final Map<String, dynamic> payload;

  String get entityKey => syncEntityKey(entityType, entityId);
}

/// A handler throws this when the operation waits for another entity to
/// reach the server first; the operation stays queued.
class SyncNotReady implements Exception {
  const SyncNotReady(this.reason);

  final String reason;

  @override
  String toString() => 'SyncNotReady: $reason';
}

/// Sends one entity type's operations to the API.
abstract interface class SyncHandler {
  String get entityType;

  /// Entity keys that must be in sync before [operation] can be sent.
  Iterable<String> dependencies(SyncOperation operation);

  /// Sends [operation] and stores the server's answer locally. Returns
  /// normally once the API accepted it.
  Future<void> push(SyncOperation operation);
}

/// Counts of queued operations by status, for badges and the sign-out check.
class SyncStatus {
  const SyncStatus({this.pending = 0, this.conflicts = 0, this.failed = 0});

  final int pending;
  final int conflicts;
  final int failed;

  /// Changes that have not reached the server.
  int get unsynced => pending + conflicts + failed;
}
