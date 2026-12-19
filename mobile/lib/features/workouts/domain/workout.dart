import 'package:freezed_annotation/freezed_annotation.dart';

import 'hold_assignment.dart';
import 'workout_set.dart';

part 'workout.freezed.dart';
part 'workout.g.dart';

enum WorkoutLevel { beginner, intermediate, advanced }

/// Grip techniques the app offers, by the key a plan stores.
const gripTechniqueKeys = [
  'open_hand',
  'half_crimp',
  'full_crimp',
  'three_finger_drag',
  'two_finger_pocket',
];

/// Exercise of a plan as the editor builds it: `sets` x `reps` hangs, with
/// optional per-set holds, technique and load. Set numbers are one-based.
@freezed
abstract class WorkoutExercise with _$WorkoutExercise {
  const factory WorkoutExercise({
    required String id,
    required String name,
    required String description,

    /// Holds used by every set unless [holdIdsBySet] overrides a set.
    required List<String> holdIds,
    List<List<String>>? holdIdsBySet,
    @Default(<HoldAssignment>[]) List<HoldAssignment> holdAssignments,
    required int sets,
    required int reps,
    required int hangSeconds,
    required int restSeconds,
    required int setRestSeconds,
    String? gripType,
    double? loadKg,
    List<String?>? gripTypeBySet,
    List<double?>? loadKgBySet,
  }) = _WorkoutExercise;

  const WorkoutExercise._();

  factory WorkoutExercise.fromJson(Map<String, dynamic> json) =>
      _$WorkoutExerciseFromJson(json);

  List<String> holdsForSet(int setNumber) {
    final selections = holdIdsBySet;
    final index = setNumber - 1;
    if (selections == null || index < 0 || index >= selections.length) {
      return holdIds;
    }
    return selections[index];
  }

  HoldAssignment? assignmentForHold(String holdId) {
    for (final assignment in holdAssignments) {
      if (assignment.holdId == holdId) return assignment;
    }
    return null;
  }

  /// Every hold used by any set, without duplicates.
  List<String> get allHoldIds => {
    ...holdIds,
    for (final setHolds in holdIdsBySet ?? const <List<String>>[]) ...setHolds,
  }.toList();

  /// True when every used hold has a complete hand and finger assignment.
  bool get isFullyConfigured => allHoldIds.every(
    (holdId) => assignmentForHold(holdId)?.isComplete ?? false,
  );

  String? gripTypeForSet(int setNumber) {
    final values = gripTypeBySet;
    final index = setNumber - 1;
    if (values == null || index < 0 || index >= values.length) return gripType;
    return values[index] ?? gripType;
  }

  double? loadForSet(int setNumber) {
    final values = loadKgBySet;
    final index = setNumber - 1;
    if (values == null || index < 0 || index >= values.length) return loadKg;
    return values[index];
  }
}

/// A training plan. Server identity fields stay null until the first sync.
@freezed
abstract class WorkoutTemplate with _$WorkoutTemplate {
  const factory WorkoutTemplate({
    required String id,
    required String name,
    required String subtitle,
    required String description,

    /// Null when the author has not rated the plan.
    WorkoutLevel? level,
    required String goal,
    required String boardId,
    required List<WorkoutExercise> exercises,
    required int warmupSeconds,
    required bool isSystem,
    required DateTime createdAt,
    String? serverId,
    int? serverVersion,
    int? activeServerVersion,
    String? ownerId,
    @Default(1) int hangboardVersion,
    @Default(false) bool hasVideo,

    /// Sets of the downloaded server version, sent back unchanged until edited.
    List<WorkoutSet>? serverSets,
  }) = _WorkoutTemplate;

  const WorkoutTemplate._();

  factory WorkoutTemplate.fromJson(Map<String, dynamic> json) =>
      _$WorkoutTemplateFromJson(json);

  /// Version a new execution refers to; 1 before the plan reaches the server.
  int get executionVersion => activeServerVersion ?? serverVersion ?? 1;

  /// Number of sets the server receives for this plan.
  int get plannedSetCount =>
      serverSets?.length ??
      exercises.fold(0, (total, exercise) => total + exercise.sets);

  bool get isFullyConfigured =>
      exercises.isNotEmpty &&
      exercises.every((exercise) => exercise.isFullyConfigured);

  /// Rounded up, including warm-up and every planned rest.
  int get estimatedMinutes {
    final activeSeconds = exercises.fold<int>(0, (total, exercise) {
      final hangs = exercise.sets * exercise.reps * exercise.hangSeconds;
      final repRests =
          exercise.sets *
          (exercise.reps > 1 ? exercise.reps - 1 : 0) *
          exercise.restSeconds;
      final setRests =
          (exercise.sets > 1 ? exercise.sets - 1 : 0) * exercise.setRestSeconds;
      return total + hangs + repRests + setRests;
    });
    final exerciseRestSeconds = exercises
        .take(exercises.isEmpty ? 0 : exercises.length - 1)
        .fold<int>(0, (total, exercise) => total + exercise.setRestSeconds);
    return ((activeSeconds + warmupSeconds + exerciseRestSeconds) / 60).ceil();
  }
}
