import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../domain/hold_assignment.dart';
import '../domain/workout.dart';
import '../domain/workout_rules.dart';
import '../domain/workout_set.dart';

/// Converts between the backend workout JSON and the domain plan.
///
/// The API stores a flat list of sets, each with an optional exercise label.
/// Consecutive sets with the same label become one exercise only when nothing
/// is lost: equal repetitions and rests, and every hold used with the same
/// hands and fingers in each of them. Other sets stay separate exercises.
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

    final ownerId = json['owner_id'] as String?;
    final id = json['id'] as String;
    return WorkoutTemplate(
      id: id,
      name: json['name'] as String,
      subtitle: ownerId == null ? 'Trening wspólny' : 'Mój trening',
      description: json['description'] as String? ?? '',
      level: _levelFromApi(json['level'] as String?),
      goal: 'Trening chwytotablicowy',
      boardId: json['hangboard_id'] as String,
      exercises: _exercisesFromSets(serverSets),
      warmupSeconds: json['warmup_seconds'] as int? ?? 0,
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
      'description': workout.description.trim(),
      'level': workout.level?.name.toUpperCase(),
      'warmup_seconds': workout.warmupSeconds,
      'hangboard_id': workout.boardId,
      'hangboard_version': workout.hangboardVersion,
      'sets': sets.map(_setToApi).toList(),
    };
  }

  static List<WorkoutExercise> _exercisesFromSets(List<WorkoutSet> sets) {
    final groups = <List<WorkoutSet>>[];
    for (final set in sets) {
      final group = groups.lastOrNull;
      if (group != null && _canJoin(group, set)) {
        group.add(set);
      } else {
        groups.add([set]);
      }
    }
    var firstSetNumber = 1;
    return [
      for (final group in groups)
        _exercise(group, (firstSetNumber += group.length) - group.length),
    ];
  }

  static bool _canJoin(List<WorkoutSet> group, WorkoutSet next) {
    final first = group.first;
    if (first.exercise == null ||
        first.exercise != next.exercise ||
        first.repetitions != next.repetitions ||
        first.hangDurationSeconds != next.hangDurationSeconds ||
        first.restBetweenRepetitionsSeconds !=
            next.restBetweenRepetitionsSeconds ||
        first.restAfterSetSeconds != next.restAfterSetSeconds) {
      return false;
    }
    // An exercise stores one hand and finger choice per hold.
    final known = _mergedAssignments(group);
    return _assignmentsOf(next).entries.every(
      (entry) => known[entry.key] == null || known[entry.key] == entry.value,
    );
  }

  static WorkoutExercise _exercise(List<WorkoutSet> group, int setNumber) {
    final first = group.first;
    final holdsBySet = [
      for (final set in group) _assignmentsOf(set).keys.toList(),
    ];
    final techniques = [
      for (final set in group) _techniqueFromApi(set.technique),
    ];
    final loads = [for (final set in group) set.addedLoadKg];
    final sameHolds = holdsBySet.every(
      (holds) => listEquals(holds, holdsBySet.first),
    );
    bool allSame(List<Object?> values) =>
        values.every((value) => value == values.first);
    return WorkoutExercise(
      id: _uuid.v4(),
      name: first.exercise?.name ?? 'Seria $setNumber',
      description: first.exercise?.description ?? '',
      holdIds: holdsBySet.first,
      holdIdsBySet: sameHolds ? null : holdsBySet,
      holdAssignments: _mergedAssignments(group).values.toList(),
      sets: group.length,
      reps: first.repetitions,
      hangSeconds: first.hangDurationSeconds,
      restSeconds: first.restBetweenRepetitionsSeconds,
      setRestSeconds: first.restAfterSetSeconds,
      // A shared value only when all sets agree: per-set lookups fall back to
      // it, which would give an unset set another set's technique.
      gripType: allSame(techniques) ? techniques.first : null,
      gripTypeBySet: allSame(techniques) ? null : techniques,
      loadKg: allSame(loads) ? loads.first : null,
      loadKgBySet: allSame(loads) ? null : loads,
    );
  }

  /// Hand and finger choice of each hold in one set, in grip order.
  static Map<String, HoldAssignment> _assignmentsOf(WorkoutSet set) {
    final result = <String, HoldAssignment>{};
    for (final grip in set.grips) {
      final current =
          result[grip.holdId] ??
          HoldAssignment(
            holdId: grip.holdId,
            leftHand: const HandGripConfiguration(enabled: false),
            rightHand: const HandGripConfiguration(enabled: false),
          );
      result[grip.holdId] = current.withHand(
        grip.hand,
        HandGripConfiguration(fingers: grip.fingers),
      );
    }
    return result;
  }

  static Map<String, HoldAssignment> _mergedAssignments(
    List<WorkoutSet> sets,
  ) => {for (final set in sets) ..._assignmentsOf(set)};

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
        final load = exercise.loadForSet(setNumber);
        result.add(
          WorkoutSet(
            repetitions: exercise.reps,
            hangDurationSeconds: exercise.hangSeconds,
            restBetweenRepetitionsSeconds: exercise.restSeconds,
            restAfterSetSeconds: exercise.setRestSeconds,
            grips: grips,
            exercise: SetExercise(
              name: exercise.name.trim(),
              description: exercise.description.trim(),
            ),
            technique: _techniqueToApi(exercise.gripTypeForSet(setNumber)),
            // The API has no zero load: no added weight is sent as absent.
            addedLoadKg: load == null || load <= 0 ? null : load,
          ),
        );
      }
    }
    return result;
  }

  static WorkoutSet _setFromApi(Map<String, dynamic> json) {
    final exercise = json['exercise'] as Map<String, dynamic>?;
    return WorkoutSet(
      repetitions: json['repetitions'] as int,
      hangDurationSeconds: json['hang_duration_seconds'] as int,
      restBetweenRepetitionsSeconds:
          json['rest_between_repetitions_seconds'] as int,
      restAfterSetSeconds: json['rest_after_set_seconds'] as int,
      grips: [
        for (final item in json['grips'] as List<dynamic>)
          _gripFromApi(Map<String, dynamic>.from(item as Map)),
      ],
      exercise: exercise == null
          ? null
          : SetExercise(
              name: exercise['name'] as String,
              description: exercise['description'] as String? ?? '',
            ),
      technique: json['technique'] as String?,
      addedLoadKg: (json['added_load_kg'] as num?)?.toDouble(),
    );
  }

  static SetGrip _gripFromApi(Map<String, dynamic> json) => SetGrip(
    hand: _handFromApi(json['hand'] as String),
    holdId: json['hold_id'] as String,
    fingers: [
      for (final finger in json['fingers'] as List<dynamic>)
        _fingerFromApi(finger as String),
    ],
  );

  /// Optional keys are left out when unset, so the body stays valid for API
  /// versions that predate them.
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
    if (set.exercise case final exercise?)
      'exercise': {'name': exercise.name, 'description': exercise.description},
    'technique': ?set.technique,
    'added_load_kg': ?set.addedLoadKg,
  };

  static WorkoutLevel? _levelFromApi(String? level) => level == null
      ? null
      : WorkoutLevel.values.asNameMap()[level.toLowerCase()];

  static String? _techniqueToApi(String? key) =>
      gripTechniqueKeys.contains(key) ? key!.toUpperCase() : null;

  static String? _techniqueFromApi(String? value) {
    final key = value?.toLowerCase();
    return gripTechniqueKeys.contains(key) ? key : null;
  }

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
