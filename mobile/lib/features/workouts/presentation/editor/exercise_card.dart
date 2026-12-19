import 'package:material_ui/material_ui.dart';

import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/training_ui.dart';
import '../../../boards/domain/board.dart';
import '../../domain/workout_draft.dart';
import '../../domain/workout_limits.dart';
import '../workout_labels.dart';
import 'editor_messages.dart';
import 'hold_editor.dart';

/// One exercise of the editor: name, parameters and holds. Text fields keep
/// their own text while the user types and report each change.
class ExerciseCard extends StatelessWidget {
  const ExerciseCard({
    required this.exercise,
    required this.index,
    required this.board,
    required this.revision,
    required this.onChange,
    required this.onExpanded,
    this.onRemove,
    super.key,
  });

  final ExerciseDraft exercise;
  final int index;

  /// Null while the plan's board is missing from the catalog.
  final BoardDefinition? board;

  /// Changes when the editor opens this card itself, e.g. to show a problem.
  final int revision;
  final ExerciseChange onChange;
  final ValueChanged<bool> onExpanded;

  /// Null for the only exercise, which cannot be removed.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final board = this.board;
    final name = exercise.name.trim();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        // Not a PageStorageKey: the tile would store its bool under the key
        // that text fields inside it read back as a scroll offset.
        key: ValueKey('workout-exercise-${exercise.id}-$revision'),
        maintainState: true,
        initiallyExpanded: exercise.expanded,
        onExpansionChanged: onExpanded,
        leading: CircleAvatar(child: Text('${index + 1}')),
        title: Text(
          name.isEmpty ? 'Ćwiczenie ${index + 1}' : name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${setsLabel(exercise.setCount)} · ${exercise.reps} powt. · ${exercise.hangSeconds} s zwisu',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onRemove case final remove?)
              IconButton(
                tooltip: 'Usuń ćwiczenie',
                onPressed: remove,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            Icon(
              exercise.expanded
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
            initialValue: exercise.name,
            decoration: const InputDecoration(labelText: 'Nazwa ćwiczenia'),
            validator: (value) =>
                validateName(value, missing: 'Podaj nazwę ćwiczenia'),
            onChanged: (text) =>
                onChange((draft) => draft.copyWith(name: text)),
          ),
          const SizedBox(height: 10),
          TextFormField(
            initialValue: exercise.description,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Opis / instrukcja'),
            validator: validateDescription,
            onChanged: (text) =>
                onChange((draft) => draft.copyWith(description: text)),
          ),
          const SizedBox(height: 16),
          const Align(
            alignment: Alignment.centerLeft,
            child: Caption('Parametry'),
          ),
          const SizedBox(height: 12),
          if (!exercise.perSet) ...[
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: exercise.gripType,
              decoration: const InputDecoration(labelText: 'Technika chwytu'),
              items: [
                for (final MapEntry(:key, :value)
                    in gripTechniqueLabels.entries)
                  DropdownMenuItem(value: key, child: Text(value)),
              ],
              onChanged: (grip) => onChange((draft) => draft.withGrip(grip)),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  value: exercise.sets,
                  label: 'Serie',
                  limits: WorkoutLimits.sets,
                  onChanged: (text) =>
                      onChange((draft) => draft.withSets(text)),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _NumberField(
                  value: exercise.reps,
                  label: 'Powtórzenia',
                  limits: WorkoutLimits.reps,
                  onChanged: (text) =>
                      onChange((draft) => draft.copyWith(reps: text)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  value: exercise.hangSeconds,
                  label: 'Zwis (s)',
                  limits: WorkoutLimits.hangSeconds,
                  onChanged: (text) =>
                      onChange((draft) => draft.copyWith(hangSeconds: text)),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _NumberField(
                  value: exercise.restSeconds,
                  label: 'Przerwa (s)',
                  limits: WorkoutLimits.repRestSeconds,
                  onChanged: (text) =>
                      onChange((draft) => draft.copyWith(restSeconds: text)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _NumberField(
            value: exercise.setRestSeconds,
            label: 'Przerwa między seriami (s)',
            limits: WorkoutLimits.setRestSeconds,
            onChanged: (text) =>
                onChange((draft) => draft.copyWith(setRestSeconds: text)),
          ),
          const SizedBox(height: 10),
          if (!exercise.perSet) ...[
            TextFormField(
              initialValue: exercise.load,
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
              validator: validateLoad,
              onChanged: (text) => onChange((draft) => draft.withLoad(text)),
            ),
            const SizedBox(height: 10),
          ],
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: exercise.perSet,
            onChanged: (enabled) =>
                onChange((draft) => draft.withPerSet(enabled)),
            title: const Text('Różne chwyty w seriach'),
            subtitle: const Text(
              'Osobne chwyty, technika i obciążenie dla serii 1, 2, 3…',
            ),
          ),
          if (board != null)
            HoldEditor(board: board, exercise: exercise, onChange: onChange),
          if (exercise.perSet) ...[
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
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.value,
    required this.label,
    required this.limits,
    required this.onChanged,
  });

  final String value;
  final String label;
  final IntRange limits;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: value,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label),
    validator: (text) => validateWholeNumber(text, limits),
    onChanged: onChanged,
  );
}
