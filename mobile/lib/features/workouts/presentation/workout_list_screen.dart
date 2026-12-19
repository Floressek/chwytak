import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/training_ui.dart';
import '../../boards/application/boards_providers.dart';
import '../../boards/domain/board.dart';
import '../../boards/domain/board_repository.dart';
import '../application/workouts_providers.dart';
import '../domain/workout.dart';
import 'favorite_button.dart';
import 'workout_labels.dart';

enum _Group {
  all('Wszystkie'),
  ready('Gotowe'),
  mine('Moje'),
  starred('Ulubione');

  const _Group(this.label);
  final String label;
}

class WorkoutListScreen extends ConsumerStatefulWidget {
  const WorkoutListScreen({super.key});
  @override
  ConsumerState<WorkoutListScreen> createState() => _WorkoutListScreenState();
}

class _WorkoutListScreenState extends ConsumerState<WorkoutListScreen> {
  _Group _filter = _Group.all;
  bool _filtersOpen = false;
  bool _myBoard = false;
  bool _short = false;
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final plans = ref.watch(workoutsProvider).value ?? const [];
    final boards = ref.watch(boardsProvider).value ?? const [];
    final selectedBoardId = ref.watch(selectedBoardIdProvider);
    final theme = Theme.of(context);
    final query = _query.text.trim().toLowerCase();
    final favorites = ref.watch(favoritePlansProvider);
    final moreFilters = _myBoard || _short;
    final workouts = plans.where((w) {
      final inGroup = switch (_filter) {
        _Group.all => true,
        _Group.ready => w.isSystem,
        _Group.mine => !w.isSystem,
        _Group.starred => favorites.value?.contains(w.id) ?? false,
      };
      if (!inGroup ||
          (_myBoard && w.boardId != selectedBoardId) ||
          (_short && w.estimatedMinutes > 15)) {
        return false;
      }
      final board = boards.byId(w.boardId);
      return [
        w.name,
        w.goal,
        board?.name ?? '',
      ].any((text) => text.toLowerCase().contains(query));
    }).toList();
    final emptyGroup = query.isEmpty && !moreFilters;
    final quickFilters = Wrap(
      spacing: 8,
      children: [
        if (_filtersOpen || _myBoard)
          FilterChip(
            label: const Text('Moja tablica'),
            selected: _myBoard,
            onSelected: (v) => setState(() => _myBoard = v),
          ),
        if (_filtersOpen || _short)
          FilterChip(
            label: const Text('Do 15 min'),
            selected: _short,
            onSelected: (v) => setState(() => _short = v),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Treningi'),
        actions: [
          TextButton.icon(
            onPressed: () => context.push(AppRoutes.newWorkout),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Nowy plan'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Nazwa, cel lub tablica',
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Wyczyść wyszukiwanie',
                            onPressed: () => setState(_query.clear),
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: _filtersOpen ? 'Ukryj filtry' : 'Więcej filtrów',
                style: IconButton.styleFrom(
                  backgroundColor: moreFilters || _filtersOpen
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surface,
                  foregroundColor: moreFilters || _filtersOpen
                      ? theme.colorScheme.onPrimaryContainer
                      : theme.colorScheme.onSurface,
                  minimumSize: const Size(50, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => setState(() => _filtersOpen = !_filtersOpen),
                icon: Icon(
                  _filtersOpen ? Icons.expand_less_rounded : Icons.tune_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (final group in _Group.values)
                ChoiceChip(
                  showCheckmark: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 6,
                  ),
                  label: Text(group.label),
                  selected: group == _filter,
                  onSelected: (_) => setState(() => _filter = group),
                ),
            ],
          ),
          if (MediaQuery.disableAnimationsOf(context))
            quickFilters
          else
            AnimatedSize(
              alignment: Alignment.topLeft,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: quickFilters,
            ),
          const SizedBox(height: 12),
          if (_filter == _Group.starred && favorites.isLoading)
            const LinearProgressIndicator()
          else if (_filter == _Group.starred && favorites.hasError)
            OutlinedButton(
              onPressed: () => ref.invalidate(favoritePlansProvider),
              child: const Text('Wczytaj ulubione ponownie'),
            )
          else if (workouts.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.search_off_rounded,
                      size: 40,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _filter == _Group.mine && emptyGroup
                          ? 'Nie masz własnych planów'
                          : _filter == _Group.starred && emptyGroup
                          ? 'Dodaj plan do ulubionych, dotykając zakładki na jego karcie.'
                          : 'Brak pasujących planów',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    if (_filter == _Group.mine && emptyGroup)
                      FilledButton(
                        onPressed: () => context.push(AppRoutes.newWorkout),
                        child: const Text('Utwórz plan'),
                      )
                    else if (plans.isNotEmpty)
                      OutlinedButton(
                        onPressed: () => setState(() {
                          _query.clear();
                          _filter = _Group.all;
                          _myBoard = false;
                          _short = false;
                        }),
                        child: const Text('Wyczyść filtry'),
                      ),
                  ],
                ),
              ),
            )
          else
            ...workouts.map(
              (workout) => Reveal(
                key: ValueKey((workout.id, _filter, _short, _myBoard)),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _WorkoutTile(
                    workout: workout,
                    board: boards.byId(workout.boardId),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _WorkoutTile extends StatelessWidget {
  const _WorkoutTile({required this.workout, required this.board});
  final WorkoutTemplate workout;
  final BoardDefinition? board;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sets = workout.exercises.fold(0, (n, e) => n + e.sets);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push(AppRoutes.workout(workout.id)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Caption(board?.name ?? 'Brak tablicy')),
                  if (!workout.isSystem)
                    const Icon(
                      Icons.person_outline_rounded,
                      semanticLabel: 'Mój plan',
                    ),
                  FavoriteButton(workoutId: workout.id),
                ],
              ),
              Text(workout.name, style: theme.textTheme.titleLarge),
              Text(workout.subtitle, style: theme.textTheme.bodySmall),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${workout.estimatedMinutes} min',
                    style: theme.textTheme.labelLarge,
                  ),
                  Text(setsLabel(sets), style: theme.textTheme.labelLarge),
                  Text(
                    levelLabel(workout.level),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
