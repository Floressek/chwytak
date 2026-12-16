import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/training_ui.dart';
import '../../boards/widgets/board_map.dart';
import '../../media/workout_video_player.dart';
import '../domain/models.dart';
import 'favorite_button.dart';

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

    final canStart =
        board != null &&
        !hasUnconfiguredFingerAssignments &&
        workout.exercises.isNotEmpty;
    Future<void> configure() async {
      final target = workout.isSystem
          ? await controller.copyWorkout(workout.id)
          : workout;
      if (target != null && context.mounted) {
        context.push('/workouts/${target.id}/edit');
      }
    }

    return Scaffold(
      bottomNavigationBar: ActionBar(
        child: FilledButton.icon(
          onPressed: !canStart
              ? configure
              : () async {
                  await controller.selectWorkout(workout.id);
                  if (context.mounted) {
                    context.push('/workouts/${workout.id}/run');
                  }
                },
          icon: Icon(canStart ? Icons.play_arrow_rounded : Icons.edit_outlined),
          label: Text(
            canStart
                ? 'Przejdź do treningu'
                : workout.isSystem
                ? 'Skopiuj i uzupełnij'
                : 'Uzupełnij plan',
          ),
        ),
      ),
      appBar: AppBar(
        title: const Text('Plan treningu'),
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
          FavoriteButton(workoutId: workout.id),
          if (!workout.isSystem)
            IconButton(
              onPressed: () => context.push('/workouts/${workout.id}/edit'),
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edytuj',
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: Reveal(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
          children: [
            Caption(levelLabel(workout.level.name)),
            const SizedBox(height: 8),
            Text(
              workout.name,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 6),
            Text(
              workout.subtitle,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    Metric('${workout.estimatedMinutes} min', 'Czas planu'),
                    Metric(
                      '${workout.exercises.fold(0, (n, e) => n + e.sets)}',
                      'Serie',
                    ),
                    Metric(formatClock(workout.warmupSeconds), 'Rozgrzewka'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            if (board != null) ...[
              Text(board.name, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              BoardMap(
                board: board,
                selectedHoldIds: workout.exercises
                    .expand((e) => e.allHoldIds)
                    .toSet(),
              ),
              const SizedBox(height: 16),
            ],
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
            Text(
              'Cel treningu',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 5),
            Text(workout.goal, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 10),
            Text(
              workout.description,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 24),
            const SectionHeader(title: 'Ćwiczenia'),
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
                            _TinyTag(setsLabel(exercise.sets)),
                            _TinyTag('${exercise.reps} powt.'),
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
                                [
                                  hold?.label ?? assignment.holdId,
                                  if (assignment.leftHand.enabled)
                                    'Lewa • $left',
                                  if (assignment.rightHand.enabled)
                                    'Prawa • $right',
                                ].join('\n'),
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
                'Ustaw ręce i palce dla każdego chwytu przed treningiem.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (workout.serverId != null)
              Text(
                'Wersja planu ${workout.activeServerVersion ?? workout.serverVersion ?? 1}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 16),
            if (workout.isSystem && canStart)
              OutlinedButton.icon(
                onPressed: configure,
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Edytuj własną kopię'),
              ),
            if (!workout.isSystem)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Usuń plan'),
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      title: const Text('Usunąć plan?'),
                      content: Text(
                        'Stracisz plan „${workout.name}”, wszystkie jego wersje, historię treningów i nagrania. Tej operacji nie można cofnąć.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('Anuluj'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .error,
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onError,
                          ),
                          onPressed: () => Navigator.pop(dialog, true),
                          child: const Text('Usuń plan'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !context.mounted) return;
                  await controller.deleteWorkout(workout.id);
                  if (!context.mounted) return;
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/workouts');
                  }
                },
              ),
          ],
        ),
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
