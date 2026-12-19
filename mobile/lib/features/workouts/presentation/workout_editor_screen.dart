import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/training_ui.dart';
import '../../boards/application/boards_providers.dart';
import '../../boards/domain/board.dart';
import '../../boards/domain/board_repository.dart';
import '../../boards/widgets/board_map.dart';
import '../application/workouts_providers.dart';
import '../domain/hold_assignment.dart';
import '../domain/workout.dart';
import '../domain/workout_limits.dart';
import '../domain/workout_rules.dart';
import 'hand_picker.dart';
import 'workout_labels.dart';

const _uuid = Uuid();

class WorkoutEditorScreen extends ConsumerStatefulWidget {
  const WorkoutEditorScreen({super.key, this.workoutId});
  final String? workoutId;

  @override
  ConsumerState<WorkoutEditorScreen> createState() =>
      _WorkoutEditorScreenState();
}

class _WorkoutEditorScreenState extends ConsumerState<WorkoutEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _warmupController;
  late String _boardId;
  WorkoutLevel? _level;
  late List<_ExerciseDraft> _exercises;
  bool _loaded = false;
  bool _saving = false;
  bool _requiresBoardRemap = false;
  bool _hasEditedDraft = false;
  bool _discardDraftOnDispose = false;
  Timer? _draftSaveTimer;

  String get _draftPreferenceKey =>
      PreferenceKeys.workoutEditorDraft(widget.workoutId);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Reads the plan from storage rather than the plan list, which may not yet
  /// include a copy saved just before opening the editor.
  Future<void> _load() async {
    final existing = widget.workoutId == null
        ? null
        : await ref.read(workoutRepositoryProvider).getById(widget.workoutId!);
    if (!mounted) return;
    final boards = ref.read(boardsProvider).value ?? const [];
    final existingBoard = existing == null
        ? null
        : boards.byId(existing.boardId);
    final existingBoardIsSupported = existingBoard != null;
    bool exerciseHoldsAreSupported(WorkoutExercise exercise) =>
        exercise.allHoldIds.every(
          (holdId) =>
              existingBoard?.holds.any((hold) => hold.id == holdId) ?? false,
        );
    final holdsAreSupportedByExercise = <String, bool>{
      for (final exercise in existing?.exercises ?? const <WorkoutExercise>[])
        exercise.id:
            existingBoardIsSupported && exerciseHoldsAreSupported(exercise),
    };
    _requiresBoardRemap =
        existing != null &&
        (!existingBoardIsSupported ||
            holdsAreSupportedByExercise.values.any((supported) => !supported));
    _nameController = TextEditingController(
      text: existing?.name ?? 'Mój trening',
    );
    _descriptionController = TextEditingController(
      text: existing?.description ?? 'Opis mojego treningu.',
    );
    _warmupController = TextEditingController(
      text: '${existing?.warmupSeconds ?? 300}',
    );
    _boardId = existingBoardIsSupported
        ? existing!.boardId
        : ref.read(selectedBoardIdProvider);
    _level = existing?.level;

    const defaultHolds = <String>[];
    _exercises =
        existing?.exercises
            .map(
              (exercise) => _ExerciseDraft.fromExercise(
                exercise,
                preserveHolds:
                    holdsAreSupportedByExercise[exercise.id] ?? false,
              ),
            )
            .toList() ??
        [
          _ExerciseDraft(
            name: 'Ćwiczenie 1',
            description: 'Opis ćwiczenia.',
            defaultHoldIds: defaultHolds,
          ),
        ];
    setState(() => _loaded = true);
    await _restoreDraft();
  }

  @override
  void dispose() {
    _draftSaveTimer?.cancel();
    if (_loaded) {
      if (!_discardDraftOnDispose) {
        // Capture the draft before disposing its text controllers.
        unawaited(_persistDraftNow());
      }
      _nameController.dispose();
      _descriptionController.dispose();
      _warmupController.dispose();
      for (final exercise in _exercises) {
        exercise.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _restoreDraft() async {
    final raw = await ref
        .read(preferencesStoreProvider)
        .get(_draftPreferenceKey);
    if (raw == null || !mounted || _hasEditedDraft) return;

    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final rawExercises = json['exercises'] as List<Object?>? ?? const [];
      final restoredExercises = rawExercises
          .map(
            (item) =>
                _ExerciseDraft.fromDraftJson(item as Map<String, Object?>),
          )
          .toList();
      if (restoredExercises.isEmpty) return;
      final boards = ref.read(boardsProvider).value ?? const [];
      final restoredBoardId = json['boardId'] as String?;
      final restoredBoard =
          (restoredBoardId == null ? null : boards.byId(restoredBoardId)) ??
          boards.byId(_boardId);
      if (restoredBoardId != null && boards.byId(restoredBoardId) == null) {
        _requiresBoardRemap = true;
      }
      final validHoldIds =
          restoredBoard?.holds.map((hold) => hold.id).toSet() ?? <String>{};
      var discardedUnknownHolds = false;
      for (final exercise in restoredExercises) {
        final before = exercise.allSelectedHoldIds.toSet();
        exercise.selectedHoldIds.removeWhere(
          (id) => !validHoldIds.contains(id),
        );
        for (final set in exercise.holdsPerSet) {
          set.removeWhere((id) => !validHoldIds.contains(id));
        }
        exercise.holdAssignments.removeWhere(
          (id, _) => !validHoldIds.contains(id),
        );
        if (before.difference(validHoldIds).isNotEmpty) {
          discardedUnknownHolds = true;
        }
      }
      if (discardedUnknownHolds && mounted) {
        _requiresBoardRemap = true;
      }
      setState(() {
        _nameController.text = json['name'] as String? ?? _nameController.text;
        _descriptionController.text =
            json['description'] as String? ?? _descriptionController.text;
        _warmupController.text =
            json['warmupSeconds'] as String? ?? _warmupController.text;
        if (restoredBoard != null) {
          _boardId = restoredBoard.id;
        }
        if (json.containsKey('level')) {
          _level = WorkoutLevel.values.asNameMap()[json['level']];
        }
        for (final exercise in _exercises) {
          exercise.dispose();
        }
        _exercises = restoredExercises;
      });
    } catch (_) {
      // Ignore an invalid/old draft; saved workout data remains untouched.
    }
  }

  void _scheduleDraftSave() {
    _hasEditedDraft = true;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 450), () {
      unawaited(_persistDraftNow());
    });
  }

  Future<void> _persistDraftNow() async {
    if (_discardDraftOnDispose) return;
    final payload = <String, Object?>{
      'name': _nameController.text,
      'description': _descriptionController.text,
      'warmupSeconds': _warmupController.text,
      'boardId': _boardId,
      'level': _level?.name,
      'exercises': _exercises
          .map((exercise) => exercise.toDraftJson())
          .toList(),
      'savedAt': DateTime.now().toUtc().toIso8601String(),
    };
    try {
      await ref
          .read(preferencesStoreProvider)
          .set(_draftPreferenceKey, jsonEncode(payload));
    } catch (_) {
      // Draft autosave must not interrupt workout creation or editing.
    }
  }

  void _toggleHold(_ExerciseDraft draft, String holdId, Set<String> selected) {
    if (!selected.add(holdId)) {
      selected.remove(holdId);
    } else {
      draft.holdAssignments.putIfAbsent(
        holdId,
        () => HoldAssignment.empty(holdId),
      );
    }
    _scheduleDraftSave();
  }

  void _addExercise() {
    const defaults = <String>[];
    setState(() {
      _exercises.add(
        _ExerciseDraft(
          name: 'Ćwiczenie ${_exercises.length + 1}',
          description: '',
          defaultHoldIds: defaults,
          expanded: true,
        ),
      );
    });
    _scheduleDraftSave();
  }

  void _removeExercise(int index) {
    if (_exercises.length <= 1) return;
    setState(() {
      _exercises.removeAt(index).dispose();
    });
    _scheduleDraftSave();
  }

  Future<void> _changeBoard(String? boardId) async {
    if (boardId == null || boardId == _boardId) return;
    if (_exercises.any((exercise) => exercise.allSelectedHoldIds.isNotEmpty)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Zmienić tablicę?'),
          content: const Text(
            'Zmiana tablicy usunie wybrane chwyty i ustawienia palców ze wszystkich ćwiczeń w tym planie.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Anuluj'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Zmień tablicę'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _boardId = boardId;
      for (final exercise in _exercises) {
        exercise.selectedHoldIds.clear();
        exercise.holdsPerSet = List.generate(
          exercise.setCount,
          (_) => <String>{},
        );
        exercise.holdAssignments.clear();
        exercise.activeSetIndex = 0;
      }
    });
    _scheduleDraftSave();
  }

  String? _validateInt(String? value, {required int min, required int max}) {
    final parsed = value == null ? null : int.tryParse(value);
    if (parsed == null || parsed < min || parsed > max) {
      return 'Wpisz wartość od $min do $max';
    }
    return null;
  }

  String? _validateDescription(String? value) => isValidDescription(value ?? '')
      ? null
      : 'Opis może mieć najwyżej ${WorkoutLimits.maxDescriptionLength} znaków';

  String? _validateLoad(String? value) => parseLoadKg(value ?? '').isValid
      ? null
      : 'Podaj obciążenie od 0 do ${WorkoutLimits.maxLoadKg} kg.';

  bool _validateExercises() {
    for (var index = 0; index < _exercises.length; index++) {
      final exercise = _exercises[index];
      if (!isValidName(exercise.nameController.text)) {
        _showValidationError(
          'Ćwiczenie ${index + 1}: podaj nazwę do '
          '${WorkoutLimits.maxNameLength} znaków.',
        );
        return false;
      }
      if (!isValidDescription(exercise.descriptionController.text)) {
        _showValidationError(
          'Ćwiczenie ${index + 1}: opis może mieć najwyżej '
          '${WorkoutLimits.maxDescriptionLength} znaków.',
        );
        return false;
      }
      final values =
          <({TextEditingController controller, IntRange range, String label})>[
            (
              controller: exercise.setsController,
              range: WorkoutLimits.sets,
              label: 'liczbę serii',
            ),
            (
              controller: exercise.repsController,
              range: WorkoutLimits.reps,
              label: 'liczbę powtórzeń',
            ),
            (
              controller: exercise.hangController,
              range: WorkoutLimits.hangSeconds,
              label: 'czas zwisu',
            ),
            (
              controller: exercise.restController,
              range: WorkoutLimits.repRestSeconds,
              label: 'odpoczynek między powtórzeniami',
            ),
            (
              controller: exercise.setRestController,
              range: WorkoutLimits.setRestSeconds,
              label: 'odpoczynek między seriami',
            ),
          ];
      for (final value in values) {
        final parsed = int.tryParse(value.controller.text);
        if (parsed == null || !value.range.contains(parsed)) {
          _showValidationError(
            'Ćwiczenie ${index + 1}: sprawdź ${value.label} (${value.range.min}–${value.range.max}).',
          );
          return false;
        }
      }
      if (!exercise.useDifferentHoldsPerSet &&
          !parseLoadKg(exercise.loadController.text).isValid) {
        _showValidationError(
          'Ćwiczenie ${index + 1}: obciążenie musi mieścić się w zakresie 0–${WorkoutLimits.maxLoadKg} kg.',
        );
        return false;
      }

      exercise.resizeSetSelections(exercise.setCount);
      if (exercise.useDifferentHoldsPerSet) {
        for (
          var setIndex = 0;
          setIndex < exercise.loadControllersPerSet.length;
          setIndex++
        ) {
          final text = exercise.loadControllersPerSet[setIndex].text;
          if (!parseLoadKg(text).isValid) {
            _showValidationError(
              'Ćwiczenie ${index + 1}, seria ${setIndex + 1}: obciążenie musi mieścić się w zakresie 0–${WorkoutLimits.maxLoadKg} kg.',
            );
            exercise.activeSetIndex = setIndex;
            exercise.forceExpand();
            setState(() {});
            return false;
          }
        }
      }

      if (exercise.useDifferentHoldsPerSet) {
        final emptySets = <int>[];
        for (
          var setIndex = 0;
          setIndex < exercise.holdsPerSet.length;
          setIndex++
        ) {
          if (exercise.holdsPerSet[setIndex].isEmpty) {
            emptySets.add(setIndex + 1);
          }
        }
        if (emptySets.isNotEmpty) {
          _showValidationError(
            'Ćwiczenie ${index + 1}: wybierz chwyty dla serii ${emptySets.join(', ')}.',
          );
          exercise.forceExpand();
          exercise.activeSetIndex = emptySets.first - 1;
          setState(() {});
          return false;
        }
      } else if (exercise.selectedHoldIds.isEmpty) {
        _showValidationError(
          'Ćwiczenie ${index + 1}: wybierz co najmniej jeden chwyt.',
        );
        exercise.forceExpand();
        setState(() {});
        return false;
      }
      final selectedHoldIds = exercise.allSelectedHoldIds;
      for (final holdId in selectedHoldIds) {
        final assignment =
            exercise.holdAssignments[holdId] ?? HoldAssignment.empty(holdId);
        if (!assignment.usesAnyHand) {
          _showValidationError(
            'Ćwiczenie ${index + 1}: dla każdego chwytu włącz lewą lub prawą rękę.',
          );
          exercise.forceExpand();
          setState(() {});
          return false;
        }
        if (!assignment.isComplete) {
          _showValidationError(
            'Ćwiczenie ${index + 1}: wybierz palce dla każdej aktywnej ręki.',
          );
          exercise.forceExpand();
          setState(() {});
          return false;
        }
      }

      // The current REST contract allows one hold per hand in a series.
      // Two pockets are supported by assigning one to LEFT and one to RIGHT.
      for (var setIndex = 0; setIndex < exercise.setCount; setIndex++) {
        final holdsForSet = exercise.useDifferentHoldsPerSet
            ? exercise.holdsPerSet[setIndex]
            : exercise.selectedHoldIds;
        final assignments = [
          for (final holdId in holdsForSet) ?exercise.holdAssignments[holdId],
        ];
        if (handWithSeveralHolds(assignments) != null) {
          _showValidationError(
            'Ćwiczenie ${index + 1}, seria ${setIndex + 1}: wybierz najwyżej jeden chwyt na każdą rękę.',
          );
          exercise.forceExpand();
          exercise.activeSetIndex = setIndex;
          setState(() {});
          return false;
        }
      }
    }
    return true;
  }

  void _showValidationError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || !_validateExercises()) return;

    final warmupSeconds = int.tryParse(_warmupController.text);
    if (warmupSeconds == null ||
        !WorkoutLimits.warmupSeconds.contains(warmupSeconds)) {
      _showValidationError(
        'Rozgrzewka musi trwać od ${WorkoutLimits.warmupSeconds.min} do '
        '${WorkoutLimits.warmupSeconds.max} sekund.',
      );
      return;
    }

    // The stored plan, with any server version a sync added meanwhile.
    final existing = widget.workoutId == null
        ? null
        : await ref.read(workoutRepositoryProvider).getById(widget.workoutId!);
    final board = (ref.read(boardsProvider).value ?? const []).byId(_boardId);
    if (board == null || !mounted) return;

    final exercises = _exercises.map((draft) => draft.toExercise()).toList();
    final saved = WorkoutTemplate(
      id: existing?.id ?? _uuid.v4(),
      name: _nameController.text.trim(),
      subtitle:
          "${countLabel(exercises.length, 'ćwiczenie', 'ćwiczenia', 'ćwiczeń')} · Własny plan treningowy",
      description: _descriptionController.text.trim(),
      level: _level,
      goal: existing?.goal ?? 'Własny cel treningowy',
      boardId: _boardId,
      exercises: exercises,
      warmupSeconds: warmupSeconds,
      isSystem: false,
      createdAt: existing?.createdAt ?? DateTime.now(),
      serverId: existing?.serverId,
      serverVersion: existing?.serverVersion,
      activeServerVersion: existing?.activeServerVersion,
      ownerId: existing?.ownerId,
      hangboardVersion: board.serverVersion,
      hasVideo: existing?.hasVideo ?? false,
    );
    if (saved.plannedSetCount > WorkoutLimits.maxTotalSets) {
      _showValidationError(
        'Plan może mieć łącznie najwyżej ${WorkoutLimits.maxTotalSets} serii.',
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await ref.read(workoutsControllerProvider).save(saved);
    } catch (_) {
      // The draft stays stored, so nothing typed so far is lost.
      if (mounted) {
        setState(() => _saving = false);
        _showValidationError('Nie udało się zapisać planu. Spróbuj ponownie.');
      }
      return;
    }
    _discardDraftOnDispose = true;
    _draftSaveTimer?.cancel();
    await ref.read(preferencesStoreProvider).delete(_draftPreferenceKey);
    if (mounted) {
      setState(() => _saving = false);
      context.go(AppRoutes.workout(saved.id));
    }
  }

  Widget _holdSelection(
    BoardDefinition board,
    _ExerciseDraft draft,
    Set<String> selected,
  ) {
    void toggle(HoldDefinition hold) =>
        setState(() => _toggleHold(draft, hold.id, selected));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BoardMap(board: board, selectedHoldIds: selected, onHoldTap: toggle),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          leading: const Icon(Icons.list_alt_rounded),
          title: const Text('Wybierz z listy'),
          subtitle: Text('Wybrane chwyty (${selected.length})'),
          children: [
            for (final hold in board.holds)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: selected.contains(hold.id),
                onChanged: (_) => toggle(hold),
                title: Text(hold.label),
              ),
          ],
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final hold in board.holds.where(
              (h) => selected.contains(h.id),
            ))
              InputChip(
                label: Text(hold.label, overflow: TextOverflow.ellipsis),
                onDeleted: () => toggle(hold),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildHoldPicker(BoardDefinition board, _ExerciseDraft draft) {
    if (!draft.useDifferentHoldsPerSet) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Dotknij chwytów na zdjęciu. Wybór obejmie wszystkie serie.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          _holdSelection(board, draft, draft.selectedHoldIds),
        ],
      );
    }

    final activeHolds = draft.holdsPerSet[draft.activeSetIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Wybierz serię i zaznacz na zdjęciu chwyty używane tylko w tej serii.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: List.generate(draft.holdsPerSet.length, (setIndex) {
            return ChoiceChip(
              label: Text(
                'Seria ${setIndex + 1} · ${draft.holdsPerSet[setIndex].length} chwytów',
              ),
              selected: draft.activeSetIndex == setIndex,
              onSelected: (_) => setState(() {
                draft.activeSetIndex = setIndex;
                _scheduleDraftSave();
              }),
            );
          }),
        ),
        const SizedBox(height: 12),
        Text(
          'Parametry serii ${draft.activeSetIndex + 1}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          isExpanded: true,
          key: ValueKey('grip-${draft.id}-${draft.activeSetIndex}'),
          initialValue: draft.gripTypesPerSet[draft.activeSetIndex],
          decoration: const InputDecoration(
            labelText: 'Rodzaj chwytu w tej serii',
          ),
          items: gripTechniqueLabels.entries
              .map(
                (entry) => DropdownMenuItem(
                  value: entry.key,
                  child: Text(entry.value),
                ),
              )
              .toList(),
          onChanged: (value) => setState(() {
            draft.gripTypesPerSet[draft.activeSetIndex] = value;
            _scheduleDraftSave();
          }),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: draft.loadControllersPerSet[draft.activeSetIndex],
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: false,
          ),
          decoration: const InputDecoration(
            labelText: 'Dodatkowe obciążenie w tej serii (kg)',
            hintText: 'Puste = bez dodatkowego obciążenia',
          ),
          validator: _validateLoad,
          onChanged: (_) => _scheduleDraftSave(),
        ),
        const SizedBox(height: 12),
        Text(
          'Chwyty – seria ${draft.activeSetIndex + 1}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        _holdSelection(board, draft, activeHolds),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () {
              final sourceHolds = Set<String>.from(activeHolds);
              final sourceGrip = draft.gripTypesPerSet[draft.activeSetIndex];
              final sourceLoad =
                  draft.loadControllersPerSet[draft.activeSetIndex].text;
              setState(() {
                for (
                  var setIndex = 0;
                  setIndex < draft.holdsPerSet.length;
                  setIndex++
                ) {
                  if (setIndex != draft.activeSetIndex) {
                    draft.holdsPerSet[setIndex] = Set<String>.from(sourceHolds);
                    draft.gripTypesPerSet[setIndex] = sourceGrip;
                    draft.loadControllersPerSet[setIndex].text = sourceLoad;
                  }
                }
              });
              _scheduleDraftSave();
            },
            icon: const Icon(Icons.copy_all_outlined),
            label: const Text('Skopiuj ustawienia do pozostałych serii'),
          ),
        ),
      ],
    );
  }

  Widget _buildHoldAssignments(BoardDefinition board, _ExerciseDraft draft) {
    // Finger assignments are per hold, even when different sets use
    // different hold combinations. Show the union so every selected hold
    // can be configured without switching the active set repeatedly.
    final selectedIds = draft.allSelectedHoldIds;
    final selectedHolds = board.holds
        .where((hold) => selectedIds.contains(hold.id))
        .toList();
    if (selectedHolds.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Text(
          'Palce dla każdego chwytu',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          'Dotknij palców, których używasz na chwycie. Wyłącz rękę, jeśli go nie trzyma.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        ...selectedHolds.map((hold) {
          draft.assignmentFor(hold.id);
          return Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hold.label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  _buildHandFingerPicker(
                    draft: draft,
                    holdId: hold.id,
                    leftHand: true,
                  ),
                  const Divider(height: 14),
                  _buildHandFingerPicker(
                    draft: draft,
                    holdId: hold.id,
                    leftHand: false,
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildHandFingerPicker({
    required _ExerciseDraft draft,
    required String holdId,
    required bool leftHand,
  }) {
    final assignment = draft.assignmentFor(holdId);
    final config = leftHand ? assignment.leftHand : assignment.rightHand;
    final handName = leftHand ? 'Lewa ręka' : 'Prawa ręka';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: config.enabled,
          title: Text(handName),
          subtitle: Text(
            config.enabled
                ? 'Ręka używa tego chwytu'
                : 'Ręka wyłączona dla tego chwytu',
          ),
          onChanged: (enabled) => setState(() {
            draft.setHandEnabled(holdId, leftHand, enabled);
            _scheduleDraftSave();
          }),
        ),
        if (config.enabled)
          HandPicker(
            leftHand: leftHand,
            selected: config.fingers,
            onToggle: (finger) => setState(() {
              draft.setFinger(
                holdId,
                leftHand,
                finger,
                !config.fingers.contains(finger),
              );
              _scheduleDraftSave();
            }),
          ),
      ],
    );
  }

  Widget _buildExerciseCard(
    _ExerciseDraft draft,
    int index,
    BoardDefinition? board,
  ) {
    final theme = Theme.of(context);
    return Card(
      key: ValueKey(draft.id),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey(
          'workout-exercise-${draft.id}-${draft.expansionRevision}',
        ),
        maintainState: true,
        initiallyExpanded: draft.expanded,
        onExpansionChanged: (expanded) =>
            setState(() => draft.expanded = expanded),
        leading: CircleAvatar(child: Text('${index + 1}')),
        title: Text(
          draft.nameController.text.trim().isEmpty
              ? 'Ćwiczenie ${index + 1}'
              : draft.nameController.text.trim(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${setsLabel(draft.setCount)} · ${draft.repsController.text} powt. · ${draft.hangController.text} s zwisu',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_exercises.length > 1)
              IconButton(
                tooltip: 'Usuń ćwiczenie',
                onPressed: () => _removeExercise(index),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            Icon(
              draft.expanded
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
            ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
        children: [
          const Divider(height: 1),
          const SizedBox(height: 14),
          TextFormField(
            controller: draft.nameController,
            decoration: const InputDecoration(labelText: 'Nazwa ćwiczenia'),
            validator: (value) => isValidName(value ?? '')
                ? null
                : (value ?? '').trim().isEmpty
                ? 'Podaj nazwę ćwiczenia'
                : 'Nazwa może mieć najwyżej ${WorkoutLimits.maxNameLength} znaków',
            onChanged: (_) => setState(() {
              _scheduleDraftSave();
            }),
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: draft.descriptionController,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Opis / instrukcja'),
            validator: _validateDescription,
            onChanged: (_) => _scheduleDraftSave(),
          ),
          const SizedBox(height: 16),
          const Align(
            alignment: Alignment.centerLeft,
            child: Caption('Parametry'),
          ),
          const SizedBox(height: 12),
          if (!draft.useDifferentHoldsPerSet) ...[
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: draft.gripType,
              decoration: const InputDecoration(labelText: 'Technika chwytu'),
              items: gripTechniqueLabels.entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() {
                draft.gripType = value;
                _scheduleDraftSave();
              }),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  controller: draft.setsController,
                  label: 'Serie',
                  min: WorkoutLimits.sets.min,
                  max: WorkoutLimits.sets.max,
                  validator: _validateInt,
                  onChanged: (value) => setState(() {
                    final count = int.tryParse(value);
                    if (count != null && WorkoutLimits.sets.contains(count)) {
                      draft.resizeSetSelections(count);
                    }
                    _scheduleDraftSave();
                  }),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _NumberField(
                  controller: draft.repsController,
                  label: 'Powtórzenia',
                  min: WorkoutLimits.reps.min,
                  max: WorkoutLimits.reps.max,
                  validator: _validateInt,
                  onChanged: (_) => setState(_scheduleDraftSave),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  controller: draft.hangController,
                  label: 'Zwis (s)',
                  min: WorkoutLimits.hangSeconds.min,
                  max: WorkoutLimits.hangSeconds.max,
                  validator: _validateInt,
                  onChanged: (_) => setState(_scheduleDraftSave),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _NumberField(
                  controller: draft.restController,
                  label: 'Przerwa (s)',
                  min: WorkoutLimits.repRestSeconds.min,
                  max: WorkoutLimits.repRestSeconds.max,
                  validator: _validateInt,
                  onChanged: (_) => _scheduleDraftSave(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _NumberField(
            controller: draft.setRestController,
            label: 'Przerwa między seriami (s)',
            min: WorkoutLimits.setRestSeconds.min,
            max: WorkoutLimits.setRestSeconds.max,
            validator: _validateInt,
            onChanged: (_) => _scheduleDraftSave(),
          ),
          const SizedBox(height: 10),
          if (!draft.useDifferentHoldsPerSet) ...[
            TextFormField(
              controller: draft.loadController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: false,
              ),
              decoration: const InputDecoration(
                labelText: 'Dodatkowe obciążenie (kg)',
                hintText: 'Opcjonalnie, np. 5 lub 2,5',
                helperText:
                    'Pozostaw puste, jeśli ćwiczysz bez dodatkowego ciężaru.',
              ),
              validator: _validateLoad,
              onChanged: (_) => _scheduleDraftSave(),
            ),
            const SizedBox(height: 10),
          ],
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: draft.useDifferentHoldsPerSet,
            onChanged: (enabled) => setState(() {
              draft.togglePerSetMode(enabled);
              _scheduleDraftSave();
            }),
            title: const Text('Różne chwyty w seriach'),
            subtitle: const Text(
              'Osobne chwyty, technika i obciążenie dla serii 1, 2, 3…',
            ),
          ),
          if (board != null) ...[
            _buildHoldPicker(board, draft),
            _buildHoldAssignments(board, draft),
          ],
          if (draft.useDifferentHoldsPerSet) ...[
            const SizedBox(height: 8),
            Text(
              'Podczas treningu aplikacja automatycznie podświetli chwyty przypisane do aktualnej serii.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boards = ref.watch(boardsProvider).value ?? const [];
    if (!_loaded) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final board = boards.byId(_boardId);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.workoutId == null ? 'Nowy trening' : 'Edytuj trening',
        ),
      ),
      bottomNavigationBar: ActionBar(
        child: FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.check_rounded),
          label: Text(_saving ? 'Zapisywanie…' : 'Zapisz plan'),
        ),
      ),
      body: Form(
        key: _formKey,
        onChanged: _scheduleDraftSave,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            if (_requiresBoardRemap) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Ten plan zawiera chwytotablicę lub identyfikatory chwytów spoza aktualnego katalogu Beastmaker 1000/2000. Zachowano parametry ćwiczeń, ale niezgodne chwyty trzeba ponownie zaznaczyć na wybranej tablicy.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text('Twój plan', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'Nazwa treningu'),
              validator: (value) => isValidName(value ?? '')
                  ? null
                  : (value ?? '').trim().isEmpty
                  ? 'Podaj nazwę treningu'
                  : 'Nazwa może mieć najwyżej ${WorkoutLimits.maxNameLength} znaków',
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _descriptionController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Opis treningu'),
              validator: _validateDescription,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<WorkoutLevel?>(
              isExpanded: true,
              initialValue: _level,
              decoration: const InputDecoration(labelText: 'Poziom trudności'),
              items: [
                for (final level in [null, ...WorkoutLevel.values])
                  DropdownMenuItem(
                    value: level,
                    child: Text(levelLabel(level)),
                  ),
              ],
              onChanged: (value) => setState(() {
                _level = value;
                _scheduleDraftSave();
              }),
            ),
            const SizedBox(height: 10),
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Chwytotablica'),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isDense: true,
                  isExpanded: true,
                  value: _boardId,
                  items: boards
                      .map(
                        (board) => DropdownMenuItem(
                          value: board.id,
                          child: Text(board.name),
                        ),
                      )
                      .toList(),
                  onChanged: _changeBoard,
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _warmupController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Rozgrzewka (s)',
                helperText: 'Wpisz 0, aby pominąć rozgrzewkę.',
              ),
              validator: (value) => _validateInt(
                value,
                min: WorkoutLimits.warmupSeconds.min,
                max: WorkoutLimits.warmupSeconds.max,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Ćwiczenia (${_exercises.length})',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _addExercise,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Dodaj'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._exercises.asMap().entries.map(
              (entry) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _buildExerciseCard(entry.value, entry.key, board),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExerciseDraft {
  _ExerciseDraft({
    String? id,
    required String name,
    required String description,
    required List<String> defaultHoldIds,
    List<String>? selectedHoldIdsOverride,
    int sets = 3,
    int reps = 5,
    int hangSeconds = 7,
    int restSeconds = 3,
    int setRestSeconds = 180,
    List<List<String>>? holdIdsBySet,
    List<String?>? gripTypeBySet,
    List<double?>? loadKgBySet,
    List<String>? loadTextsPerSet,
    String? gripType,
    double? loadKg,
    Map<String, HoldAssignment>? holdAssignments,
    bool? perSetMode,
    this.expanded = true,
  }) : id = id ?? _uuid.v4(),
       nameController = TextEditingController(text: name),
       descriptionController = TextEditingController(text: description),
       setsController = TextEditingController(text: '$sets'),
       repsController = TextEditingController(text: '$reps'),
       hangController = TextEditingController(text: '$hangSeconds'),
       restController = TextEditingController(text: '$restSeconds'),
       setRestController = TextEditingController(text: '$setRestSeconds'),
       loadController = TextEditingController(
         text: loadKg == null ? '' : _formatLoad(loadKg),
       ),
       selectedHoldIds = Set<String>.from(
         selectedHoldIdsOverride ?? defaultHoldIds,
       ),
       holdsPerSet =
           holdIdsBySet?.map((holds) => Set<String>.from(holds)).toList() ??
           <Set<String>>[],
       useDifferentHoldsPerSet =
           perSetMode ??
           (holdIdsBySet != null ||
               gripTypeBySet != null ||
               loadKgBySet != null ||
               loadTextsPerSet != null),
       gripType = gripType,
       gripTypesPerSet =
           gripTypeBySet?.toList() ??
           // Growable: changing the set count resizes this list in place.
           List<String?>.filled(sets, gripType, growable: true),
       loadControllersPerSet =
           loadTextsPerSet
               ?.map((value) => TextEditingController(text: value))
               .toList() ??
           loadKgBySet
               ?.map(
                 (value) => TextEditingController(
                   text: value == null ? '' : _formatLoad(value),
                 ),
               )
               .toList() ??
           List.generate(
             sets,
             (_) => TextEditingController(
               text: loadKg == null ? '' : _formatLoad(loadKg),
             ),
           ),
       holdAssignments = Map<String, HoldAssignment>.from(
         holdAssignments ?? const {},
       ) {
    resizeSetSelections(sets);
  }

  factory _ExerciseDraft.fromExercise(
    WorkoutExercise exercise, {
    bool preserveHolds = true,
  }) {
    final assignments = <String, HoldAssignment>{
      if (preserveHolds)
        for (final assignment in exercise.holdAssignments)
          assignment.holdId: assignment,
    };
    if (preserveHolds) {
      for (final holdId in exercise.allHoldIds) {
        assignments.putIfAbsent(holdId, () => HoldAssignment.empty(holdId));
      }
    }
    return _ExerciseDraft(
      id: exercise.id,
      name: exercise.name,
      description: exercise.description,
      defaultHoldIds: preserveHolds ? exercise.holdIds : const [],
      selectedHoldIdsOverride: preserveHolds ? null : const [],
      sets: exercise.sets,
      reps: exercise.reps,
      hangSeconds: exercise.hangSeconds,
      restSeconds: exercise.restSeconds,
      setRestSeconds: exercise.setRestSeconds,
      holdIdsBySet: exercise.holdIdsBySet == null
          ? null
          : (preserveHolds
                ? exercise.holdIdsBySet
                : List.generate(exercise.sets, (_) => <String>[])),
      gripTypeBySet: exercise.gripTypeBySet,
      loadKgBySet: exercise.loadKgBySet,
      gripType: exercise.gripType,
      loadKg: exercise.loadKg,
      holdAssignments: assignments,
      expanded: false,
    );
  }

  factory _ExerciseDraft.fromDraftJson(Map<String, Object?> json) {
    final rawHoldIdsBySet = json['holdIdsBySet'] as List<Object?>?;
    final rawAssignments =
        json['holdAssignments'] as List<Object?>? ?? const [];
    final assignments = <String, HoldAssignment>{};
    for (final raw in rawAssignments) {
      final assignment = HoldAssignment.fromJson(raw as Map<String, Object?>);
      assignments[assignment.holdId] = assignment;
    }
    return _ExerciseDraft(
      id: json['id'] as String?,
      name: json['name'] as String? ?? 'Ćwiczenie',
      description: json['description'] as String? ?? '',
      defaultHoldIds: (json['selectedHoldIds'] as List<Object?>? ?? const [])
          .whereType<String>()
          .toList(),
      selectedHoldIdsOverride:
          (json['selectedHoldIds'] as List<Object?>? ?? const [])
              .whereType<String>()
              .toList(),
      sets: json['sets'] as int? ?? 3,
      reps: json['reps'] as int? ?? 5,
      hangSeconds: json['hangSeconds'] as int? ?? 7,
      restSeconds: json['restSeconds'] as int? ?? 3,
      setRestSeconds: json['setRestSeconds'] as int? ?? 180,
      holdIdsBySet: rawHoldIdsBySet
          ?.map((set) => (set as List<Object?>).whereType<String>().toList())
          .toList(),
      gripTypeBySet: (json['gripTypeBySet'] as List<Object?>?)
          ?.map((value) => value as String?)
          .toList(),
      loadTextsPerSet: (json['loadTextsPerSet'] as List<Object?>?)
          ?.map((value) => value as String? ?? '')
          .toList(),
      gripType: json['gripType'] as String?,
      // The draft stores the field text, which may be empty.
      loadKg: parseLoadKg(json['loadKg'] as String? ?? '').kg,
      holdAssignments: assignments,
      perSetMode:
          json['useDifferentHoldsPerSet'] as bool? ?? (rawHoldIdsBySet != null),
      expanded: true,
    );
  }

  final String id;
  final TextEditingController nameController;
  final TextEditingController descriptionController;
  final TextEditingController setsController;
  final TextEditingController repsController;
  final TextEditingController hangController;
  final TextEditingController restController;
  final TextEditingController setRestController;
  final TextEditingController loadController;
  final Set<String> selectedHoldIds;
  List<Set<String>> holdsPerSet;
  List<String?> gripTypesPerSet;
  List<TextEditingController> loadControllersPerSet;
  final Map<String, HoldAssignment> holdAssignments;
  bool useDifferentHoldsPerSet;
  int activeSetIndex = 0;
  int expansionRevision = 0;
  String? gripType;
  bool expanded;

  int get setCount => int.tryParse(setsController.text) ?? 3;
  int get reps => int.tryParse(repsController.text) ?? 5;
  int get hangSeconds => int.tryParse(hangController.text) ?? 7;
  int get restSeconds => int.tryParse(restController.text) ?? 3;
  int get setRestSeconds => int.tryParse(setRestController.text) ?? 180;

  Set<String> get allSelectedHoldIds {
    if (!useDifferentHoldsPerSet) return Set<String>.from(selectedHoldIds);
    return holdsPerSet.expand((holds) => holds).toSet();
  }

  HoldAssignment assignmentFor(String holdId) =>
      holdAssignments.putIfAbsent(holdId, () => HoldAssignment.empty(holdId));

  void setHandEnabled(String holdId, bool leftHand, bool enabled) {
    final assignment = assignmentFor(holdId);
    final config = leftHand ? assignment.leftHand : assignment.rightHand;
    final updated = config.copyWith(enabled: enabled);
    holdAssignments[holdId] = leftHand
        ? assignment.copyWith(leftHand: updated)
        : assignment.copyWith(rightHand: updated);
  }

  void setFinger(
    String holdId,
    bool leftHand,
    ClimbingFinger finger,
    bool selected,
  ) {
    final assignment = assignmentFor(holdId);
    final config = leftHand ? assignment.leftHand : assignment.rightHand;
    final fingers = List<ClimbingFinger>.from(config.fingers);
    if (selected && !fingers.contains(finger)) {
      fingers.add(finger);
    } else if (!selected) {
      fingers.remove(finger);
    }
    final updated = config.copyWith(fingers: fingers);
    holdAssignments[holdId] = leftHand
        ? assignment.copyWith(leftHand: updated)
        : assignment.copyWith(rightHand: updated);
  }

  void resizeSetSelections(int count) {
    if (count < 1) return;
    while (holdsPerSet.length < count) {
      final source = holdsPerSet.isEmpty ? selectedHoldIds : holdsPerSet.last;
      holdsPerSet.add(Set<String>.from(source));
    }
    if (holdsPerSet.length > count) {
      holdsPerSet.removeRange(count, holdsPerSet.length);
    }
    while (gripTypesPerSet.length < count) {
      gripTypesPerSet.add(
        gripTypesPerSet.isEmpty ? gripType : gripTypesPerSet.last,
      );
    }
    if (gripTypesPerSet.length > count) {
      gripTypesPerSet.removeRange(count, gripTypesPerSet.length);
    }
    while (loadControllersPerSet.length < count) {
      final source = loadControllersPerSet.isEmpty
          ? loadController.text
          : loadControllersPerSet.last.text;
      loadControllersPerSet.add(TextEditingController(text: source));
    }
    if (loadControllersPerSet.length > count) {
      final removed = loadControllersPerSet.sublist(count);
      for (final controller in removed) {
        controller.dispose();
      }
      loadControllersPerSet.removeRange(count, loadControllersPerSet.length);
    }
    if (activeSetIndex >= count) activeSetIndex = count - 1;
  }

  void forceExpand() {
    expanded = true;
    expansionRevision++;
  }

  void togglePerSetMode(bool enabled) {
    useDifferentHoldsPerSet = enabled;
    if (enabled) {
      for (final controller in loadControllersPerSet) {
        controller.dispose();
      }
      holdsPerSet = List.generate(
        setCount,
        (_) => Set<String>.from(selectedHoldIds),
      );
      gripTypesPerSet = List<String?>.filled(
        setCount,
        gripType,
        growable: true,
      );
      loadControllersPerSet = List.generate(
        setCount,
        (_) => TextEditingController(text: loadController.text),
      );
      activeSetIndex = 0;
    } else {
      if (holdsPerSet.isNotEmpty) {
        selectedHoldIds
          ..clear()
          ..addAll(holdsPerSet.first);
      }
      if (gripTypesPerSet.isNotEmpty) {
        gripType = gripTypesPerSet.first;
      }
      if (loadControllersPerSet.isNotEmpty) {
        loadController.text = loadControllersPerSet.first.text;
      }
      for (final controller in loadControllersPerSet) {
        controller.dispose();
      }
      loadControllersPerSet = [];
      gripTypesPerSet = [];
    }
  }

  Map<String, Object?> toDraftJson() => {
    'id': id,
    'name': nameController.text,
    'description': descriptionController.text,
    'sets': setCount,
    'reps': reps,
    'hangSeconds': hangSeconds,
    'restSeconds': restSeconds,
    'setRestSeconds': setRestSeconds,
    'selectedHoldIds': (selectedHoldIds.toList()..sort()),
    'holdIdsBySet': useDifferentHoldsPerSet
        ? holdsPerSet.map((holds) => holds.toList()).toList()
        : null,
    'useDifferentHoldsPerSet': useDifferentHoldsPerSet,
    'gripType': gripType,
    'gripTypeBySet': useDifferentHoldsPerSet ? gripTypesPerSet : null,
    'loadKg': loadController.text,
    'loadTextsPerSet': useDifferentHoldsPerSet
        ? loadControllersPerSet.map((controller) => controller.text).toList()
        : null,
    'holdAssignments': holdAssignments.values
        .map((assignment) => assignment.toJson())
        .toList(),
  };

  WorkoutExercise toExercise() {
    final perSet = useDifferentHoldsPerSet
        ? holdsPerSet.map((holds) => holds.toList()).toList()
        : null;
    final defaultHolds = useDifferentHoldsPerSet
        ? List<String>.from(holdsPerSet.first)
        : selectedHoldIds.toList();
    final perSetLoads = useDifferentHoldsPerSet
        ? [
            for (final controller in loadControllersPerSet)
              parseLoadKg(controller.text).kg,
          ]
        : null;
    final selectedIds = allSelectedHoldIds;
    return WorkoutExercise(
      id: id,
      name: nameController.text.trim(),
      description: descriptionController.text.trim(),
      holdIds: defaultHolds,
      holdIdsBySet: perSet,
      holdAssignments: selectedIds
          .map(
            (holdId) => holdAssignments[holdId] ?? HoldAssignment.empty(holdId),
          )
          .toList(),
      sets: setCount,
      reps: reps,
      hangSeconds: hangSeconds,
      restSeconds: restSeconds,
      setRestSeconds: setRestSeconds,
      gripType: useDifferentHoldsPerSet ? gripTypesPerSet.first : gripType,
      loadKg: useDifferentHoldsPerSet
          ? perSetLoads?.first
          : parseLoadKg(loadController.text).kg,
      gripTypeBySet: useDifferentHoldsPerSet
          ? List<String?>.from(gripTypesPerSet)
          : null,
      loadKgBySet: perSetLoads,
    );
  }

  void dispose() {
    nameController.dispose();
    descriptionController.dispose();
    setsController.dispose();
    repsController.dispose();
    hangController.dispose();
    restController.dispose();
    setRestController.dispose();
    loadController.dispose();
    for (final controller in loadControllersPerSet) {
      controller.dispose();
    }
  }
}

String _formatLoad(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toString();

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.min,
    required this.max,
    required this.validator,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final int min;
  final int max;
  final String? Function(String?, {required int min, required int max})
  validator;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label),
    validator: (value) => validator(value, min: min, max: max),
    onChanged: onChanged,
  );
}
