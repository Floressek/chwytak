import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/utils/clock.dart';
import '../../../core/utils/formatters.dart';
import '../../boards/application/boards_providers.dart';
import '../../boards/domain/board.dart';
import '../../boards/domain/board_repository.dart';
import '../domain/workout.dart';
import '../domain/workout_draft.dart';
import '../domain/workout_limits.dart';
import 'workouts_providers.dart';

part 'workout_editor_controller.freezed.dart';

@freezed
abstract class EditorState with _$EditorState {
  const factory EditorState({
    /// Null until the plan and any stored draft are read.
    WorkoutDraft? draft,

    /// The plan came from a board or holds this catalog no longer has.
    @Default(false) bool requiresBoardRemap,
    @Default(false) bool saving,

    /// Grows when the editor opens an exercise on its own, e.g. to show a
    /// problem, so expansion tiles take the new state.
    @Default(0) int revision,
  }) = _EditorState;
}

sealed class EditorSaveResult {
  const EditorSaveResult();
}

final class EditorSaved extends EditorSaveResult {
  const EditorSaved(this.planId);

  final String planId;
}

final class EditorRejected extends EditorSaveResult {
  const EditorRejected(this.issue);

  final DraftIssue issue;
}

/// The editor of one plan; a null ID creates a new plan.
final workoutEditorProvider = NotifierProvider.autoDispose
    .family<WorkoutEditorController, EditorState, String?>(
      WorkoutEditorController.new,
    );

/// Edits one plan. Unsaved changes are stored as a draft shortly after each
/// edit and when the editor closes, so nothing typed is lost; saving the
/// plan removes the draft.
class WorkoutEditorController extends Notifier<EditorState> {
  WorkoutEditorController(this._workoutId);

  static const _autosaveDelay = Duration(milliseconds: 450);

  final String? _workoutId;
  late PreferencesStore _preferences;
  late DateTime Function() _now;
  WorkoutDraft? _latest;
  Timer? _autosave;

  /// Only a changed plan becomes a draft: a draft of an untouched plan would
  /// hide newer versions of it the next time the editor opens.
  bool _edited = false;
  bool _saved = false;

  String get _draftKey => PreferenceKeys.workoutEditorDraft(_workoutId);

  @override
  EditorState build() {
    _preferences = ref.watch(preferencesStoreProvider);
    _now = ref.watch(clockProvider);
    ref.onDispose(leave);
    unawaited(_load());
    return const EditorState();
  }

  /// Reads the plan from storage rather than the plan list, which may not
  /// include a copy saved just before the editor opened.
  Future<void> _load() async {
    final id = _workoutId;
    final existing = id == null
        ? null
        : await ref.read(workoutRepositoryProvider).getById(id);
    final stored = await _preferences.get(_draftKey);
    if (!ref.mounted) return;
    final boards = ref.read(boardsProvider).value ?? const [];
    final board = existing == null ? null : boards.byId(existing.boardId);
    bool fits(WorkoutExercise exercise) =>
        board != null &&
        exercise.allHoldIds.every(
          (holdId) => board.holds.any((hold) => hold.id == holdId),
        );
    var draft = WorkoutDraft(
      name: existing?.name ?? 'Mój trening',
      description: existing?.description ?? 'Opis mojego treningu.',
      warmup: '${existing?.warmupSeconds ?? 300}',
      boardId: board?.id ?? ref.read(selectedBoardIdProvider),
      level: existing?.level,
      exercises: existing == null
          ? [
              ExerciseDraft(
                id: const Uuid().v4(),
                name: 'Ćwiczenie 1',
                description: 'Opis ćwiczenia.',
              ),
            ]
          : [
              for (final exercise in existing.exercises)
                ExerciseDraft.fromExercise(
                  exercise,
                  preserveHolds: fits(exercise),
                ),
            ],
    );
    var remap =
        existing != null && (board == null || !existing.exercises.every(fits));
    if (stored != null) {
      if (_restore(stored, draft, boards) case final restored?) {
        draft = restored.draft;
        remap = remap || restored.remap;
      }
    }
    _emit(EditorState(draft: draft, requiresBoardRemap: remap));
  }

  /// Applies a stored draft over [base]. Holds the draft's board no longer
  /// has are dropped and flagged. Returns null for a draft this version
  /// cannot read; the plan itself stays untouched.
  ({WorkoutDraft draft, bool remap})? _restore(
    String raw,
    WorkoutDraft base,
    List<BoardDefinition> boards,
  ) {
    final Map<String, Object?> json;
    final WorkoutDraft stored;
    try {
      json = jsonDecode(raw) as Map<String, Object?>;
      stored = WorkoutDraft.fromJson(json);
    } on Object {
      return null;
    }
    final storedBoard = boards.byId(stored.boardId);
    final board = storedBoard ?? boards.byId(base.boardId);
    var remap = storedBoard == null;
    final exercises = [
      for (final exercise in stored.exercises)
        if (board == null)
          exercise.withoutHolds()
        else if (exercise.limitedTo(board) case final limited?)
          limited
        else
          exercise,
    ];
    if (board != null) {
      remap =
          remap ||
          stored.exercises.any((exercise) => exercise.limitedTo(board) != null);
    }
    return (
      draft: stored.copyWith(
        boardId: board?.id ?? base.boardId,
        // Drafts from before plan levels keep the plan's level.
        level: json.containsKey('level') ? stored.level : base.level,
        exercises: exercises,
      ),
      remap: remap,
    );
  }

  void _emit(EditorState next) {
    _latest = next.draft ?? _latest;
    state = next;
  }

  /// Applies a change the user typed or picked; the draft is stored shortly
  /// after.
  void edit(WorkoutDraft Function(WorkoutDraft draft) change) {
    final draft = state.draft;
    if (draft == null) return;
    _emit(state.copyWith(draft: change(draft)));
    _edited = true;
    _autosave?.cancel();
    _autosave = Timer(_autosaveDelay, _storeDraft);
  }

  void editExercise(
    int index,
    ExerciseDraft Function(ExerciseDraft exercise) change,
  ) => edit((draft) => draft.updateExercise(index, change));

  void addExercise() => edit(
    (draft) => draft.copyWith(
      exercises: [
        ...draft.exercises,
        ExerciseDraft(
          id: const Uuid().v4(),
          name: 'Ćwiczenie ${draft.exercises.length + 1}',
        ),
      ],
    ),
  );

  /// Removes the exercise; a plan keeps at least one.
  void removeExercise(int index) => edit(
    (draft) => draft.exercises.length <= 1
        ? draft
        : draft.copyWith(exercises: [...draft.exercises]..removeAt(index)),
  );

  /// Remembers whether an exercise is open; not part of the stored draft.
  void setExpanded(int index, {required bool expanded}) {
    final draft = state.draft;
    if (draft == null) return;
    _emit(
      state.copyWith(
        draft: draft.updateExercise(
          index,
          (exercise) => exercise.copyWith(expanded: expanded),
        ),
      ),
    );
  }

  /// Validates the draft and stores it as a plan. A problem opens the
  /// exercise concerned and is returned; a storage error is thrown and
  /// leaves the draft in place. Null while loading or already saving.
  Future<EditorSaveResult?> save() async {
    final current = state.draft;
    if (current == null || state.saving) return null;
    final draft = current.copyWith(
      exercises: [for (final exercise in current.exercises) exercise.resized()],
    );
    if (draft.issue case final issue?) {
      _reveal(draft, issue);
      return EditorRejected(issue);
    }

    // The stored plan, with any server version a sync added meanwhile.
    final id = _workoutId;
    final existing = id == null
        ? null
        : await ref.read(workoutRepositoryProvider).getById(id);
    final board = (ref.read(boardsProvider).value ?? const []).byId(
      draft.boardId,
    );
    if (board == null) {
      return const EditorRejected(DraftIssue(DraftIssueKind.board));
    }
    final exercises = [
      for (final exercise in draft.exercises) exercise.toExercise(),
    ];
    final plan = WorkoutTemplate(
      id: existing?.id ?? const Uuid().v4(),
      name: draft.name.trim(),
      subtitle:
          "${countLabel(exercises.length, 'ćwiczenie', 'ćwiczenia', 'ćwiczeń')} · Własny plan treningowy",
      description: draft.description.trim(),
      level: draft.level,
      goal: existing?.goal ?? 'Własny cel treningowy',
      boardId: draft.boardId,
      exercises: exercises,
      warmupSeconds: int.parse(draft.warmup),
      isSystem: false,
      createdAt: existing?.createdAt ?? _now(),
      serverId: existing?.serverId,
      serverVersion: existing?.serverVersion,
      activeServerVersion: existing?.activeServerVersion,
      ownerId: existing?.ownerId,
      hangboardVersion: board.serverVersion,
      hasVideo: existing?.hasVideo ?? false,
    );
    if (plan.plannedSetCount > WorkoutLimits.maxTotalSets) {
      return const EditorRejected(DraftIssue(DraftIssueKind.tooManySets));
    }

    _emit(state.copyWith(saving: true));
    try {
      await ref.read(workoutsControllerProvider).save(plan);
    } catch (_) {
      if (ref.mounted) _emit(state.copyWith(saving: false));
      rethrow;
    }
    _saved = true;
    _autosave?.cancel();
    await _preferences.delete(_draftKey);
    return EditorSaved(plan.id);
  }

  void _reveal(WorkoutDraft draft, DraftIssue issue) {
    final index = issue.exercise;
    if (index == null || !issue.kind.revealsExercise) {
      _emit(state.copyWith(draft: draft));
      return;
    }
    _emit(
      state.copyWith(
        draft: draft.updateExercise(
          index,
          (exercise) => exercise.copyWith(
            expanded: true,
            activeSet: issue.sets.isEmpty
                ? exercise.activeSet
                : issue.sets.first,
          ),
        ),
        revision: state.revision + 1,
      ),
    );
  }

  /// Stores the draft now if the user changed something and did not save.
  /// The screen calls this when it closes; disposing the controller does too.
  void leave() {
    _autosave?.cancel();
    _autosave = null;
    if (_edited && !_saved) _storeDraft();
  }

  void _storeDraft() {
    final draft = _latest;
    if (draft == null || _saved) return;
    final payload = {...draft.toJson(), 'savedAt': _now().toIso8601String()};
    unawaited(
      _preferences.set(_draftKey, jsonEncode(payload)).catchError((Object _) {
        // Autosave must never interrupt editing.
      }),
    );
  }
}
