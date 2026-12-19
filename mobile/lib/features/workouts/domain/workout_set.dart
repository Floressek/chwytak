import 'package:freezed_annotation/freezed_annotation.dart';

import 'hold_assignment.dart';

part 'workout_set.freezed.dart';
part 'workout_set.g.dart';

/// One hand on one hold in a server-side set.
@freezed
abstract class SetGrip with _$SetGrip {
  const factory SetGrip({
    required Hand hand,
    required String holdId,
    required List<ClimbingFinger> fingers,
  }) = _SetGrip;

  factory SetGrip.fromJson(Map<String, dynamic> json) =>
      _$SetGripFromJson(json);
}

/// A set exactly as a server workout version defines it; durations in seconds.
@freezed
abstract class WorkoutSet with _$WorkoutSet {
  const factory WorkoutSet({
    required int repetitions,
    required int hangDurationSeconds,
    required int restBetweenRepetitionsSeconds,
    required int restAfterSetSeconds,
    required List<SetGrip> grips,
  }) = _WorkoutSet;

  factory WorkoutSet.fromJson(Map<String, dynamic> json) =>
      _$WorkoutSetFromJson(json);
}
