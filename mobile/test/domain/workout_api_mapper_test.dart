import 'package:chwytak/features/workouts/data/workout_api_mapper.dart';
import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/presentation/workout_labels.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _set({
  required String leftHold,
  required String rightHold,
  List<String> leftFingers = const ['MIDDLE', 'RING'],
  List<String> rightFingers = const ['INDEX', 'MIDDLE'],
}) => {
  'repetitions': 5,
  'hang_duration_seconds': 7,
  'rest_between_repetitions_seconds': 3,
  'rest_after_set_seconds': 120,
  'grips': [
    {'hand': 'LEFT', 'hold_id': leftHold, 'fingers': leftFingers},
    {'hand': 'RIGHT', 'hold_id': rightHold, 'fingers': rightFingers},
  ],
};

Map<String, dynamic> _workout(List<Map<String, dynamic>> sets) => {
  'id': '5d64f0e2-30c4-48b0-98ab-0f5ca9fb0f70',
  'name': 'Pocket repeaters',
  'hangboard_id': 'beastmaker-2000',
  'hangboard_version': 1,
  'sets': sets,
  'version': 2,
  'active_version': 2,
  'owner_id': '5bcb4e0f-26c2-4c60-8b0b-f2eb7afecf88',
  'created_at': '2026-12-01T10:00:00Z',
  'has_video': false,
};

void main() {
  test('maps different fingers for left and right hand on a hold', () {
    final workout = WorkoutApiMapper.fromApi(
      _workout([
        _set(leftHold: 'bm2000_upper_left', rightHold: 'bm2000_upper_right'),
      ]),
    );

    expect(workout.exercises, hasLength(1));
    final exercise = workout.exercises.single;
    final left = exercise.assignmentForHold('bm2000_upper_left')!;
    final right = exercise.assignmentForHold('bm2000_upper_right')!;
    expect(left.leftHand.fingers, [ClimbingFinger.middle, ClimbingFinger.ring]);
    expect(left.rightHand.enabled, isFalse);
    expect(right.rightHand.fingers, [
      ClimbingFinger.indexFinger,
      ClimbingFinger.middle,
    ]);
    expect(right.leftHand.enabled, isFalse);
  });

  test('keeps API series separate and serializes each series without merging grips', () {
    final workout = WorkoutApiMapper.fromApi(
      _workout([
        _set(leftHold: 'bm2000_upper_left', rightHold: 'bm2000_upper_right'),
        _set(
          leftHold: 'bm2000_bottom_left',
          rightHold: 'bm2000_bottom_right',
          leftFingers: const ['INDEX', 'MIDDLE'],
          rightFingers: const ['MIDDLE', 'RING'],
        ),
      ]),
    );

    expect(workout.exercises, hasLength(2));
    final definition = WorkoutApiMapper.toDefinition(workout);
    final sets = definition['sets']! as List<Map<String, Object?>>;
    expect(sets, hasLength(2));
    final firstGrips = sets[0]['grips']! as List<Map<String, Object?>>;
    final secondGrips = sets[1]['grips']! as List<Map<String, Object?>>;
    expect(firstGrips.map((grip) => grip['hold_id']), [
      'bm2000_upper_left',
      'bm2000_upper_right',
    ]);
    expect(secondGrips.map((grip) => grip['hold_id']), [
      'bm2000_bottom_left',
      'bm2000_bottom_right',
    ]);
    expect(firstGrips.first['fingers'], ['MIDDLE', 'RING']);
    expect(secondGrips.first['fingers'], ['INDEX', 'MIDDLE']);
  });

  group('plan details and set extras', () {
    const assignment = HoldAssignment(
      holdId: 'bm2000_upper_left',
      leftHand: HandGripConfiguration(
        fingers: [ClimbingFinger.middle, ClimbingFinger.ring],
      ),
      rightHand: HandGripConfiguration(enabled: false),
    );
    final edited = WorkoutTemplate(
      id: 'local',
      name: 'Pockets',
      subtitle: '',
      description: 'Blok siłowy',
      level: WorkoutLevel.advanced,
      goal: '',
      boardId: 'beastmaker-2000',
      warmupSeconds: 240,
      isSystem: false,
      createdAt: DateTime.utc(2026, 12, 1),
      exercises: const [
        WorkoutExercise(
          id: 'e1',
          name: 'Kieszonki',
          description: 'Aktywne barki',
          holdIds: ['bm2000_upper_left'],
          holdAssignments: [assignment],
          sets: 3,
          reps: 5,
          hangSeconds: 7,
          restSeconds: 3,
          setRestSeconds: 120,
          gripTypeBySet: ['half_crimp', null, 'open_hand'],
          loadKgBySet: [0, 2.5, null],
        ),
        WorkoutExercise(
          id: 'e2',
          name: 'Kieszonki',
          description: 'Aktywne barki',
          holdIds: ['bm2000_upper_left'],
          holdAssignments: [assignment],
          sets: 1,
          reps: 3,
          hangSeconds: 10,
          restSeconds: 3,
          setRestSeconds: 120,
        ),
      ],
    );

    test('are sent in API form, with no added load as an absent key', () {
      final definition = WorkoutApiMapper.toDefinition(edited);
      expect(
        (
          definition['description'],
          definition['level'],
          definition['warmup_seconds'],
        ),
        ('Blok siłowy', 'ADVANCED', 240),
      );
      final sets = definition['sets']! as List<Map<String, Object?>>;
      expect(sets, hasLength(4));
      expect(sets.first['exercise'], {
        'name': 'Kieszonki',
        'description': 'Aktywne barki',
      });
      expect(sets.map((set) => set['technique']), [
        'HALF_CRIMP',
        null,
        'OPEN_HAND',
        null,
      ]);
      expect(sets.map((set) => set['added_load_kg']), [null, 2.5, null, null]);
      expect(sets.first.containsKey('added_load_kg'), isFalse);
    });

    test('come back as the same exercises, split where sets differ', () {
      final definition = WorkoutApiMapper.toDefinition(edited);
      final restored = WorkoutApiMapper.fromApi(
        _workout([])..addAll(definition),
      );

      expect(restored.description, 'Blok siłowy');
      expect(restored.level, WorkoutLevel.advanced);
      expect(restored.warmupSeconds, 240);
      // Same label, different repetitions: two exercises with one name.
      expect(
        restored.exercises.map((exercise) => (exercise.name, exercise.sets)),
        [('Kieszonki', 3), ('Kieszonki', 1)],
      );
      final first = restored.exercises.first;
      expect(
        [for (var set = 1; set <= 3; set++) first.gripTypeForSet(set)],
        ['half_crimp', null, 'open_hand'],
      );
      expect(
        [for (var set = 1; set <= 3; set++) first.loadForSet(set)],
        [null, 2.5, null],
      );
      expect(first.assignmentForHold('bm2000_upper_left'), assignment);
      // Sending it again produces the same request.
      expect(
        WorkoutApiMapper.toDefinition(restored.copyWith(serverSets: null)),
        definition,
      );
    });

    test('sets of one label stay apart when a hold changes its fingers', () {
      Map<String, dynamic> labelled(List<String> fingers) =>
          _set(leftHold: 'a', rightHold: 'b', leftFingers: fingers)
            ..['exercise'] = {'name': 'Same', 'description': ''};
      final plan = WorkoutApiMapper.fromApi(
        _workout([
          labelled(['MIDDLE', 'RING']),
          labelled(['MIDDLE', 'RING']),
          labelled(['INDEX', 'MIDDLE']),
        ]),
      );

      expect(plan.exercises.map((exercise) => exercise.sets), [2, 1]);
    });

    test('an unedited plan from the panel is sent back unchanged', () {
      final sets = [
        _set(leftHold: 'a', rightHold: 'b'),
        _set(leftHold: 'c', rightHold: 'd'),
      ];
      final plan = WorkoutApiMapper.fromApi(_workout(sets));

      final definition = WorkoutApiMapper.toDefinition(plan);

      expect(definition['sets'], sets);
      expect(definition['level'], isNull);
      expect(plan.exercises.map((exercise) => exercise.name), [
        'Seria 1',
        'Seria 2',
      ]);
    });

    test('the techniques offered match the stored keys', () {
      expect(gripTechniqueLabels.keys, gripTechniqueKeys);
    });
  });
}
