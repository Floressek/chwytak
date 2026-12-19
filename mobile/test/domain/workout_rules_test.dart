import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/domain/workout_limits.dart';
import 'package:chwytak/features/workouts/domain/workout_rules.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:chwytak/features/workouts/domain/workout_set.dart';
import 'package:flutter_test/flutter_test.dart';

const _fingers = [ClimbingFinger.middle, ClimbingFinger.ring];

HoldAssignment _assignment(
  String holdId, {
  bool left = true,
  bool right = false,
  List<ClimbingFinger> fingers = _fingers,
}) => HoldAssignment(
  holdId: holdId,
  leftHand: HandGripConfiguration(enabled: left, fingers: fingers),
  rightHand: HandGripConfiguration(enabled: right, fingers: fingers),
);

WorkoutExercise _exercise({
  List<String> holdIds = const ['a'],
  List<HoldAssignment> assignments = const [],
  int sets = 3,
}) => WorkoutExercise(
  id: 'exercise',
  name: 'Exercise',
  description: '',
  holdIds: holdIds,
  holdAssignments: assignments,
  sets: sets,
  reps: 5,
  hangSeconds: 7,
  restSeconds: 3,
  setRestSeconds: 120,
);

WorkoutTemplate _plan(List<WorkoutExercise> exercises) => WorkoutTemplate(
  id: 'plan',
  name: 'Plan',
  subtitle: '',
  description: '',
  level: WorkoutLevel.beginner,
  goal: '',
  boardId: 'beastmaker-1000',
  exercises: exercises,
  warmupSeconds: 0,
  isSystem: false,
  createdAt: DateTime.utc(2026, 12, 1),
);

WorkoutSession _session({
  int exerciseIndex = 0,
  SessionStatus status = SessionStatus.active,
}) => WorkoutSession(
  id: 'session',
  templateId: 'plan',
  boardId: 'beastmaker-1000',
  startedAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
  exerciseIndex: exerciseIndex,
  setNumber: 1,
  repNumber: 1,
  phase: WorkoutPhase.hang,
  isPaused: true,
  pausedRemainingSeconds: 5,
  status: status,
);

void main() {
  group('hold assignment completeness', () {
    test('requires a hand and fingers for every hand that holds it', () {
      expect(_assignment('a').isComplete, isTrue);
      expect(_assignment('a', left: false).isComplete, isFalse);
      expect(_assignment('a', fingers: const []).isComplete, isFalse);
      expect(HoldAssignment.empty('a').isComplete, isFalse);
    });

    test('an exercise is configured only when every used hold is', () {
      final ready = _exercise(
        holdIds: const ['a', 'b'],
        assignments: [
          _assignment('a'),
          _assignment('b', left: false, right: true),
        ],
      );
      final missing = _exercise(
        holdIds: const ['a', 'b'],
        assignments: [_assignment('a')],
      );

      expect(ready.isFullyConfigured, isTrue);
      expect(missing.isFullyConfigured, isFalse);
      expect(_plan([ready]).isFullyConfigured, isTrue);
      expect(_plan([ready, missing]).isFullyConfigured, isFalse);
      expect(_plan(const []).isFullyConfigured, isFalse);
    });
  });

  group('one hold per hand', () {
    test('reports the hand that uses two holds in one set', () {
      expect(
        handWithSeveralHolds([_assignment('a'), _assignment('b')]),
        Hand.left,
      );
      expect(
        handWithSeveralHolds([
          _assignment('a', left: false, right: true),
          _assignment('b', left: false, right: true),
        ]),
        Hand.right,
      );
    });

    test('accepts one hold for each hand', () {
      expect(
        handWithSeveralHolds([
          _assignment('a'),
          _assignment('b', left: false, right: true),
        ]),
        isNull,
      );
      expect(handWithSeveralHolds(const []), isNull);
    });
  });

  group('added load', () {
    test('empty text means no added weight', () {
      expect(parseLoadKg('  '), (isValid: true, kg: null));
    });

    test('accepts a comma as the decimal separator', () {
      expect(parseLoadKg('2,5'), (isValid: true, kg: 2.5));
      expect(parseLoadKg(' 10 '), (isValid: true, kg: 10.0));
    });

    test('rejects text, negative values and values above the limit', () {
      expect(parseLoadKg('abc').isValid, isFalse);
      expect(parseLoadKg('-1').isValid, isFalse);
      expect(parseLoadKg('${WorkoutLimits.maxLoadKg + 1}').isValid, isFalse);
      expect(parseLoadKg('${WorkoutLimits.maxLoadKg}').isValid, isTrue);
    });
  });

  test('plan names follow the server limit after trimming', () {
    expect(isValidPlanName(' Repeaters '), isTrue);
    expect(isValidPlanName('   '), isFalse);
    expect(isValidPlanName('a' * WorkoutLimits.maxNameLength), isTrue);
    expect(isValidPlanName('a' * (WorkoutLimits.maxNameLength + 1)), isFalse);
  });

  group('session resume', () {
    final plan = _plan([_exercise(), _exercise()]);

    test('a running session within the plan can resume', () {
      expect(canResumeSession(_session(exerciseIndex: 1), plan), isTrue);
    });

    test('finished or recorded sessions do not resume', () {
      for (final status in [SessionStatus.completed, SessionStatus.recorded]) {
        expect(canResumeSession(_session(status: status), plan), isFalse);
      }
    });

    test('a session must point at an exercise of the same plan', () {
      expect(sessionFitsPlan(_session(exerciseIndex: 2), plan), isFalse);
      expect(sessionFitsPlan(_session(exerciseIndex: -1), plan), isFalse);
      expect(sessionFitsPlan(_session(), plan.copyWith(id: 'other')), isFalse);
    });
  });

  group('server view of a plan', () {
    test('counts editor sets until the plan has server sets', () {
      final edited = _plan([_exercise(sets: 3), _exercise(sets: 2)]);
      expect(edited.plannedSetCount, 5);

      const set = WorkoutSet(
        repetitions: 5,
        hangDurationSeconds: 7,
        restBetweenRepetitionsSeconds: 3,
        restAfterSetSeconds: 120,
        grips: [],
      );
      expect(edited.copyWith(serverSets: [set]).plannedSetCount, 1);
    });

    test('executions refer to the active version, then the latest', () {
      final plan = _plan(const []);
      expect(plan.executionVersion, 1);
      expect(plan.copyWith(serverVersion: 3).executionVersion, 3);
      expect(
        plan
            .copyWith(serverVersion: 3, activeServerVersion: 2)
            .executionVersion,
        2,
      );
    });
  });
}
