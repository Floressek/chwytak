import 'package:freezed_annotation/freezed_annotation.dart';

import '../../boards/domain/board.dart';
import 'hold_assignment.dart';
import 'workout.dart';
import 'workout_limits.dart';
import 'workout_rules.dart';

part 'workout_draft.freezed.dart';

/// One exercise as the editor holds it. Numbers stay as typed, so half-typed
/// input survives until the user saves. Per-set lists are used only in
/// [perSet] mode and then have one entry per set.
@freezed
abstract class ExerciseDraft with _$ExerciseDraft {
  const factory ExerciseDraft({
    required String id,
    required String name,
    @Default('') String description,
    @Default('3') String sets,
    @Default('5') String reps,
    @Default('7') String hangSeconds,
    @Default('3') String restSeconds,
    @Default('180') String setRestSeconds,

    /// Grip technique key and load text of every set outside [perSet] mode.
    String? gripType,
    @Default('') String load,
    @Default(<String>{}) Set<String> holds,
    @Default(false) bool perSet,
    @Default(<Set<String>>[]) List<Set<String>> holdsBySet,
    @Default(<String?>[]) List<String?> gripTypeBySet,
    @Default(<String>[]) List<String> loadBySet,

    /// Hand and finger choices by hold ID, kept while a hold is deselected.
    @Default(<String, HoldAssignment>{})
    Map<String, HoldAssignment> assignments,

    /// The set whose holds and parameters the editor shows in [perSet] mode.
    @Default(0) int activeSet,
    @Default(true) bool expanded,
  }) = _ExerciseDraft;

  const ExerciseDraft._();

  /// A plan's exercise. Without [preserveHolds] its holds are dropped, e.g.
  /// when they belong to a board that no longer exists.
  factory ExerciseDraft.fromExercise(
    WorkoutExercise exercise, {
    bool preserveHolds = true,
  }) {
    final perSet =
        exercise.holdIdsBySet != null ||
        exercise.gripTypeBySet != null ||
        exercise.loadKgBySet != null;
    final holds = preserveHolds ? exercise.holdIds.toSet() : <String>{};
    final load = exercise.loadKg == null ? '' : formatLoadKg(exercise.loadKg!);
    return ExerciseDraft(
      id: exercise.id,
      name: exercise.name,
      description: exercise.description,
      sets: '${exercise.sets}',
      reps: '${exercise.reps}',
      hangSeconds: '${exercise.hangSeconds}',
      restSeconds: '${exercise.restSeconds}',
      setRestSeconds: '${exercise.setRestSeconds}',
      gripType: exercise.gripType,
      load: load,
      holds: holds,
      perSet: perSet,
      holdsBySet: !perSet
          ? const []
          : preserveHolds
          ? [
              for (final set
                  in exercise.holdIdsBySet ??
                      List.filled(exercise.sets, exercise.holdIds))
                set.toSet(),
            ]
          : List.generate(exercise.sets, (_) => <String>{}),
      gripTypeBySet: !perSet
          ? const []
          : exercise.gripTypeBySet ??
                List.filled(exercise.sets, exercise.gripType),
      loadBySet: !perSet
          ? const []
          : [
              for (final kg
                  in exercise.loadKgBySet ??
                      List.filled(exercise.sets, exercise.loadKg))
                kg == null ? '' : formatLoadKg(kg),
            ],
      assignments: preserveHolds
          ? {
              for (final holdId in exercise.allHoldIds)
                holdId: HoldAssignment.empty(holdId),
              for (final assignment in exercise.holdAssignments)
                assignment.holdId: assignment,
            }
          : const {},
      expanded: false,
    ).resized();
  }

  /// Reads the stored draft format; numbers may be stored as text or ints.
  factory ExerciseDraft.fromJson(Map<String, Object?> json) {
    List<String> ids(Object? raw) =>
        (raw as List<Object?>? ?? const []).whereType<String>().toList();
    final rawBySet = json['holdIdsBySet'] as List<Object?>?;
    final perSet =
        json['useDifferentHoldsPerSet'] as bool? ?? (rawBySet != null);
    return ExerciseDraft(
      id: json['id']! as String,
      name: json['name'] as String? ?? 'Ćwiczenie',
      description: json['description'] as String? ?? '',
      sets: '${json['sets'] ?? 3}',
      reps: '${json['reps'] ?? 5}',
      hangSeconds: '${json['hangSeconds'] ?? 7}',
      restSeconds: '${json['restSeconds'] ?? 3}',
      setRestSeconds: '${json['setRestSeconds'] ?? 180}',
      gripType: json['gripType'] as String?,
      load: json['loadKg'] as String? ?? '',
      holds: ids(json['selectedHoldIds']).toSet(),
      perSet: perSet,
      holdsBySet: [
        if (perSet)
          for (final set in rawBySet ?? const <Object?>[]) ids(set).toSet(),
      ],
      gripTypeBySet: [
        if (perSet)
          for (final grip in json['gripTypeBySet'] as List<Object?>? ?? [])
            grip as String?,
      ],
      loadBySet: [
        if (perSet)
          for (final load in json['loadTextsPerSet'] as List<Object?>? ?? [])
            load as String? ?? '',
      ],
      assignments: {
        for (final assignment in [
          for (final raw in json['holdAssignments'] as List<Object?>? ?? [])
            HoldAssignment.fromJson(raw! as Map<String, dynamic>),
        ])
          assignment.holdId: assignment,
      },
    ).resized();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'sets': sets,
    'reps': reps,
    'hangSeconds': hangSeconds,
    'restSeconds': restSeconds,
    'setRestSeconds': setRestSeconds,
    'selectedHoldIds': holds.toList()..sort(),
    'useDifferentHoldsPerSet': perSet,
    'holdIdsBySet': perSet
        ? [for (final set in holdsBySet) set.toList()]
        : null,
    'gripType': gripType,
    'gripTypeBySet': perSet ? gripTypeBySet : null,
    'loadKg': load,
    'loadTextsPerSet': perSet ? loadBySet : null,
    'holdAssignments': [
      for (final assignment in assignments.values) assignment.toJson(),
    ],
  };

  /// The typed set count, or 3 while the field does not hold a number.
  int get setCount => int.tryParse(sets) ?? 3;

  /// Holds of the set the editor shows: the active one in [perSet] mode.
  Set<String> get shownHolds =>
      perSet && activeSet < holdsBySet.length ? holdsBySet[activeSet] : holds;

  /// Every hold any set uses.
  Set<String> get allHolds =>
      perSet ? {for (final set in holdsBySet) ...set} : holds;

  HoldAssignment assignmentFor(String holdId) =>
      assignments[holdId] ?? HoldAssignment.empty(holdId);

  /// Gives every per-set list one entry per set; new sets copy the last.
  ExerciseDraft resized([int? count]) {
    final target = count ?? setCount;
    if (!perSet || target < 1) return this;
    List<T> fit<T>(List<T> values, T fallback) => [
      for (var index = 0; index < target; index++)
        index < values.length
            ? values[index]
            : (values.isEmpty ? fallback : values.last),
    ];
    return copyWith(
      holdsBySet: [
        for (final set in fit(holdsBySet, holds)) {...set},
      ],
      gripTypeBySet: fit(gripTypeBySet, gripType),
      loadBySet: fit(loadBySet, load),
      activeSet: activeSet.clamp(0, target - 1),
    );
  }

  /// Stores the set count text and, once it is a valid number, resizes the
  /// per-set lists.
  ExerciseDraft withSets(String text) {
    final updated = copyWith(sets: text);
    final count = int.tryParse(text);
    return count != null && WorkoutLimits.sets.contains(count)
        ? updated.resized(count)
        : updated;
  }

  /// Selects or deselects a hold of the shown set.
  ExerciseDraft toggleHold(String holdId) {
    final shown = shownHolds;
    final selected = shown.contains(holdId)
        ? ({...shown}..remove(holdId))
        : {...shown, holdId};
    final withAssignment = {
      ...assignments,
      if (!assignments.containsKey(holdId))
        holdId: HoldAssignment.empty(holdId),
    };
    if (!perSet) {
      return copyWith(holds: selected, assignments: withAssignment);
    }
    return copyWith(
      holdsBySet: [
        for (var index = 0; index < holdsBySet.length; index++)
          index == activeSet ? selected : holdsBySet[index],
      ],
      assignments: withAssignment,
    );
  }

  ExerciseDraft withHand(String holdId, Hand hand, {required bool enabled}) {
    final assignment = assignmentFor(holdId);
    final config = assignment.forHand(hand).copyWith(enabled: enabled);
    return _withAssignment(assignment.withHand(hand, config));
  }

  /// Adds the finger to the hand on the hold, or removes it.
  ExerciseDraft toggleFinger(String holdId, Hand hand, ClimbingFinger finger) {
    final assignment = assignmentFor(holdId);
    final config = assignment.forHand(hand);
    final fingers = config.fingers.contains(finger)
        ? ([...config.fingers]..remove(finger))
        : [...config.fingers, finger];
    return _withAssignment(
      assignment.withHand(hand, config.copyWith(fingers: fingers)),
    );
  }

  ExerciseDraft _withAssignment(HoldAssignment assignment) =>
      copyWith(assignments: {...assignments, assignment.holdId: assignment});

  /// Switches between one setting for all sets and a setting per set. On,
  /// every set starts from the shared values; off, the first set's values
  /// become the shared ones.
  ExerciseDraft withPerSet(bool enabled) {
    if (enabled == perSet) return this;
    if (enabled) {
      final count = setCount;
      return copyWith(
        perSet: true,
        holdsBySet: [
          for (var i = 0; i < count; i++) {...holds},
        ],
        gripTypeBySet: List.filled(count, gripType),
        loadBySet: List.filled(count, load),
        activeSet: 0,
      );
    }
    return copyWith(
      perSet: false,
      holds: holdsBySet.isEmpty ? holds : {...holdsBySet.first},
      gripType: gripTypeBySet.isEmpty ? gripType : gripTypeBySet.first,
      load: loadBySet.isEmpty ? load : loadBySet.first,
      holdsBySet: const [],
      gripTypeBySet: const [],
      loadBySet: const [],
      activeSet: 0,
    );
  }

  /// Gives every other set the holds, technique and load of the shown set.
  ExerciseDraft copyShownSetToOthers() {
    if (!perSet || activeSet >= holdsBySet.length) return this;
    final count = holdsBySet.length;
    return copyWith(
      holdsBySet: [
        for (var i = 0; i < count; i++) {...holdsBySet[activeSet]},
      ],
      gripTypeBySet: List.filled(count, gripTypeBySet[activeSet]),
      loadBySet: List.filled(count, loadBySet[activeSet]),
    );
  }

  ExerciseDraft withGrip(String? grip) {
    if (!perSet) return copyWith(gripType: grip);
    return copyWith(
      gripTypeBySet: [
        for (var i = 0; i < gripTypeBySet.length; i++)
          i == activeSet ? grip : gripTypeBySet[i],
      ],
    );
  }

  ExerciseDraft withLoad(String text) {
    if (!perSet) return copyWith(load: text);
    return copyWith(
      loadBySet: [
        for (var i = 0; i < loadBySet.length; i++)
          i == activeSet ? text : loadBySet[i],
      ],
    );
  }

  /// Drops every hold choice, e.g. after the plan moved to another board.
  ExerciseDraft withoutHolds() => copyWith(
    holds: const {},
    holdsBySet: perSet ? List.generate(setCount, (_) => <String>{}) : const [],
    assignments: const {},
    activeSet: 0,
  );

  /// Removes holds the board does not have. Returns null when none was
  /// removed.
  ExerciseDraft? limitedTo(BoardDefinition board) {
    final valid = {for (final hold in board.holds) hold.id};
    if (allHolds.every(valid.contains) &&
        assignments.keys.every(valid.contains)) {
      return null;
    }
    return copyWith(
      holds: holds.where(valid.contains).toSet(),
      holdsBySet: [
        for (final set in holdsBySet) set.where(valid.contains).toSet(),
      ],
      assignments: {
        for (final entry in assignments.entries)
          if (valid.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  /// The first problem that keeps this exercise from being saved.
  DraftIssue? issue(int index) {
    DraftIssue problem(DraftIssueKind kind, [List<int> sets = const []]) =>
        DraftIssue(kind, exercise: index, sets: sets);
    if (!isValidName(name)) return problem(DraftIssueKind.name);
    if (!isValidDescription(description)) {
      return problem(DraftIssueKind.description);
    }
    for (final (text, range, kind) in [
      (sets, WorkoutLimits.sets, DraftIssueKind.sets),
      (reps, WorkoutLimits.reps, DraftIssueKind.reps),
      (hangSeconds, WorkoutLimits.hangSeconds, DraftIssueKind.hang),
      (restSeconds, WorkoutLimits.repRestSeconds, DraftIssueKind.repRest),
      (setRestSeconds, WorkoutLimits.setRestSeconds, DraftIssueKind.setRest),
    ]) {
      final value = int.tryParse(text);
      if (value == null || !range.contains(value)) return problem(kind);
    }
    if (!perSet && !parseLoadKg(load).isValid) {
      return problem(DraftIssueKind.load);
    }
    final fitted = resized();
    if (perSet) {
      for (var set = 0; set < fitted.loadBySet.length; set++) {
        if (!parseLoadKg(fitted.loadBySet[set]).isValid) {
          return problem(DraftIssueKind.setLoad, [set]);
        }
      }
      final empty = [
        for (var set = 0; set < fitted.holdsBySet.length; set++)
          if (fitted.holdsBySet[set].isEmpty) set,
      ];
      if (empty.isNotEmpty) return problem(DraftIssueKind.setHolds, empty);
    } else if (holds.isEmpty) {
      return problem(DraftIssueKind.holds);
    }
    for (final holdId in fitted.allHolds) {
      final assignment = assignmentFor(holdId);
      if (!assignment.usesAnyHand) return problem(DraftIssueKind.hand);
      if (!assignment.isComplete) return problem(DraftIssueKind.fingers);
    }
    // The API takes one hold per hand in a set; two pockets need one hand
    // each.
    for (var set = 0; set < setCount; set++) {
      final shown = perSet ? fitted.holdsBySet[set] : holds;
      final used = [for (final holdId in shown) ?assignments[holdId]];
      if (handWithSeveralHolds(used) != null) {
        return problem(DraftIssueKind.severalHoldsPerHand, [set]);
      }
    }
    return null;
  }

  /// The exercise as the plan stores it. Valid only once [issue] is null.
  WorkoutExercise toExercise() {
    final fitted = resized();
    final loads = [for (final text in fitted.loadBySet) parseLoadKg(text).kg];
    return WorkoutExercise(
      id: id,
      name: name.trim(),
      description: description.trim(),
      holdIds: perSet ? fitted.holdsBySet.first.toList() : holds.toList(),
      holdIdsBySet: perSet
          ? [for (final set in fitted.holdsBySet) set.toList()]
          : null,
      holdAssignments: [
        for (final holdId in fitted.allHolds) assignmentFor(holdId),
      ],
      sets: setCount,
      reps: int.tryParse(reps) ?? 5,
      hangSeconds: int.tryParse(hangSeconds) ?? 7,
      restSeconds: int.tryParse(restSeconds) ?? 3,
      setRestSeconds: int.tryParse(setRestSeconds) ?? 180,
      gripType: perSet ? fitted.gripTypeBySet.first : gripType,
      loadKg: perSet ? loads.first : parseLoadKg(load).kg,
      gripTypeBySet: perSet ? fitted.gripTypeBySet : null,
      loadKgBySet: perSet ? loads : null,
    );
  }
}

/// A whole plan as the editor holds it.
@freezed
abstract class WorkoutDraft with _$WorkoutDraft {
  const factory WorkoutDraft({
    required String name,
    required String description,
    required String warmup,
    required String boardId,
    WorkoutLevel? level,
    required List<ExerciseDraft> exercises,
  }) = _WorkoutDraft;

  const WorkoutDraft._();

  /// Reads the stored draft format. Throws on a draft this version cannot
  /// read, e.g. one without exercises.
  factory WorkoutDraft.fromJson(Map<String, Object?> json) {
    final exercises = [
      for (final raw in json['exercises']! as List<Object?>)
        ExerciseDraft.fromJson(raw! as Map<String, Object?>),
    ];
    if (exercises.isEmpty) throw const FormatException('No exercises');
    return WorkoutDraft(
      name: json['name']! as String,
      description: json['description'] as String? ?? '',
      warmup: '${json['warmupSeconds'] ?? 300}',
      boardId: json['boardId']! as String,
      level: WorkoutLevel.values.asNameMap()[json['level']],
      exercises: exercises,
    );
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'description': description,
    'warmupSeconds': warmup,
    'boardId': boardId,
    'level': level?.name,
    'exercises': [for (final exercise in exercises) exercise.toJson()],
  };

  WorkoutDraft updateExercise(
    int index,
    ExerciseDraft Function(ExerciseDraft exercise) change,
  ) => copyWith(
    exercises: [
      for (var i = 0; i < exercises.length; i++)
        i == index ? change(exercises[i]) : exercises[i],
    ],
  );

  /// Moves the plan to another board; holds of the old board are dropped.
  WorkoutDraft onBoard(String id) => copyWith(
    boardId: id,
    exercises: [for (final exercise in exercises) exercise.withoutHolds()],
  );

  /// The first problem that keeps the plan from being saved.
  DraftIssue? get issue {
    for (var index = 0; index < exercises.length; index++) {
      if (exercises[index].issue(index) case final problem?) return problem;
    }
    final warmupSeconds = int.tryParse(warmup);
    if (warmupSeconds == null ||
        !WorkoutLimits.warmupSeconds.contains(warmupSeconds)) {
      return const DraftIssue(DraftIssueKind.warmup);
    }
    return null;
  }
}

enum DraftIssueKind {
  name,
  description,
  sets,
  reps,
  hang,
  repRest,
  setRest,
  load,
  setLoad,
  setHolds,
  holds,
  hand,
  fingers,
  severalHoldsPerHand,
  warmup,
  tooManySets,
  board;

  /// Problems the user fixes in the exercise's hold section, so the editor
  /// opens the exercise and shows the set concerned.
  bool get revealsExercise => switch (this) {
    setLoad || setHolds || holds || hand || fingers => true,
    severalHoldsPerHand => true,
    _ => false,
  };
}

/// Why a draft cannot be saved yet. [exercise] and [sets] are zero-based.
class DraftIssue {
  const DraftIssue(this.kind, {this.exercise, this.sets = const []});

  final DraftIssueKind kind;
  final int? exercise;
  final List<int> sets;

  @override
  String toString() => 'DraftIssue(${kind.name}, $exercise, $sets)';
}

/// Formats kilograms without a trailing `.0`.
String formatLoadKg(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toString();
