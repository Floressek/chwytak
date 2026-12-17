import 'models.dart';

/// Pure timer/state-transition logic. No Flutter, database or network dependencies.
class WorkoutEngine {
  const WorkoutEngine._();

  static WorkoutSession start({
    required String sessionId,
    required WorkoutTemplate template,
    required DateTime now,
  }) {
    if (template.exercises.isEmpty) {
      throw ArgumentError.value(
        template.exercises,
        'template.exercises',
        'Plan musi zawierać ćwiczenie.',
      );
    }
    return WorkoutSession(
      id: sessionId,
      templateId: template.id,
      boardId: template.boardId,
      startedAt: now,
      updatedAt: now,
      exerciseIndex: 0,
      setNumber: 1,
      repNumber: 1,
      phase: WorkoutPhase.warmup,
      isPaused: false,
      phaseEndsAt: now.add(Duration(seconds: template.warmupSeconds)),
    );
  }

  static int remainingSeconds(WorkoutSession session, DateTime now) {
    if (session.isPaused) {
      return session.pausedRemainingSeconds ?? 0;
    }
    final end = session.phaseEndsAt;
    if (end == null) {
      return 0;
    }
    final milliseconds = end.difference(now).inMilliseconds;
    if (milliseconds <= 0) {
      return 0;
    }
    return (milliseconds / 1000).ceil();
  }

  /// Extends only a live rest, keeping the subsecond part of its deadline.
  static WorkoutSession extendRest(WorkoutSession session, DateTime now) {
    if (!session.phase.isRest || remainingSeconds(session, now) <= 0) {
      return session;
    }
    const extra = Duration(seconds: 15);
    return session.copyWith(
      updatedAt: now,
      phaseEndsAt: session.phaseEndsAt?.add(extra),
      pausedRemainingSeconds: session.isPaused
          ? session.pausedRemainingSeconds! + extra.inSeconds
          : null,
    );
  }

  static WorkoutSession pause(WorkoutSession session, DateTime now) {
    if (session.isPaused || session.phase == WorkoutPhase.completed) {
      return session;
    }
    return session.copyWith(
      updatedAt: now,
      isPaused: true,
      phaseEndsAt: null,
      pausedRemainingSeconds: remainingSeconds(session, now),
    );
  }

  static WorkoutSession resume(WorkoutSession session, DateTime now) {
    if (!session.isPaused || session.phase == WorkoutPhase.completed) {
      return session;
    }
    final seconds = session.pausedRemainingSeconds ?? 0;
    return session.copyWith(
      updatedAt: now,
      isPaused: false,
      phaseEndsAt: now.add(Duration(seconds: seconds)),
      pausedRemainingSeconds: null,
    );
  }

  static WorkoutSession reconcile({
    required WorkoutSession session,
    required WorkoutTemplate template,
    required DateTime now,
  }) {
    if (session.isPaused || session.phase == WorkoutPhase.completed) {
      return session;
    }
    var current = session;
    var transitions = 0;
    while (current.phaseEndsAt != null &&
        !current.phaseEndsAt!.isAfter(now) &&
        current.phase != WorkoutPhase.completed &&
        transitions < 200) {
      final transitionTime = current.phaseEndsAt!;
      current = _nextPhase(current, template, transitionTime);
      transitions++;
    }
    if (transitions == 0) {
      return current;
    }
    return current.copyWith(updatedAt: now);
  }

  static WorkoutSession skipCurrentPhase({
    required WorkoutSession session,
    required WorkoutTemplate template,
    required DateTime now,
  }) {
    if (session.phase == WorkoutPhase.completed) {
      return session;
    }
    final next = _nextPhase(session, template, now);
    return next.copyWith(updatedAt: now);
  }

  static WorkoutSession complete(WorkoutSession session, DateTime now) {
    return session.copyWith(
      updatedAt: now,
      phase: WorkoutPhase.completed,
      isPaused: false,
      phaseEndsAt: null,
      pausedRemainingSeconds: null,
      completedAt: now,
      status: 'completed',
    );
  }

  static WorkoutSession _nextPhase(
    WorkoutSession session,
    WorkoutTemplate template,
    DateTime startAt,
  ) {
    if (session.phase == WorkoutPhase.completed) {
      return session;
    }
    if (session.phase == WorkoutPhase.warmup) {
      final first = template.exercises.first;
      return _withPhase(
        session,
        WorkoutPhase.hang,
        startAt,
        exerciseIndex: 0,
        setNumber: 1,
        repNumber: 1,
        seconds: first.hangSeconds,
      );
    }

    final exercise = template.exercises[session.exerciseIndex];
    switch (session.phase) {
      case WorkoutPhase.hang:
        if (session.repNumber < exercise.reps && exercise.restSeconds > 0) {
          return _withPhase(
            session,
            WorkoutPhase.repRest,
            startAt,
            seconds: exercise.restSeconds,
          );
        }
        if (session.repNumber < exercise.reps) {
          return _withPhase(
            session,
            WorkoutPhase.hang,
            startAt,
            repNumber: session.repNumber + 1,
            seconds: exercise.hangSeconds,
          );
        }
        if (session.setNumber < exercise.sets && exercise.setRestSeconds > 0) {
          return _withPhase(
            session,
            WorkoutPhase.setRest,
            startAt,
            seconds: exercise.setRestSeconds,
          );
        }
        if (session.setNumber < exercise.sets) {
          return _withPhase(
            session,
            WorkoutPhase.hang,
            startAt,
            setNumber: session.setNumber + 1,
            repNumber: 1,
            seconds: exercise.hangSeconds,
          );
        }
        if (session.exerciseIndex < template.exercises.length - 1) {
          if (exercise.setRestSeconds > 0) {
            return _withPhase(
              session,
              WorkoutPhase.exerciseRest,
              startAt,
              seconds: exercise.setRestSeconds,
            );
          }
          final nextIndex = session.exerciseIndex + 1;
          final nextExercise = template.exercises[nextIndex];
          return _withPhase(
            session,
            WorkoutPhase.hang,
            startAt,
            exerciseIndex: nextIndex,
            setNumber: 1,
            repNumber: 1,
            seconds: nextExercise.hangSeconds,
          );
        }
        return complete(session, startAt);
      case WorkoutPhase.repRest:
        return _withPhase(
          session,
          WorkoutPhase.hang,
          startAt,
          repNumber: session.repNumber + 1,
          seconds: exercise.hangSeconds,
        );
      case WorkoutPhase.setRest:
        return _withPhase(
          session,
          WorkoutPhase.hang,
          startAt,
          setNumber: session.setNumber + 1,
          repNumber: 1,
          seconds: exercise.hangSeconds,
        );
      case WorkoutPhase.exerciseRest:
        final nextIndex = session.exerciseIndex + 1;
        final nextExercise = template.exercises[nextIndex];
        return _withPhase(
          session,
          WorkoutPhase.hang,
          startAt,
          exerciseIndex: nextIndex,
          setNumber: 1,
          repNumber: 1,
          seconds: nextExercise.hangSeconds,
        );
      case WorkoutPhase.warmup:
      case WorkoutPhase.completed:
        return session;
    }
  }

  static WorkoutSession _withPhase(
    WorkoutSession session,
    WorkoutPhase phase,
    DateTime startAt, {
    required int seconds,
    int? exerciseIndex,
    int? setNumber,
    int? repNumber,
  }) {
    return session.copyWith(
      updatedAt: startAt,
      phase: phase,
      isPaused: false,
      exerciseIndex: exerciseIndex,
      setNumber: setNumber,
      repNumber: repNumber,
      phaseEndsAt: startAt.add(Duration(seconds: seconds)),
      pausedRemainingSeconds: null,
      completedAt: null,
      status: 'active',
    );
  }
}

extension RestPhase on WorkoutPhase {
  bool get isRest =>
      this == WorkoutPhase.repRest ||
      this == WorkoutPhase.setRest ||
      this == WorkoutPhase.exerciseRest;
}

extension SessionDisplay on WorkoutSession {
  /// During rest both the clock and the home card point to the upcoming set.
  int get displaySetNumber => switch (phase) {
    WorkoutPhase.exerciseRest => 1,
    WorkoutPhase.setRest => setNumber + 1,
    _ => setNumber,
  };
}
