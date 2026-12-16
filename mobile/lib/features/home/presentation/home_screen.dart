import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/section_header.dart';
import '../../workouts/domain/models.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appControllerProvider);
    final controller = ref.read(appControllerProvider.notifier);
    final lastWorkout = state.lastWorkout;
    final featured = state.workouts.firstOrNull;
    final today = DateFormat('EEEE, d MMMM', 'pl_PL').format(DateTime.now());

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
              sliver: SliverList.list(
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Icon(
                          Icons.terrain_rounded,
                          color: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CHWYTAK',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(letterSpacing: 1.2),
                            ),
                            Text(
                              today,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton.filledTonal(
                        onPressed: () => context.go('/profile'),
                        icon: const Icon(Icons.person_outline_rounded),
                        tooltip: 'Profil',
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'Cześć, gotowy na trening?',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Wybierz zapisany plan i przejdź przez jego serie. Plan jest dostępny również bez internetu.',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  _HeroCard(
                    active: lastWorkout != null,
                    title: lastWorkout != null
                        ? 'Ostatnio używany plan'
                        : 'Zacznij od dobrego planu',
                    subtitle: lastWorkout != null ? lastWorkout.name : 'Wybierz gotowy plan lub przygotuj własny trening na Beastmaker 1000 albo 2000.',
                    buttonLabel: lastWorkout != null
                        ? 'OTWÓRZ OSTATNI PLAN'
                        : 'ZOBACZ TRENINGI',
                    onPressed: () {
                      if (lastWorkout != null) {
                        context.push('/workouts/${lastWorkout.id}');
                      } else {
                        context.go('/workouts');
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _StatCard(
                          icon: Icons.fitness_center_rounded,
                          value: '${state.workouts.length}',
                          label: 'Plany lokalne',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _StatCard(
                          icon: Icons.check_circle_outline_rounded,
                          value: '${state.history.length}',
                          label: 'Wykonane treningi',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _StatCard(
                          icon: Icons.sync_rounded,
                          value: '${state.pendingSyncCount}',
                          label: 'Do synchronizacji',
                        ),
                      ),
                    ],
                  ),
                  if (state.conflictSyncCount > 0) ...[
                    const SizedBox(height: 12),
                    Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.warning_amber_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        title: Text(
                          'Konflikty synchronizacji: ${state.conflictSyncCount}',
                        ),
                        subtitle: const Text(
                          'Rozwiąż je w profilu, aby wysłać lokalne zmiany.',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.go('/profile'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 26),
                  SectionHeader(
                    title: 'Polecany trening',
                    actionLabel: 'Wszystkie',
                    onAction: () => context.go('/workouts'),
                  ),
                  const SizedBox(height: 12),
                  if (featured != null)
                    _FeaturedWorkoutCard(
                      workout: featured,
                      onTap: () => context.push('/workouts/${featured.id}'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () => context.go('/workouts/new'),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Utwórz pierwszy trening'),
                    ),
                  const SizedBox(height: 26),
                  SectionHeader(
                    title: 'Twój sprzęt',
                    actionLabel: 'Katalog',
                    onAction: () => context.go('/boards'),
                  ),
                  const SizedBox(height: 12),
                  _BoardShortcut(
                    name:
                        state.boardById(state.selectedBoardId)?.name ??
                        'Wybierz chwytotablicę',
                    manufacturer:
                        state.boardById(state.selectedBoardId)?.manufacturer ??
                        'Katalog modeli',
                    onTap: () => context.go('/boards'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: state.isRefreshing
                        ? null
                        : controller.refreshFromApi,
                    icon: state.isRefreshing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                    label: Text(
                      state.isRefreshing
                          ? 'Odświeżanie…'
                          : 'Odśwież katalog i plany z backendu',
                    ),
                  ),
                  const SizedBox(height: 28),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.active,
    required this.title,
    required this.subtitle,
    required this.buttonLabel,
    required this.onPressed,
  });
  final bool active;
  final String title;
  final String subtitle;
  final String buttonLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: Theme.of(context).brightness == Brightness.dark
              ? const [Color(0xFF244438), Color(0xFF192A2E)]
              : const [Color(0xFFDBF2E5), Color(0xFFC5E7D7)],
        ),
        borderRadius: BorderRadius.circular(25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            active ? Icons.history_rounded : Icons.sports_gymnastics_rounded,
            size: 30,
            color: scheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(color: const Color(0xFF143A2B)),
          ),
          const SizedBox(height: 7),
          Text(
            subtitle,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: const Color(0xFF315747)),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onPressed,
            icon: Icon(
              active ? Icons.play_arrow_rounded : Icons.arrow_forward_rounded,
            ),
            label: Text(buttonLabel),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF1D5B43),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 19),
          const SizedBox(height: 10),
          Text(value, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 2,
          ),
        ],
      ),
    ),
  );
}

class _FeaturedWorkoutCard extends StatelessWidget {
  const _FeaturedWorkoutCard({required this.workout, required this.onTap});
  final WorkoutTemplate workout;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(17),
              ),
              child: Icon(
                Icons.fitness_center_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: 25,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    workout.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${workout.estimatedMinutes} min · ${workout.exerciseCount} serii/ćwiczeń',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    ),
  );
}

class _BoardShortcut extends StatelessWidget {
  const _BoardShortcut({
    required this.name,
    required this.manufacturer,
    required this.onTap,
  });
  final String name;
  final String manufacturer;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      onTap: onTap,
      leading: const CircleAvatar(child: Icon(Icons.grid_view_rounded)),
      title: Text(name),
      subtitle: Text(manufacturer),
      trailing: const Icon(Icons.chevron_right_rounded),
    ),
  );
}
