import 'package:chwytak/features/workouts/domain/workout_engine.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:chwytak/features/workouts/presentation/training_signals.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17);
  final end = now.add(const Duration(milliseconds: 2750));
  final rest = WorkoutSession(
    id: 's',
    templateId: 'w',
    boardId: 'b',
    startedAt: now,
    updatedAt: now,
    exerciseIndex: 0,
    setNumber: 1,
    repNumber: 1,
    phase: WorkoutPhase.repRest,
    isPaused: false,
    phaseEndsAt: end,
  );

  test('extra time preserves the exact deadline on all three rests', () {
    for (final phase in [
      WorkoutPhase.repRest,
      WorkoutPhase.setRest,
      WorkoutPhase.exerciseRest,
    ]) {
      final updated = WorkoutEngine.extendRest(
        rest.copyWith(phase: phase),
        now,
      );
      expect(updated.phaseEndsAt, end.add(const Duration(seconds: 15)));
      expect(updated.phase, phase);
    }
    expect(WorkoutEngine.extendRest(rest, end), same(rest));
    for (final phase in [
      WorkoutPhase.warmup,
      WorkoutPhase.hang,
      WorkoutPhase.completed,
    ]) {
      final other = rest.copyWith(phase: phase);
      expect(WorkoutEngine.extendRest(other, now), same(other));
    }
  });

  test(
    'extending a paused rest survives storage without restarting the clock',
    () {
      final paused = WorkoutEngine.pause(rest, now);
      final extended = WorkoutEngine.extendRest(paused, now);
      final restored = WorkoutSession.fromJson(extended.toJson());
      expect(restored.isPaused, isTrue);
      expect(restored.phaseEndsAt, isNull);
      expect(WorkoutEngine.remainingSeconds(restored, end), 18);
      expect(
        WorkoutEngine.resume(restored, end).phaseEndsAt,
        end.add(const Duration(seconds: 18)),
      );
    },
  );

  test('only the final three seconds before a hang tick', () {
    for (final phase in [
      WorkoutPhase.warmup,
      WorkoutPhase.repRest,
      WorkoutPhase.setRest,
      WorkoutPhase.exerciseRest,
    ]) {
      expect(
        [4, 3, 2, 1, 0].map((s) => trainingCue(phase, s, entering: false)),
        [null, TrainingCue.tick, TrainingCue.tick, TrainingCue.tick, null],
      );
    }
    expect(trainingCue(WorkoutPhase.hang, 2, entering: false), isNull);
    expect(trainingCue(WorkoutPhase.hang, 7, entering: true), TrainingCue.hang);
    expect(
      trainingCue(WorkoutPhase.repRest, 3, entering: true),
      TrainingCue.release,
    );
    expect(
      trainingCue(WorkoutPhase.completed, 0, entering: true),
      TrainingCue.release,
    );
  });
}
