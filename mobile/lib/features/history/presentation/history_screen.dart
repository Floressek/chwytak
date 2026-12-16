import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appControllerProvider);
    final history = state.history;
    final synced = history.where((execution) => execution.isSynced).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Postępy')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Text(
            'Historia potwierdzonych wykonań treningów. Aplikacja zapisuje datę, wersję planu i status synchronizacji — nie rejestruje czasu trwania ani postępu serii.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _MetricCard(
                  value: '${history.length}',
                  label: 'Wykonane treningi',
                  icon: Icons.check_circle_outline_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MetricCard(
                  value: '$synced',
                  label: 'Zsynchronizowane',
                  icon: Icons.cloud_done_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _MetricCard(
            value: '${history.length - synced}',
            label: 'Oczekujące na synchronizację',
            icon: Icons.sync_rounded,
            wide: true,
          ),
          const SizedBox(height: 26),
          Text(
            'Historia treningów',
            style: Theme.of(context).textTheme.titleLarge,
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
                      'Brak zapisanych wykonań',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Po ręcznym potwierdzeniu ukończenia planu pojawi się tutaj wpis historii.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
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
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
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

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.value,
    required this.label,
    required this.icon,
    this.wide = false,
  });
  final String value;
  final String label;
  final IconData icon;
  final bool wide;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(icon, size: 22, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: Theme.of(context).textTheme.titleLarge),
                Text(label, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
