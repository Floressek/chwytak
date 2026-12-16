import 'package:chwytak/features/workouts/domain/models.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  WorkoutExercise buildExercise({List<List<String>>? holdIdsBySet}) {
    return WorkoutExercise(
      id: 'exercise-1',
      name: 'Repeaters',
      description: 'Test',
      holdIds: const ['edge-left', 'edge-right'],
      holdIdsBySet: holdIdsBySet,
      sets: 3,
      reps: 6,
      hangSeconds: 7,
      restSeconds: 3,
      setRestSeconds: 180,
    );
  }

  test('returns a different hold selection for each set', () {
    final exercise = buildExercise(
      holdIdsBySet: const [
        ['edge-left', 'edge-right'],
        ['pocket-left', 'pocket-right'],
        ['jug-left', 'jug-right'],
      ],
    );

    expect(exercise.holdsForSet(1), ['edge-left', 'edge-right']);
    expect(exercise.holdsForSet(2), ['pocket-left', 'pocket-right']);
    expect(exercise.holdsForSet(3), ['jug-left', 'jug-right']);
  });

  test('falls back to legacy holdIds when set-specific data is absent', () {
    final exercise = buildExercise();

    expect(exercise.holdsForSet(1), ['edge-left', 'edge-right']);
    expect(exercise.holdsForSet(3), ['edge-left', 'edge-right']);
  });

  test('user workout creation preserves series-specific grips', () {
    final workout = createUserWorkout(
      name: 'Plan z różnymi chwytami',
      description: 'Test',
      level: WorkoutLevel.intermediate,
      boardId: 'beastmaker-1000',
      sets: 2,
      reps: 4,
      hangSeconds: 7,
      restSeconds: 3,
      setRestSeconds: 120,
      holdIds: ['edge-left'],
      holdIdsBySet: [
        ['edge-left'],
        ['pocket-right'],
      ],
    );

    expect(workout.exercises.single.holdsForSet(1), ['edge-left']);
    expect(workout.exercises.single.holdsForSet(2), ['pocket-right']);
  });

  test('duplicating a workout keeps per-set grip selections', () {
    final source = createUserWorkout(
      name: 'Plan źródłowy',
      description: 'Test',
      level: WorkoutLevel.intermediate,
      boardId: 'beastmaker-1000',
      sets: 2,
      reps: 4,
      hangSeconds: 7,
      restSeconds: 3,
      setRestSeconds: 120,
      holdIds: ['edge-left'],
      holdIdsBySet: [
        ['edge-left'],
        ['pocket-right'],
      ],
      gripTypeBySet: const ['open_hand', 'half_crimp'],
      loadKgBySet: const [0, 3.5],
    );

    final copy = duplicateWorkout(source);
    expect(copy.exercises.single.holdsForSet(1), ['edge-left']);
    expect(copy.exercises.single.holdsForSet(2), ['pocket-right']);
    expect(copy.exercises.single.gripTypeForSet(2), 'half_crimp');
    expect(copy.exercises.single.loadForSet(2), 3.5);
    expect(copy.exercises.single.id, isNot(source.exercises.single.id));
  });

  test('round-trips per-set hold selections through JSON', () {
    final exercise = buildExercise(
      holdIdsBySet: const [
        ['edge-left'],
        ['pocket-right'],
        ['jug-left', 'jug-right'],
      ],
    );

    final decoded = WorkoutExercise.fromJson(exercise.toJson());

    expect(decoded.holdsForSet(1), ['edge-left']);
    expect(decoded.holdsForSet(2), ['pocket-right']);
    expect(decoded.holdsForSet(3), ['jug-left', 'jug-right']);
    expect(decoded.allHoldIds.toSet(), {
      'edge-left',
      'pocket-right',
      'jug-left',
      'jug-right',
      'edge-right',
    });
  });

  test('per-set grip technique and load survive JSON round-trip', () {
    const exercise = WorkoutExercise(
      id: 'variable-sets',
      name: 'Variable grip and load',
      description: 'Test',
      holdIds: ['edge-left'],
      holdIdsBySet: [
        ['edge-left'],
        ['pocket-right'],
        ['jug-left'],
      ],
      sets: 3,
      reps: 4,
      hangSeconds: 7,
      restSeconds: 3,
      setRestSeconds: 120,
      gripType: 'open_hand',
      loadKg: 0,
      gripTypeBySet: ['open_hand', 'half_crimp', 'three_finger_drag'],
      loadKgBySet: [0, 2.5, 5],
    );

    final decoded = WorkoutExercise.fromJson(exercise.toJson());
    expect(decoded.gripTypeForSet(1), 'open_hand');
    expect(decoded.gripTypeForSet(2), 'half_crimp');
    expect(decoded.gripTypeForSet(3), 'three_finger_drag');
    expect(decoded.loadForSet(1), 0);
    expect(decoded.loadForSet(2), 2.5);
    expect(decoded.loadForSet(3), 5);
    expect(decoded.gripTypeForSet(4), 'open_hand');
    expect(decoded.loadForSet(4), 0);
  });

  test('grip technique and additional load survive JSON round-trip', () {
    const exercise = WorkoutExercise(
      id: 'weighted-hangs',
      name: 'Weighted half crimp',
      description: 'Test',
      holdIds: ['edge-left', 'edge-right'],
      sets: 4,
      reps: 1,
      hangSeconds: 8,
      restSeconds: 0,
      setRestSeconds: 180,
      gripType: 'half_crimp',
      loadKg: 7.5,
    );

    final decoded = WorkoutExercise.fromJson(exercise.toJson());
    expect(decoded.gripType, 'half_crimp');
    expect(decoded.loadKg, 7.5);
  });

  test('a workout can contain several exercises with separate set grips', () {
    final workout = WorkoutTemplate(
      id: 'multi-exercise',
      name: 'Mixed session',
      subtitle: 'Test',
      description: 'Test',
      level: WorkoutLevel.intermediate,
      goal: 'Test',
      boardId: 'beastmaker-1000',
      warmupSeconds: 240,
      isSystem: false,
      createdAt: DateTime.utc(2026, 11, 13),
      exercises: [
        buildExercise(
          holdIdsBySet: const [
            ['edge-left'],
            ['pocket-left'],
            ['jug-left'],
          ],
        ),
        const WorkoutExercise(
          id: 'second-exercise',
          name: 'Second',
          description: 'Test',
          holdIds: ['edge-right'],
          sets: 2,
          reps: 3,
          hangSeconds: 6,
          restSeconds: 4,
          setRestSeconds: 120,
          gripType: 'open_hand',
        ),
      ],
    );

    final restored = WorkoutTemplate.fromJson(workout.toJson());
    expect(restored.exercises, hasLength(2));
    expect(restored.exercises.first.holdsForSet(3), ['jug-left']);
    expect(restored.exercises.last.gripType, 'open_hand');
  });
  test(
    'hold assignments persist independent left and right fingers per hold',
    () {
      const assignment = HoldAssignment(
        holdId: 'bm2000-two-pocket-l',
        leftHand: HandGripConfiguration(
          enabled: true,
          fingers: [ClimbingFinger.middle, ClimbingFinger.ring],
        ),
        rightHand: HandGripConfiguration(
          enabled: true,
          fingers: [ClimbingFinger.indexFinger, ClimbingFinger.middle],
        ),
      );
      final restored = HoldAssignment.fromJson(assignment.toJson());

      expect(restored.holdId, assignment.holdId);
      expect(restored.leftHand.fingers, [
        ClimbingFinger.middle,
        ClimbingFinger.ring,
      ]);
      expect(restored.rightHand.fingers, [
        ClimbingFinger.indexFinger,
        ClimbingFinger.middle,
      ]);
      expect(restored.leftHand.enabled, isTrue);
      expect(restored.rightHand.enabled, isTrue);
    },
  );

  test('legacy JSON finger name index is preserved while using the renamed enum member', () {
    final restored = HandGripConfiguration.fromJson({
      'enabled': true,
      'fingers': ['index'],
    });
    expect(restored.fingers, [ClimbingFinger.indexFinger]);
    expect(restored.toJson()['fingers'], ['index']);
  });

  test('legacy workout JSON without finger assignments remains readable', () {
    final legacyJson = buildExercise().toJson()..remove('holdAssignments');
    final restored = WorkoutExercise.fromJson(legacyJson);

    expect(restored.holdAssignments, isEmpty);
    expect(restored.holdIds, ['edge-left', 'edge-right']);
  });

  test('workout exercise JSON stores per-hold hand and finger assignments', () {
    const exercise = WorkoutExercise(
      id: 'finger-specific',
      name: 'Two finger pockets',
      description: 'Test',
      holdIds: ['bm2000-two-pocket-l'],
      holdAssignments: [
        HoldAssignment(
          holdId: 'bm2000-two-pocket-l',
          leftHand: HandGripConfiguration(
            fingers: [ClimbingFinger.middle, ClimbingFinger.ring],
          ),
          rightHand: HandGripConfiguration(enabled: false, fingers: []),
        ),
      ],
      sets: 3,
      reps: 5,
      hangSeconds: 7,
      restSeconds: 3,
      setRestSeconds: 180,
    );

    final restored = WorkoutExercise.fromJson(exercise.toJson());
    final assignment = restored.assignmentForHold('bm2000-two-pocket-l')!;
    expect(assignment.leftHand.fingers, [
      ClimbingFinger.middle,
      ClimbingFinger.ring,
    ]);
    expect(assignment.rightHand.enabled, isFalse);
    expect(assignment.rightHand.fingers, isEmpty);
  });
}
