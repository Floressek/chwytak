import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/domain/workout_engine.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final template = WorkoutTemplate(
    id: 'test-plan',
    name: 'Test plan',
    subtitle: 'Test',
    description: 'Plan testowy',
    level: WorkoutLevel.beginner,
    goal: 'Test',
    boardId: 'board',
    warmupSeconds: 10,
    isSystem: true,
    createdAt: DateTime.utc(2026, 1, 1),
    exercises: const [
      WorkoutExercise(
        id: 'one',
        name: 'Ćwiczenie 1',
        description: 'Opis',
        holdIds: ['h1'],
        sets: 2,
        reps: 2,
        hangSeconds: 5,
        restSeconds: 3,
        setRestSeconds: 8,
      ),
    ],
  );
  final start = DateTime.utc(2026, 11, 13, 10);

  test('starts with a persisted warm-up deadline', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    expect(session.phase, WorkoutPhase.warmup);
    expect(session.phaseEndsAt, start.add(const Duration(seconds: 10)));
    expect(session.isPaused, isFalse);
  });

  test('warm-up transitions to the first hang', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final next = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 10)),
    );
    expect(next.phase, WorkoutPhase.hang);
    expect(next.exerciseIndex, 0);
    expect(next.setNumber, 1);
    expect(next.repNumber, 1);
    expect(next.phaseEndsAt, start.add(const Duration(seconds: 15)));
  });

  test('hang transitions to repetition rest, then to the next hang', () {
    final initial = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final firstHang = WorkoutEngine.reconcile(
      session: initial,
      template: template,
      now: start.add(const Duration(seconds: 10)),
    );
    final rest = WorkoutEngine.reconcile(
      session: firstHang,
      template: template,
      now: start.add(const Duration(seconds: 15)),
    );
    expect(rest.phase, WorkoutPhase.repRest);
    final secondHang = WorkoutEngine.reconcile(
      session: rest,
      template: template,
      now: start.add(const Duration(seconds: 18)),
    );
    expect(secondHang.phase, WorkoutPhase.hang);
    expect(secondHang.repNumber, 2);
  });

  test('last repetition transitions to set rest and increments the set', () {
    var session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    session = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 10)),
    );
    session = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 15)),
    );
    session = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 18)),
    );
    session = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 23)),
    );
    expect(session.phase, WorkoutPhase.setRest);
    session = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 31)),
    );
    expect(session.phase, WorkoutPhase.hang);
    expect(session.setNumber, 2);
    expect(session.repNumber, 1);
  });

  test('pause stores remaining time and resume creates a new deadline', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final paused = WorkoutEngine.pause(
      session,
      start.add(const Duration(seconds: 4)),
    );
    expect(paused.isPaused, isTrue);
    expect(paused.pausedRemainingSeconds, 6);
    expect(paused.phaseEndsAt, isNull);
    final resumed = WorkoutEngine.resume(
      paused,
      start.add(const Duration(minutes: 1)),
    );
    expect(resumed.isPaused, isFalse);
    expect(
      resumed.phaseEndsAt,
      start.add(const Duration(minutes: 1, seconds: 6)),
    );
    expect(resumed.pausedRemainingSeconds, isNull);
  });

  test('reconciles elapsed time after the app was closed', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final recovered = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 35)),
    );
    expect(recovered.phase, WorkoutPhase.hang);
    expect(recovered.repNumber, 1);
    expect(recovered.setNumber, 2);
  });

  test('finishes after all sets and repetitions', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final recovered = WorkoutEngine.reconcile(
      session: session,
      template: template,
      now: start.add(const Duration(minutes: 2)),
    );
    expect(recovered.phase, WorkoutPhase.completed);
    expect(recovered.status, SessionStatus.completed);
    expect(recovered.phaseEndsAt, isNull);
    expect(recovered.completedAt, isNotNull);
  });

  test('rejects an empty training plan', () {
    final emptyTemplate = WorkoutTemplate(
      id: 'empty',
      name: 'Empty',
      subtitle: '',
      description: '',
      level: WorkoutLevel.beginner,
      goal: '',
      boardId: 'board',
      exercises: const [],
      warmupSeconds: 0,
      isSystem: true,
      createdAt: start,
    );
    expect(
      () => WorkoutEngine.start(
        sessionId: 'empty-session',
        template: emptyTemplate,
        now: start,
      ),
      throwsArgumentError,
    );
  });

  test('skip advances the current phase immediately', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final next = WorkoutEngine.skipCurrentPhase(
      session: session,
      template: template,
      now: start.add(const Duration(seconds: 2)),
    );
    expect(next.phase, WorkoutPhase.hang);
    expect(next.phaseEndsAt, start.add(const Duration(seconds: 7)));
  });

  test('zero repetition rest advances directly to the next hang', () {
    final noRestTemplate = WorkoutTemplate(
      id: 'no-rest',
      name: 'No rest',
      subtitle: '',
      description: '',
      level: WorkoutLevel.beginner,
      goal: '',
      boardId: 'board',
      warmupSeconds: 0,
      isSystem: true,
      createdAt: start,
      exercises: const [
        WorkoutExercise(
          id: 'one',
          name: 'Ćwiczenie',
          description: '',
          holdIds: ['h1'],
          sets: 1,
          reps: 2,
          hangSeconds: 5,
          restSeconds: 0,
          setRestSeconds: 0,
        ),
      ],
    );
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: noRestTemplate,
      now: start,
    );
    final firstHang = WorkoutEngine.reconcile(
      session: session,
      template: noRestTemplate,
      now: start,
    );
    final secondHang = WorkoutEngine.reconcile(
      session: firstHang,
      template: noRestTemplate,
      now: start.add(const Duration(seconds: 5)),
    );
    expect(secondHang.phase, WorkoutPhase.hang);
    expect(secondHang.repNumber, 2);
    expect(secondHang.phaseEndsAt, start.add(const Duration(seconds: 10)));
  });

  test('session JSON round-trip preserves an active deadline', () {
    final session = WorkoutEngine.start(
      sessionId: 'json-session',
      template: template,
      now: start,
    );
    final decoded = WorkoutSession.fromJson(session.toJson());
    expect(decoded.id, session.id);
    expect(decoded.phase, session.phase);
    expect(decoded.phaseEndsAt, session.phaseEndsAt);
    expect(decoded.isPaused, isFalse);
  });

  test('remaining time rounds up and never returns a negative value', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    expect(
      WorkoutEngine.remainingSeconds(
        session,
        start.add(const Duration(milliseconds: 1)),
      ),
      10,
    );
    expect(
      WorkoutEngine.remainingSeconds(
        session,
        start.add(const Duration(seconds: 11)),
      ),
      0,
    );
  });

  test('zero set rest advances directly to the next set', () {
    final noSetRestTemplate = WorkoutTemplate(
      id: 'no-set-rest',
      name: 'No set rest',
      subtitle: '',
      description: '',
      level: WorkoutLevel.beginner,
      goal: '',
      boardId: 'board',
      warmupSeconds: 0,
      isSystem: true,
      createdAt: start,
      exercises: const [
        WorkoutExercise(
          id: 'one',
          name: 'Ćwiczenie',
          description: '',
          holdIds: ['h1'],
          sets: 2,
          reps: 1,
          hangSeconds: 5,
          restSeconds: 0,
          setRestSeconds: 0,
        ),
      ],
    );
    final initial = WorkoutEngine.start(
      sessionId: 's1',
      template: noSetRestTemplate,
      now: start,
    );
    final firstHang = WorkoutEngine.reconcile(
      session: initial,
      template: noSetRestTemplate,
      now: start,
    );
    final secondHang = WorkoutEngine.reconcile(
      session: firstHang,
      template: noSetRestTemplate,
      now: start.add(const Duration(seconds: 5)),
    );
    expect(secondHang.phase, WorkoutPhase.hang);
    expect(secondHang.setNumber, 2);
  });

  test('moves to the next exercise after an exercise break', () {
    final twoExerciseTemplate = WorkoutTemplate(
      id: 'two-exercises',
      name: 'Two exercises',
      subtitle: '',
      description: '',
      level: WorkoutLevel.beginner,
      goal: '',
      boardId: 'board',
      warmupSeconds: 0,
      isSystem: true,
      createdAt: start,
      exercises: const [
        WorkoutExercise(
          id: 'one',
          name: 'Pierwsze',
          description: '',
          holdIds: ['h1'],
          sets: 1,
          reps: 1,
          hangSeconds: 5,
          restSeconds: 0,
          setRestSeconds: 60,
        ),
        WorkoutExercise(
          id: 'two',
          name: 'Drugie',
          description: '',
          holdIds: ['h2'],
          sets: 1,
          reps: 1,
          hangSeconds: 8,
          restSeconds: 0,
          setRestSeconds: 0,
        ),
      ],
    );
    final initial = WorkoutEngine.start(
      sessionId: 's1',
      template: twoExerciseTemplate,
      now: start,
    );
    final firstHang = WorkoutEngine.reconcile(
      session: initial,
      template: twoExerciseTemplate,
      now: start,
    );
    final breakPhase = WorkoutEngine.reconcile(
      session: firstHang,
      template: twoExerciseTemplate,
      now: start.add(const Duration(seconds: 5)),
    );
    expect(breakPhase.phase, WorkoutPhase.exerciseRest);
    final secondHang = WorkoutEngine.reconcile(
      session: breakPhase,
      template: twoExerciseTemplate,
      now: start.add(const Duration(seconds: 65)),
    );
    expect(secondHang.phase, WorkoutPhase.hang);
    expect(secondHang.exerciseIndex, 1);
    expect(secondHang.phaseEndsAt, start.add(const Duration(seconds: 73)));
  });

  test('zero break between exercises advances directly to the next hang', () {
    final noBreak = WorkoutTemplate(
      id: 'no-break',
      name: 'No break',
      subtitle: '',
      description: '',
      level: WorkoutLevel.beginner,
      goal: '',
      boardId: 'board',
      warmupSeconds: 0,
      isSystem: true,
      createdAt: start,
      exercises: const [
        WorkoutExercise(
          id: 'one',
          name: 'Pierwsze',
          description: '',
          holdIds: ['h1'],
          sets: 1,
          reps: 1,
          hangSeconds: 5,
          restSeconds: 0,
          setRestSeconds: 0,
        ),
        WorkoutExercise(
          id: 'two',
          name: 'Drugie',
          description: '',
          holdIds: ['h2'],
          sets: 1,
          reps: 1,
          hangSeconds: 7,
          restSeconds: 0,
          setRestSeconds: 0,
        ),
      ],
    );
    final initial = WorkoutEngine.start(
      sessionId: 's1',
      template: noBreak,
      now: start,
    );
    final active = WorkoutEngine.reconcile(
      session: initial,
      template: noBreak,
      now: start,
    );
    final next = WorkoutEngine.reconcile(
      session: active,
      template: noBreak,
      now: start.add(const Duration(seconds: 5)),
    );
    expect(next.phase, WorkoutPhase.hang);
    expect(next.exerciseIndex, 1);
    expect(next.phaseEndsAt, start.add(const Duration(seconds: 12)));
  });

  test('skipping the final hang completes the session', () {
    final oneRepTemplate = WorkoutTemplate(
      id: 'one-rep',
      name: 'One rep',
      subtitle: '',
      description: '',
      level: WorkoutLevel.beginner,
      goal: '',
      boardId: 'board',
      warmupSeconds: 0,
      isSystem: true,
      createdAt: start,
      exercises: const [
        WorkoutExercise(
          id: 'one',
          name: 'Ćwiczenie',
          description: '',
          holdIds: ['h1'],
          sets: 1,
          reps: 1,
          hangSeconds: 5,
          restSeconds: 0,
          setRestSeconds: 0,
        ),
      ],
    );
    final initial = WorkoutEngine.start(
      sessionId: 's1',
      template: oneRepTemplate,
      now: start,
    );
    final active = WorkoutEngine.reconcile(
      session: initial,
      template: oneRepTemplate,
      now: start,
    );
    final completed = WorkoutEngine.skipCurrentPhase(
      session: active,
      template: oneRepTemplate,
      now: start.add(const Duration(seconds: 1)),
    );
    expect(completed.phase, WorkoutPhase.completed);
    expect(completed.status, SessionStatus.completed);
  });

  test('completed session cannot be paused or resumed', () {
    final active = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final completed = WorkoutEngine.complete(
      active,
      start.add(const Duration(minutes: 1)),
    );
    expect(WorkoutEngine.pause(completed, start), same(completed));
    expect(WorkoutEngine.resume(completed, start), same(completed));
    expect(
      WorkoutEngine.reconcile(
        session: completed,
        template: template,
        now: start,
      ),
      same(completed),
    );
  });

  test('does not advance a paused session, even after a long delay', () {
    final session = WorkoutEngine.start(
      sessionId: 's1',
      template: template,
      now: start,
    );
    final paused = WorkoutEngine.pause(
      session,
      start.add(const Duration(seconds: 2)),
    );
    final afterDelay = WorkoutEngine.reconcile(
      session: paused,
      template: template,
      now: start.add(const Duration(hours: 2)),
    );
    expect(afterDelay.phase, WorkoutPhase.warmup);
    expect(afterDelay.pausedRemainingSeconds, 8);
  });
}
