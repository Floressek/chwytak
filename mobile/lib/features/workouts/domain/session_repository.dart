import 'workout_session.dart';

/// The workout in progress, saved after every transition.
abstract interface class SessionRepository {
  /// Emits the most recently started session now and after every change.
  Stream<WorkoutSession?> watchLast();

  Future<WorkoutSession?> getLast();

  Future<void> save(WorkoutSession session);
}
