import 'package:uuid/uuid.dart';

import '../domain/hold_assignment.dart';
import '../domain/workout.dart';
import '../domain/workout_rules.dart';
import '../domain/workout_set.dart';

/// Converts between the backend workout JSON and the domain plan. Each API set
/// becomes a single-set exercise, so per-set hand and finger choices survive
/// a round trip through the editor without being merged.
class WorkoutApiMapper {
  const WorkoutApiMapper._();
  static const _uuid = Uuid();

  static WorkoutTemplate fromApi(Map<String, dynamic> json) {
    final serverSets = [
      for (final item in json['sets'] as List<dynamic>)
        _setFromApi(Map<String, dynamic>.from(item as Map)),
    ];
    if (serverSets.isEmpty) {
      throw const FormatException('Plan z backendu nie zawiera żadnej serii.');
    }

    final exercises = <WorkoutExercise>[];
    for (var index = 0; index < serverSets.length; index++) {
      final set = serverSets[index];
      final assignments = <String, HoldAssignment>{};
      for (final grip in set.grips) {
        final current =
            assignments[grip.holdId] ??
            HoldAssignment(
              holdId: grip.holdId,
              leftHand: const HandGripConfiguration(enabled: false),
              rightHand: const HandGripConfiguration(enabled: false),
            );
        assignments[grip.holdId] = current.withHand(
          grip.hand,
          HandGripConfiguration(fingers: grip.fingers),
        );
      }
      exercises.add(
        WorkoutExercise(
          id: _uuid.v4(),
          name: 'Seria ${index + 1}',
          description: 'Seria pobrana z wersji treningu na serwerze.',
          holdIds: assignments.keys.toList(),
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
          'Plan zsynchronizowany z backendem. Zawiera ${serverSets.length} serii.',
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
      serverSets: serverSets,
    );
  }

  /// Request body for creating a plan or adding a version. Unedited downloads
  /// send their server sets back unchanged.
  static Map<String, Object?> toDefinition(WorkoutTemplate workout) {
    final sets = workout.serverSets ?? _setsFromEditor(workout);
    if (sets.isEmpty) {
      throw ArgumentError('Trening musi zawierać co najmniej jedną serię.');
    }
    return {
      'name': workout.name.trim(),
      'hangboard_id': workout.boardId,
      'hangboard_version': workout.hangboardVersion,
      'sets': sets.map(_setToApi).toList(),
    };
  }

  static List<WorkoutSet> _setsFromEditor(WorkoutTemplate workout) {
    final result = <WorkoutSet>[];
    for (final exercise in workout.exercises) {
      for (var setNumber = 1; setNumber <= exercise.sets; setNumber++) {
        final assignments = [
          for (final holdId in exercise.holdsForSet(setNumber))
            ?exercise.assignmentForHold(holdId),
        ];
        final crowdedHand = handWithSeveralHolds(assignments);
        if (crowdedHand != null) {
          throw ArgumentError(
            'Dla jednej serii można przypisać maksymalnie jeden chwyt do ręki '
            '${crowdedHand == Hand.left ? 'lewej' : 'prawej'}.',
          );
        }
        final grips = <SetGrip>[];
        for (final hand in Hand.values) {
          final assignment = assignments
              .where((item) => item.forHand(hand).enabled)
              .firstOrNull;
          if (assignment == null) continue;
          final configuration = assignment.forHand(hand);
          if (!configuration.isComplete) {
            throw ArgumentError(
              'Wybierz przynajmniej jeden palec dla każdego aktywnego chwytu.',
            );
          }
          grips.add(
            SetGrip(
              hand: hand,
              holdId: assignment.holdId,
              fingers: configuration.fingers,
            ),
          );
        }
        if (grips.isEmpty) {
          throw ArgumentError(
            'Wybierz chwyt i skonfiguruj przynajmniej jedną rękę dla każdej serii.',
          );
        }
        result.add(
          WorkoutSet(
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

  static WorkoutSet _setFromApi(Map<String, dynamic> json) => WorkoutSet(
    repetitions: json['repetitions'] as int,
    hangDurationSeconds: json['hang_duration_seconds'] as int,
    restBetweenRepetitionsSeconds:
        json['rest_between_repetitions_seconds'] as int,
    restAfterSetSeconds: json['rest_after_set_seconds'] as int,
    grips: [
      for (final item in json['grips'] as List<dynamic>)
        _gripFromApi(Map<String, dynamic>.from(item as Map)),
    ],
  );

  static SetGrip _gripFromApi(Map<String, dynamic> json) => SetGrip(
    hand: _handFromApi(json['hand'] as String),
    holdId: json['hold_id'] as String,
    fingers: [
      for (final finger in json['fingers'] as List<dynamic>)
        _fingerFromApi(finger as String),
    ],
  );

  static Map<String, Object?> _setToApi(WorkoutSet set) => {
    'repetitions': set.repetitions,
    'hang_duration_seconds': set.hangDurationSeconds,
    'rest_between_repetitions_seconds': set.restBetweenRepetitionsSeconds,
    'rest_after_set_seconds': set.restAfterSetSeconds,
    'grips': <Map<String, Object?>>[
      for (final grip in set.grips)
        {
          'hand': _handToApi(grip.hand),
          'hold_id': grip.holdId,
          'fingers': grip.fingers.map(_fingerToApi).toList(),
        },
    ],
  };

  static String _handToApi(Hand hand) => switch (hand) {
    Hand.left => 'LEFT',
    Hand.right => 'RIGHT',
  };

  static Hand _handFromApi(String hand) => switch (hand) {
    'LEFT' => Hand.left,
    'RIGHT' => Hand.right,
    _ => throw FormatException('Nieznana ręka z backendu: $hand'),
  };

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
