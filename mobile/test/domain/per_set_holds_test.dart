import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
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

  test('falls back to shared holdIds when set-specific data is absent', () {
    final exercise = buildExercise();

    expect(exercise.holdsForSet(1), ['edge-left', 'edge-right']);
    expect(exercise.holdsForSet(3), ['edge-left', 'edge-right']);
  });

  test('duplicating a workout keeps per-set grips with fresh identity', () {
    final source = WorkoutTemplate(
      id: 'source',
      name: 'Plan źródłowy',
      subtitle: 'Test',
      description: 'Test',
      level: WorkoutLevel.intermediate,
      goal: 'Test',
      boardId: 'beastmaker-1000',
      warmupSeconds: 120,
      isSystem: true,
      createdAt: DateTime.utc(2026, 11, 13),
      serverId: 'server-plan',
      serverVersion: 4,
      hangboardVersion: 3,
      exercises: [
        buildExercise(
          holdIdsBySet: const [
            ['edge-left'],
            ['pocket-right'],
            ['jug-left'],
          ],
        ).copyWith(
          gripTypeBySet: const ['open_hand', 'half_crimp', 'open_hand'],
          loadKgBySet: const [0, 3.5, 0],
        ),
      ],
    );
    var counter = 0;
    final now = DateTime.utc(2026, 12, 19);

    final copy = duplicateWorkout(
      source,
      newId: () => 'id-${counter++}',
      now: now,
    );

    expect(copy.id, 'id-0');
    expect(copy.exercises.single.id, 'id-1');
    expect(copy.name, 'Plan źródłowy – kopia');
    expect(copy.createdAt, now);
    expect(copy.isSystem, isFalse);
    expect(copy.serverId, isNull);
    expect(copy.serverVersion, isNull);
    expect(copy.hangboardVersion, 3);
    expect(copy.exercises.single.holdsForSet(2), ['pocket-right']);
    expect(copy.exercises.single.gripTypeForSet(2), 'half_crimp');
    expect(copy.exercises.single.loadForSet(2), 3.5);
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

  test('exercise JSON without finger assignments decodes to none', () {
    final json = buildExercise().toJson()..remove('holdAssignments');
    final restored = WorkoutExercise.fromJson(json);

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
