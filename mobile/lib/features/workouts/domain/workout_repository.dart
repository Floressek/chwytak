import 'workout.dart';

/// A private plan whose server version changed since it was edited here.
class WorkoutConflict {
  const WorkoutConflict({
    required this.operationId,
    required this.planId,
    required this.planName,
  });

  final String operationId;
  final String planId;
  final String planName;
}

/// Plans on the device. Changes to private plans are queued for the API in
/// the same transaction as the local write.
abstract interface class WorkoutRepository {
  /// Emits all plans, sorted by name, now and after every change.
  Stream<List<WorkoutTemplate>> watchAll();

  Future<WorkoutTemplate?> getById(String id);

  /// Refreshes the bundled plans and drops bundled ones no longer shipped;
  /// downloaded and private plans are kept.
  Future<void> seedBuiltIns();

  /// Stores [plan]; a private plan also queues its upload.
  Future<void> save(WorkoutTemplate plan);

  /// Deletes a private plan with its local history and queued changes. A plan
  /// already on the server queues its deletion there, which removes its
  /// history too.
  Future<void> delete(WorkoutTemplate plan);

  /// True while a change of the plan has not reached the server.
  Future<bool> hasUnsyncedChanges(String planId);

  /// Downloads plans; a plan with unsynced local changes is not overwritten.
  /// Returns the errors of items or pages that failed.
  Future<List<Object>> refreshFromApi();

  Future<List<WorkoutConflict>> conflicts();

  /// Keeping the local plan bases it on the server's active version and
  /// queues it again; otherwise the server version replaces it.
  Future<void> resolveConflict(String operationId, {required bool keepLocal});
}

extension WorkoutLookup on Iterable<WorkoutTemplate> {
  WorkoutTemplate? byId(String id) {
    for (final plan in this) {
      if (plan.id == id) return plan;
    }
    return null;
  }
}
