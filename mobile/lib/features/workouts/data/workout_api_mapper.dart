import 'package:uuid/uuid.dart';

import '../domain/models.dart';

/// Maps the immutable backend set list without merging set-specific grip
/// assignments. One API set is represented as one single-set exercise in the
/// current UI model; this keeps hand/finger choices lossless when edited.
class WorkoutApiMapper {
  const WorkoutApiMapper._();
  static const _uuid = Uuid();

  static WorkoutTemplate fromApi(Map<String, dynamic> json) {
    final apiSets = (json['sets'] as List<dynamic>)
        .map(
          (item) =>
              WorkoutSetData.fromJson(Map<String, Object?>.from(item as Map)),
        )
        .toList();
    if (apiSets.isEmpty) {
      throw const FormatException('Plan z backendu nie zawiera żadnej serii.');
    }

    final exercises = <WorkoutExercise>[];
    for (var index = 0; index < apiSets.length; index++) {
      final set = apiSets[index];
      final holds = <String>{};
      final assignments = <String, HoldAssignment>{};
      for (final grip in set.grips) {
        holds.add(grip.holdId);
        final current =
            assignments[grip.holdId] ??
            HoldAssignment(
              holdId: grip.holdId,
              leftHand: const HandGripConfiguration(enabled: false),
              rightHand: const HandGripConfiguration(enabled: false),
            );
        final configuration = HandGripConfiguration(
          enabled: true,
          fingers: grip.fingers.map(_fingerFromApi).toList(),
        );
        assignments[grip.holdId] = grip.hand == 'LEFT'
            ? current.copyWith(leftHand: configuration)
            : current.copyWith(rightHand: configuration);
      }
      exercises.add(
        WorkoutExercise(
          id: _uuid.v4(),
          name: 'Seria ${index + 1}',
          description: 'Seria pobrana z wersji treningu na serwerze.',
          holdIds: holds.toList(),
          holdAssignments: assignments.values.toList(),
          sets: 1,
          reps: set.repetitions,
          hangSeconds: set.hangDurationSeconds,
          restSeconds: set.restBetweenRepetitionsSeconds,
          setRestSeconds: set.restAfterSetSeconds,
        ),
      );
    }

    final ownerId = json['owner_id'] as String?;
    final id = json['id'] as String;
    return WorkoutTemplate(
      id: id,
      name: json['name'] as String,
      subtitle: ownerId == null ? 'Trening wspólny' : 'Mój trening',
      description:
          'Plan zsynchronizowany z backendem. Zawiera ${apiSets.length} serii.',
      level: WorkoutLevel.beginner,
      goal: 'Trening chwytotablicowy',
      boardId: json['hangboard_id'] as String,
      exercises: exercises,
      warmupSeconds: 0,
      isSystem: ownerId == null,
      createdAt: DateTime.parse(json['created_at'] as String),
      serverId: id,
      serverVersion: json['version'] as int,
      activeServerVersion: json['active_version'] as int,
      ownerId: ownerId,
      hangboardVersion: json['hangboard_version'] as int,
      hasVideo: json['has_video'] as bool? ?? false,
      apiSets: apiSets,
    );
  }

  static Map<String, Object?> toDefinition(WorkoutTemplate workout) {
    final sets = workout.apiSets ?? _setsFromEditor(workout);
    if (sets.isEmpty) {
      throw ArgumentError('Trening musi zawierać co najmniej jedną serię.');
    }
    return {
      'name': workout.name.trim(),
      'hangboard_id': workout.boardId,
      'hangboard_version': workout.hangboardVersion,
      'sets': sets.map((item) => item.toJson()).toList(),
    };
  }

  static List<WorkoutSetData> _setsFromEditor(WorkoutTemplate workout) {
    final result = <WorkoutSetData>[];
    for (final exercise in workout.exercises) {
      for (var index = 1; index <= exercise.sets; index++) {
        final holdIds = exercise.holdsForSet(index);
        final grips = <WorkoutGripData>[];
        for (final hand in const ['LEFT', 'RIGHT']) {
          final matching = <String>[];
          for (final holdId in holdIds) {
            final assignment = exercise.assignmentForHold(holdId);
            if (assignment == null) continue;
            final configuration = hand == 'LEFT'
                ? assignment.leftHand
                : assignment.rightHand;
            if (configuration.enabled) matching.add(holdId);
          }
          if (matching.length > 1) {
            throw ArgumentError(
              'Dla jednej serii można przypisać maksymalnie jeden chwyt do ręki ${hand == 'LEFT' ? 'lewej' : 'prawej'}.',
            );
          }
          if (matching.isEmpty) continue;
          final holdId = matching.single;
          final assignment = exercise.assignmentForHold(holdId)!;
          final configuration = hand == 'LEFT'
              ? assignment.leftHand
              : assignment.rightHand;
          if (configuration.fingers.isEmpty) {
            throw ArgumentError(
              'Wybierz przynajmniej jeden palec dla każdego aktywnego chwytu.',
            );
          }
          grips.add(
            WorkoutGripData(
              hand: hand,
              holdId: holdId,
              fingers: configuration.fingers.map(_fingerToApi).toList(),
            ),
          );
        }
        if (grips.isEmpty) {
          throw ArgumentError(
            'Wybierz chwyt i skonfiguruj przynajmniej jedną rękę dla każdej serii.',
          );
        }
        result.add(
          WorkoutSetData(
            repetitions: exercise.reps,
            hangDurationSeconds: exercise.hangSeconds,
            restBetweenRepetitionsSeconds: exercise.restSeconds,
            restAfterSetSeconds: exercise.setRestSeconds,
            grips: grips,
          ),
        );
      }
    }
    return result;
  }

  static String _fingerToApi(ClimbingFinger finger) => switch (finger) {
    ClimbingFinger.thumb => 'THUMB',
    ClimbingFinger.indexFinger => 'INDEX',
    ClimbingFinger.middle => 'MIDDLE',
    ClimbingFinger.ring => 'RING',
    ClimbingFinger.little => 'LITTLE',
  };

  static ClimbingFinger _fingerFromApi(String finger) => switch (finger) {
    'THUMB' => ClimbingFinger.thumb,
    'INDEX' => ClimbingFinger.indexFinger,
    'MIDDLE' => ClimbingFinger.middle,
    'RING' => ClimbingFinger.ring,
    'LITTLE' => ClimbingFinger.little,
    _ => throw FormatException('Nieznany palec z backendu: $finger'),
  };
}
