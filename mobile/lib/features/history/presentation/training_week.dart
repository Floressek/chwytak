import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/formatters.dart';
import '../../workouts/domain/models.dart';

/// Groups completed sessions by local calendar day, starting on Monday.
class TrainingWeek extends StatelessWidget {
  const TrainingWeek({
    required this.executions,
    required this.today,
    this.onTap,
    super.key,
  });
  final List<WorkoutExecution> executions;
  final DateTime today;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final days = List.generate(
      7,
      (i) =>
          DateTime(today.year, today.month, today.day - today.weekday + 1 + i),
    );
    final dateFormat = DateFormat('EEEE, d MMMM', 'pl_PL');
    final counts = <DateTime, int>{};
    for (final execution in executions) {
      final day = DateUtils.dateOnly(execution.performedAt.toLocal());
      if (day.isBefore(days.first) || day.isAfter(days.last)) continue;
      counts[day] = (counts[day] ?? 0) + 1;
    }
    final total = counts.values.fold(0, (a, b) => a + b);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Ten tydzień',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Flexible(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Flexible(
                          child: Text(
                            countLabel(
                              total,
                              'trening',
                              'treningi',
                              'treningów',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        if (onTap != null)
                          const Icon(Icons.chevron_right_rounded, size: 20),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final day in days)
                    Expanded(
                      child: Semantics(
                        label:
                            '${dateFormat.format(day)}, ${countLabel(counts[day] ?? 0, 'trening', 'treningi', 'treningów')}',
                        excludeSemantics: true,
                        child: Column(
                          children: [
                            Text(
                              const [
                                'Pn',
                                'Wt',
                                'Śr',
                                'Cz',
                                'Pt',
                                'So',
                                'Nd',
                              ][day.weekday - 1],
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 6),
                            Container(
                              constraints: const BoxConstraints(maxWidth: 36),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: counts.containsKey(day)
                                    ? colors.primaryContainer
                                    : null,
                                border: DateUtils.isSameDay(day, today)
                                    ? Border.all(
                                        color: colors.primary,
                                        width: 2,
                                      )
                                    : null,
                              ),
                              child: AspectRatio(
                                aspectRatio: 1,
                                child: Center(
                                  child: counts.containsKey(day)
                                      ? Icon(
                                          Icons.check_rounded,
                                          color: colors.onPrimaryContainer,
                                          size: 20,
                                        )
                                      : FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            '${day.day}',
                                            style: theme.textTheme.labelLarge,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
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
