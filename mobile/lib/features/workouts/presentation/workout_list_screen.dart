import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/section_header.dart';
import '../domain/models.dart';

class WorkoutListScreen extends ConsumerStatefulWidget {
  const WorkoutListScreen({super.key});
  @override
  ConsumerState<WorkoutListScreen> createState() => _WorkoutListScreenState();
}

class _WorkoutListScreenState extends ConsumerState<WorkoutListScreen> {
  int _filter = 0;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appControllerProvider);
    final workouts = state.workouts.where((workout) {
      final matchesFilter =
          _filter == 0 ||
          (_filter == 1 && workout.isSystem) ||
          (_filter == 2 && !workout.isSystem);
      final matchesQuery =
          workout.name.toLowerCase().contains(_query.toLowerCase()) ||
          workout.goal.toLowerCase().contains(_query.toLowerCase());
      return matchesFilter && matchesQuery;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Treningi'),
        actions: [
          IconButton.filledTonal(
            onPressed: () => context.push('/workouts/new'),
            icon: const Icon(Icons.add_rounded),
            tooltip: 'Utwórz trening',
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Text(
            'Wybierz plan dla swojej sesji albo przygotuj własny.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Szukaj treningu',
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FilterChip(
                  label: 'Wszystkie',
                  selected: _filter == 0,
                  onTap: () => setState(() => _filter = 0),
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: 'Gotowe',
                  selected: _filter == 1,
                  onTap: () => setState(() => _filter = 1),
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: 'Moje plany',
                  selected: _filter == 2,
                  onTap: () => setState(() => _filter = 2),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          SectionHeader(
            title:
                '${workouts.length} ${workouts.length == 1 ? 'plan' : 'planów'}',
          ),
          const SizedBox(height: 12),
          if (workouts.isEmpty)
            const _EmptyWorkouts()
          else
            ...workouts.map(
              (workout) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _WorkoutTile(
                  workout: workout,
                  onTap: () => context.push('/workouts/${workout.id}'),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/workouts/new'),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Własny trening'),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onTap(),
  );
}

class _WorkoutTile extends StatelessWidget {
  const _WorkoutTile({required this.workout, required this.onTap});
  final WorkoutTemplate workout;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final color = switch (workout.level) {
      WorkoutLevel.beginner => const Color(0xFF63BD91),
      WorkoutLevel.intermediate => const Color(0xFFE0A94F),
      WorkoutLevel.advanced => const Color(0xFFD97C70),
    };
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(17),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      workout.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    levelLabel(workout.level.name),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                workout.subtitle,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 15),
              Row(
                children: [
                  const Icon(Icons.timer_outlined, size: 16),
                  const SizedBox(width: 5),
                  Text(
                    'ok. ${workout.estimatedMinutes} min',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(width: 14),
                  const Icon(Icons.repeat_rounded, size: 16),
                  const SizedBox(width: 5),
                  Text(
                    '${workout.exercises.fold<int>(0, (sum, exercise) => sum + exercise.sets)} serii',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Spacer(),
                  Icon(
                    workout.isSystem
                        ? Icons.verified_outlined
                        : Icons.person_outline,
                    size: 17,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    workout.isSystem ? 'Gotowy' : 'Własny',
                    style: Theme.of(context).textTheme.bodySmall,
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

class _EmptyWorkouts extends StatelessWidget {
  const _EmptyWorkouts();
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(26),
      child: Column(
        children: [
          const Icon(Icons.search_off_rounded, size: 34),
          const SizedBox(height: 10),
          Text(
            'Nie znaleziono treningów',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 5),
          Text(
            'Zmień wyszukiwanie lub utwórz własny plan.',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}
