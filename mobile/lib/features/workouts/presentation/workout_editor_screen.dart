import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/widgets/training_ui.dart';
import '../../boards/application/boards_providers.dart';
import '../../boards/domain/board_repository.dart';
import '../application/workout_editor_controller.dart';
import '../domain/workout.dart';
import '../domain/workout_draft.dart';
import '../domain/workout_limits.dart';
import 'editor/editor_messages.dart';
import 'editor/exercise_card.dart';
import 'workout_labels.dart';

/// Creates a plan, or edits a private one. All editing state lives in
/// [WorkoutEditorController]; this screen lays it out and asks before
/// changes that drop the user's choices.
class WorkoutEditorScreen extends ConsumerStatefulWidget {
  const WorkoutEditorScreen({super.key, this.workoutId});
  final String? workoutId;

  @override
  ConsumerState<WorkoutEditorScreen> createState() =>
      _WorkoutEditorScreenState();
}

class _WorkoutEditorScreenState extends ConsumerState<WorkoutEditorScreen> {
  final _formKey = GlobalKey<FormState>();

  /// Kept from the last build: `ref` cannot be used in [dispose].
  WorkoutEditorController? _editor;

  @override
  void dispose() {
    _editor?.leave();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changeBoard(WorkoutDraft draft, String? boardId) async {
    if (boardId == null || boardId == draft.boardId) return;
    final editor = _editor!;
    if (draft.exercises.any((exercise) => exercise.allHolds.isNotEmpty)) {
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
    editor.edit((draft) => draft.onBoard(boardId));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final EditorSaveResult? result;
    try {
      result = await _editor!.save();
    } catch (_) {
      // The draft stays stored, so nothing typed so far is lost.
      _showMessage('Nie udało się zapisać planu. Spróbuj ponownie.');
      return;
    }
    if (!mounted) return;
    switch (result) {
      case EditorSaved(:final planId):
        context.go(AppRoutes.workout(planId));
      case EditorRejected(:final issue):
        _showMessage(draftIssueMessage(issue));
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = workoutEditorProvider(widget.workoutId);
    final editor = ref.watch(provider.notifier);
    _editor = editor;
    final state = ref.watch(provider);
    final boards = ref.watch(boardsProvider).value ?? const [];
    final draft = state.draft;
    if (draft == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final board = boards.byId(draft.boardId);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.workoutId == null ? 'Nowy trening' : 'Edytuj trening',
        ),
      ),
      bottomNavigationBar: ActionBar(
        child: FilledButton.icon(
          onPressed: state.saving ? null : _save,
          icon: const Icon(Icons.check_rounded),
          label: Text(state.saving ? 'Zapisywanie…' : 'Zapisz plan'),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            if (state.requiresBoardRemap) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Ten plan zawiera chwytotablicę lub identyfikatory chwytów spoza aktualnego katalogu Beastmaker 1000/2000. Zachowano parametry ćwiczeń, ale niezgodne chwyty trzeba ponownie zaznaczyć na wybranej tablicy.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text('Twój plan', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: draft.name,
              decoration: const InputDecoration(labelText: 'Nazwa treningu'),
              validator: (value) =>
                  validateName(value, missing: 'Podaj nazwę treningu'),
              onChanged: (text) =>
                  editor.edit((draft) => draft.copyWith(name: text)),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: draft.description,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Opis treningu'),
              validator: validateDescription,
              onChanged: (text) =>
                  editor.edit((draft) => draft.copyWith(description: text)),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<WorkoutLevel?>(
              isExpanded: true,
              initialValue: draft.level,
              decoration: const InputDecoration(labelText: 'Poziom trudności'),
              items: [
                for (final level in [null, ...WorkoutLevel.values])
                  DropdownMenuItem(
                    value: level,
                    child: Text(levelLabel(level)),
                  ),
              ],
              onChanged: (level) =>
                  editor.edit((draft) => draft.copyWith(level: level)),
            ),
            const SizedBox(height: 10),
            InputDecorator(
              decoration: const InputDecoration(labelText: 'Chwytotablica'),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isDense: true,
                  isExpanded: true,
                  value: draft.boardId,
                  items: [
                    for (final board in boards)
                      DropdownMenuItem(
                        value: board.id,
                        child: Text(board.name),
                      ),
                  ],
                  onChanged: (id) => _changeBoard(draft, id),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: draft.warmup,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Rozgrzewka (s)',
                helperText: 'Wpisz 0, aby pominąć rozgrzewkę.',
              ),
              validator: (value) =>
                  validateWholeNumber(value, WorkoutLimits.warmupSeconds),
              onChanged: (text) =>
                  editor.edit((draft) => draft.copyWith(warmup: text)),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Ćwiczenia (${draft.exercises.length})',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: editor.addExercise,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Dodaj'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final (index, exercise) in draft.exercises.indexed)
              Padding(
                key: ValueKey(exercise.id),
                padding: const EdgeInsets.only(bottom: 10),
                child: ExerciseCard(
                  exercise: exercise,
                  index: index,
                  board: board,
                  revision: state.revision,
                  onChange: (change) => editor.editExercise(index, change),
                  onExpanded: (expanded) =>
                      editor.setExpanded(index, expanded: expanded),
                  onRemove: draft.exercises.length > 1
                      ? () => editor.removeExercise(index)
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
