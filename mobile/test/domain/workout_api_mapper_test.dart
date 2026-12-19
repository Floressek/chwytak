import 'package:chwytak/features/workouts/data/workout_api_mapper.dart';
import 'package:chwytak/features/workouts/domain/hold_assignment.dart';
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
}
