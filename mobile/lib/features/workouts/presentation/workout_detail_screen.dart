import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/section_header.dart';
import '../../boards/widgets/board_map.dart';
import '../../media/workout_video_player.dart';
import '../domain/models.dart';

class WorkoutDetailScreen extends ConsumerWidget {
  const WorkoutDetailScreen({required this.workoutId, super.key});
  final String workoutId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appControllerProvider);
    final workout = state.workoutById(workoutId);
    if (workout == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Nie znaleziono treningu.')),
      );
    }
    final board = state.boardById(workout.boardId);
    final controller = ref.read(appControllerProvider.notifier);
    final hasUnconfiguredFingerAssignments = workout.exercises.any((exercise) {
      return exercise.allHoldIds.any((holdId) {
        final assignment = exercise.assignmentForHold(holdId);
        if (assignment == null) return true;
        if (!assignment.leftHand.enabled && !assignment.rightHand.enabled) {
          return true;
        }
        return (assignment.leftHand.enabled &&
                assignment.leftHand.fingers.isEmpty) ||
            (assignment.rightHand.enabled &&
                assignment.rightHand.fingers.isEmpty);
      });
    });

    return Scaffold(
      appBar: AppBar(
        title: const Text('Szczegóły treningu'),
        leading: IconButton(
          tooltip: 'Wróć',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/workouts');
            }
          },
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        actions: [
          if (!workout.isSystem)
            IconButton(
              onPressed: () => context.push('/workouts/${workout.id}/edit'),
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edytuj',
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
        children: [
          Text(workout.name, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 7),
          Text(
            workout.subtitle,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _InfoPill(
                icon: Icons.schedule_outlined,
                label: 'około ${workout.estimatedMinutes} min',
              ),
              _InfoPill(
                icon: Icons.fitness_center_outlined,
                label: '${workout.exerciseCount} serii/ćwiczeń',
              ),
              if (workout.serverId != null)
                _InfoPill(
                  icon: Icons.cloud_done_outlined,
                  label:
                      'Wersja ${workout.activeServerVersion ?? workout.serverVersion ?? 1}',
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (workout.level == WorkoutLevel.advanced)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Plan zaawansowany. Wymaga doświadczenia, rozgrzewki i odpowiedniego doboru obciążenia. Nie wykonuj zwisów przez ból.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (workout.level == WorkoutLevel.advanced)
            const SizedBox(height: 18),
          Text('Cel treningu', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 5),
          Text(workout.goal, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 10),
          Text(
            workout.description,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          const SectionHeader(title: 'Serie i przypisania chwytów'),
          const SizedBox(height: 12),
          ...workout.exercises.asMap().entries.map((entry) {
            final index = entry.key;
            final exercise = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${index + 1}. ${exercise.name}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        exercise.description,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          _TinyTag('${exercise.reps} powtórzeń'),
                          _TinyTag('${exercise.hangSeconds} s zwisu'),
                          _TinyTag('${exercise.restSeconds} s odpoczynku'),
                          _TinyTag(
                            '${exercise.setRestSeconds} s między seriami',
                          ),
                        ],
                      ),
                      if (exercise.holdAssignments.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Palce i ręce',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 4),
                        ...exercise.holdAssignments.map((assignment) {
                          final hold = board?.holds
                              .where((item) => item.id == assignment.holdId)
                              .firstOrNull;
                          final left = assignment.leftHand.enabled
                              ? assignment.leftHand.fingers
                                    .map(_fingerLabel)
                                    .join(', ')
                              : 'wyłączona';
                          final right = assignment.rightHand.enabled
                              ? assignment.rightHand.fingers
                                    .map(_fingerLabel)
                                    .join(', ')
                              : 'wyłączona';
                          return Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '${hold?.label ?? assignment.holdId}: lewa – $left; prawa – $right',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
          if (board == null) ...[
            const SizedBox(height: 12),
            Text(
              'Ten plan wskazuje chwytotablicę spoza obsługiwanego katalogu Beastmaker 1000/2000. Edytuj go i wybierz obsługiwaną tablicę.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ] else ...[
            const SizedBox(height: 14),
            Text(
              'Używana chwytotablica',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 9),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${board.manufacturer} · ${board.name}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    BoardMap(
                      board: board,
                      selectedHoldIds: workout.exercises
                          .expand((exercise) => exercise.allHoldIds)
                          .toSet(),
                      compact: true,
                    ),
                    Text(
                      'Podświetlone obszary pokazują chwyty używane w planie. Nieznane typy chwytów pochodzą z niezatwierdzonego szkicu katalogu.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (workout.hasVideo && workout.serverId != null) ...[
            const SizedBox(height: 18),
            WorkoutVideoPlayer(
              workoutId: workout.serverId!,
              version:
                  workout.activeServerVersion ?? workout.serverVersion ?? 1,
            ),
          ],
          if (hasUnconfiguredFingerAssignments) ...[
            const SizedBox(height: 12),
            Text(
              'Przed odtworzeniem planu skonfiguruj lewą i prawą rękę oraz palce dla każdego wybranego chwytu. Gotowy szablon skopiuj do własnych treningów i uzupełnij konfigurację.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.tertiary),
            ),
          ],
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: board == null || hasUnconfiguredFingerAssignments
                ? null
                : () async {
                    await controller.selectWorkout(workout.id);
                    if (context.mounted) {
                      context.push('/workouts/${workout.id}/run');
                    }
                  },
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('OTWÓRZ PLAN TRENINGU'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
            ),
          ),
          if (workout.isSystem) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final copied = await controller.copyWorkout(workout.id);
                if (copied != null && context.mounted) {
                  context.push('/workouts/${copied.id}/edit');
                }
              },
              icon: const Icon(Icons.content_copy_rounded),
              label: const Text('SKOPIUJ I SKONFIGURUJ'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                await controller.deleteWorkout(workout.id);
                if (context.mounted) context.pop();
              },
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('USUŃ WŁASNY TRENING'),
            ),
          ],
        ],
      ),
    );
  }
}

String _fingerLabel(ClimbingFinger finger) => switch (finger) {
  ClimbingFinger.thumb => 'kciuk',
  ClimbingFinger.indexFinger => 'wskazujący',
  ClimbingFinger.middle => 'środkowy',
  ClimbingFinger.ring => 'serdeczny',
  ClimbingFinger.little => 'mały',
};

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(30),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}

class _TinyTag extends StatelessWidget {
  const _TinyTag(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(label, style: Theme.of(context).textTheme.bodySmall),
  );
}
