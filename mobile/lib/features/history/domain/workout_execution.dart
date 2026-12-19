import 'package:freezed_annotation/freezed_annotation.dart';

part 'workout_execution.freezed.dart';
part 'workout_execution.g.dart';

/// A recorded workout. Entries recorded here reuse the session ID, so saving
/// one session twice cannot create two entries; downloaded ones use
/// `server-<id>`.
@freezed
abstract class WorkoutExecution with _$WorkoutExecution {
  const factory WorkoutExecution({
    required String id,
    required String workoutLocalId,
    required int workoutVersion,
    required DateTime performedAt,
    String? serverExecutionId,
    @Default(false) bool isSynced,
  }) = _WorkoutExecution;

  factory WorkoutExecution.fromJson(Map<String, dynamic> json) =>
      _$WorkoutExecutionFromJson(json);
}
