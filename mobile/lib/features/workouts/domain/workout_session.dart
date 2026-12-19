import 'package:freezed_annotation/freezed_annotation.dart';

part 'workout_session.freezed.dart';
part 'workout_session.g.dart';

enum WorkoutPhase {
  warmup,
  hang,
  repRest,
  setRest,
  exerciseRest,
  completed;

  bool get isRest => this == repRest || this == setRest || this == exerciseRest;
}

enum SessionStatus {
  /// Running or paused; the home screen offers to resume it.
  active,

  /// Every phase finished; waiting for the user to record it.
  completed,

  /// Saved to history; no longer resumable.
  recorded,
}

/// Snapshot of a workout in progress, persisted after every transition so it
/// survives the app being closed. Deadlines are absolute UTC times.
@freezed
abstract class WorkoutSession with _$WorkoutSession {
  const factory WorkoutSession({
    required String id,
    required String templateId,
    required String boardId,
    required DateTime startedAt,
    required DateTime updatedAt,
    required int exerciseIndex,
    required int setNumber,
    required int repNumber,
    required WorkoutPhase phase,
    required bool isPaused,

    /// End of the current phase while it runs; null while paused or finished.
    DateTime? phaseEndsAt,

    /// Seconds left in the current phase while paused.
    int? pausedRemainingSeconds,
    DateTime? completedAt,
    @Default(SessionStatus.active) SessionStatus status,
  }) = _WorkoutSession;

  const WorkoutSession._();

  factory WorkoutSession.fromJson(Map<String, dynamic> json) =>
      _$WorkoutSessionFromJson(json);

  /// During a rest both the clock and the home card point to the upcoming set.
  int get displaySetNumber => switch (phase) {
    WorkoutPhase.exerciseRest => 1,
    WorkoutPhase.setRest => setNumber + 1,
    _ => setNumber,
  };
}
