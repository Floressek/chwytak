import 'workout_execution.dart';

/// Recorded workouts on the device and their upload queue.
abstract interface class ExecutionRepository {
  /// Emits the history, newest first, now and after every change.
  Stream<List<WorkoutExecution>> watchAll();

  Future<WorkoutExecution?> getById(String id);

  /// Stores [execution] and queues its upload in one transaction. Recording
  /// the same ID again changes nothing.
  Future<void> record(WorkoutExecution execution);

  /// Downloads executions of plans known on this device. Returns the errors
  /// of items or pages that failed.
  Future<List<Object>> refreshFromApi();
}
