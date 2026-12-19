import 'workout_session.dart';

enum TrainingCue { tick, hang, release }

/// The cue for one changed second or phase; release wins on short rests.
TrainingCue? trainingCue(
  WorkoutPhase phase,
  int remaining, {
  required bool entering,
}) {
  if (entering) {
    if (phase == WorkoutPhase.hang) return TrainingCue.hang;
    if (phase == WorkoutPhase.completed || phase.isRest) {
      return TrainingCue.release;
    }
  }
  if ((phase == WorkoutPhase.warmup || phase.isRest) &&
      remaining >= 1 &&
      remaining <= 3) {
    return TrainingCue.tick;
  }
  return null;
}

/// Device effects of a running workout. Every call is best effort: a
/// missing audio device or vibration motor must never stall the clock.
abstract interface class TrainingEffects {
  /// Loads the sounds ahead, so phase changes need no file access.
  void prepare();

  void play(TrainingCue cue);

  /// Keeps the screen on while a workout runs in the foreground.
  void keepAwake(bool enabled);

  /// A short vibration on a phase change; [strong] marks the end.
  void vibrate({required bool strong});
}
