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

/// Names the exercise a server set belongs to; consecutive sets with an equal
/// label form one exercise.
@freezed
abstract class SetExercise with _$SetExercise {
  const factory SetExercise({
    required String name,
    @Default('') String description,
  }) = _SetExercise;

  factory SetExercise.fromJson(Map<String, dynamic> json) =>
      _$SetExerciseFromJson(json);
}

/// A set exactly as a server workout version defines it; durations in seconds.
/// The technique keeps the API value, such as `HALF_CRIMP`.
@freezed
abstract class WorkoutSet with _$WorkoutSet {
  const factory WorkoutSet({
    required int repetitions,
    required int hangDurationSeconds,
    required int restBetweenRepetitionsSeconds,
    required int restAfterSetSeconds,
    required List<SetGrip> grips,
    SetExercise? exercise,
    String? technique,
    double? addedLoadKg,
  }) = _WorkoutSet;

  factory WorkoutSet.fromJson(Map<String, dynamic> json) =>
      _$WorkoutSetFromJson(json);
}
