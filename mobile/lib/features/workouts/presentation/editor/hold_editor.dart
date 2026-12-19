import 'package:material_ui/material_ui.dart';

import '../../../boards/domain/board.dart';
import '../../../boards/widgets/board_map.dart';
import '../../domain/hold_assignment.dart';
import '../../domain/workout_draft.dart';
import '../hand_picker.dart';
import '../workout_labels.dart';
import 'editor_messages.dart';

typedef ExerciseChange = void Function(
  ExerciseDraft Function(ExerciseDraft exercise) change,
);

/// Holds of one exercise on the board: one choice for every set, or one per
/// set with its own technique and load, then the fingers of each hold.
class HoldEditor extends StatelessWidget {
  const HoldEditor({
    required this.board,
    required this.exercise,
    required this.onChange,
    super.key,
  });

  final BoardDefinition board;
  final ExerciseDraft exercise;
  final ExerciseChange onChange;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (exercise.perSet) _perSetPicker(context) else _singlePicker(context),
      _HoldAssignments(board: board, exercise: exercise, onChange: onChange),
    ],
  );

  Widget _singlePicker(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Dotknij chwytów na zdjęciu. Wybór obejmie wszystkie serie.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      _HoldSelection(board: board, exercise: exercise, onChange: onChange),
    ],
  );

  Widget _perSetPicker(BuildContext context) {
    final active = exercise.activeSet;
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
          children: [
            for (var set = 0; set < exercise.holdsBySet.length; set++)
              ChoiceChip(
                label: Text(
                  'Seria ${set + 1} · ${exercise.holdsBySet[set].length} chwytów',
                ),
                selected: active == set,
                onSelected: (_) =>
                    onChange((draft) => draft.copyWith(activeSet: set)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Parametry serii ${active + 1}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          isExpanded: true,
          key: ValueKey('grip-${exercise.id}-$active'),
          initialValue: exercise.gripTypeBySet[active],
          decoration: const InputDecoration(
            labelText: 'Rodzaj chwytu w tej serii',
          ),
          items: [
            for (final MapEntry(:key, :value) in gripTechniqueLabels.entries)
              DropdownMenuItem(value: key, child: Text(value)),
          ],
          onChanged: (grip) => onChange((draft) => draft.withGrip(grip)),
        ),
        const SizedBox(height: 8),
        TextFormField(
          key: ValueKey('load-${exercise.id}-$active'),
          initialValue: exercise.loadBySet[active],
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: false,
          ),
          decoration: const InputDecoration(
            labelText: 'Dodatkowe obciążenie w tej serii (kg)',
            hintText: 'Puste = bez dodatkowego obciążenia',
          ),
          validator: validateLoad,
          onChanged: (text) => onChange((draft) => draft.withLoad(text)),
        ),
        const SizedBox(height: 12),
        Text(
          'Chwyty – seria ${active + 1}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        _HoldSelection(board: board, exercise: exercise, onChange: onChange),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => onChange((draft) => draft.copyShownSetToOthers()),
            icon: const Icon(Icons.copy_all_outlined),
            label: const Text('Skopiuj ustawienia do pozostałych serii'),
          ),
        ),
      ],
    );
  }
}

/// The board map, a checklist and chips of the shown set's holds.
class _HoldSelection extends StatelessWidget {
  const _HoldSelection({
    required this.board,
    required this.exercise,
    required this.onChange,
  });

  final BoardDefinition board;
  final ExerciseDraft exercise;
  final ExerciseChange onChange;

  @override
  Widget build(BuildContext context) {
    final selected = exercise.shownHolds;
    void toggle(HoldDefinition hold) =>
        onChange((draft) => draft.toggleHold(hold.id));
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
              (hold) => selected.contains(hold.id),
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
}

/// Hands and fingers of every hold any set uses, so all of them can be set
/// without switching sets.
class _HoldAssignments extends StatelessWidget {
  const _HoldAssignments({
    required this.board,
    required this.exercise,
    required this.onChange,
  });

  final BoardDefinition board;
  final ExerciseDraft exercise;
  final ExerciseChange onChange;

  @override
  Widget build(BuildContext context) {
    final used = exercise.allHolds;
    final holds = board.holds.where((hold) => used.contains(hold.id)).toList();
    if (holds.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Text('Palce dla każdego chwytu', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Dotknij palców, których używasz na chwycie. Wyłącz rękę, jeśli go nie trzyma.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final hold in holds)
          Card(
            color: theme.colorScheme.surfaceContainerHighest,
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(hold.label, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  _handPicker(hold.id, Hand.left),
                  const Divider(height: 14),
                  _handPicker(hold.id, Hand.right),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _handPicker(String holdId, Hand hand) {
    final config = exercise.assignmentFor(holdId).forHand(hand);
    final left = hand == Hand.left;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: config.enabled,
          title: Text(left ? 'Lewa ręka' : 'Prawa ręka'),
          subtitle: Text(
            config.enabled
                ? 'Ręka używa tego chwytu'
                : 'Ręka wyłączona dla tego chwytu',
          ),
          onChanged: (enabled) => onChange(
            (draft) => draft.withHand(holdId, hand, enabled: enabled),
          ),
        ),
        if (config.enabled)
          HandPicker(
            leftHand: left,
            selected: config.fingers,
            onToggle: (finger) =>
                onChange((draft) => draft.toggleFinger(holdId, hand, finger)),
          ),
      ],
    );
  }
}
