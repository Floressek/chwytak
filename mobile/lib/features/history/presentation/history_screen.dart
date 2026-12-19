import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/routing/app_routes.dart';
import 'training_week.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appControllerProvider);
    final history = state.history;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Historia')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          TrainingWeek(executions: history, today: DateTime.now()),
          const SizedBox(height: 24),
          Text(
            'Wszystkie treningi (${history.length})',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (history.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(25),
                child: Column(
                  children: [
                    const Icon(Icons.event_note_rounded, size: 34),
                    const SizedBox(height: 10),
                    Text(
                      'Jeszcze bez treningów',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Po ostatniej serii wybierz „Zapisz w historii”. Tu zobaczysz swoje treningi.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => context.go(AppRoutes.workouts),
                      child: const Text('Wybierz plan'),
                    ),
                  ],
                ),
              ),
            )
          else
            ...history.map((execution) {
              final workout = state.workoutById(execution.workoutLocalId);
              final date = DateFormat(
                'd MMM yyyy · HH:mm',
                'pl_PL',
              ).format(execution.performedAt.toLocal());
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 7,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .primaryContainer,
                      child: Icon(
                        Icons.check_rounded,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                    ),
                    onTap: workout == null
                        ? null
                        : () => context.push(AppRoutes.workout(workout.id)),
                    title: Text(workout?.name ?? 'Trening usunięty'),
                    subtitle: Text(
                      '$date\nWersja planu ${execution.workoutVersion} · ${execution.isSynced ? 'Zsynchronizowano' : 'Tylko lokalnie'}',
                    ),
                    trailing: Icon(
                      execution.isSynced
                          ? Icons.cloud_done_outlined
                          : Icons.cloud_upload_outlined,
                      color: execution.isSynced
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    isThreeLine: true,
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
