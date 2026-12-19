import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/app_assets.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/sync/sync_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/training_ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/presentation/account_avatar.dart';
import '../../boards/application/boards_providers.dart';
import '../../boards/domain/board.dart';
import '../../boards/domain/board_repository.dart';
import '../../boards/widgets/board_map.dart';
import '../../history/application/history_providers.dart';
import '../../history/presentation/training_week.dart';
import '../../sync/application/sync_controller.dart';
import '../../workouts/application/workouts_providers.dart';
import '../../workouts/domain/workout.dart';
import '../../workouts/domain/workout_repository.dart';
import '../../workouts/domain/workout_rules.dart';
import '../../workouts/domain/workout_session.dart';
import '../../workouts/presentation/workout_labels.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boards = ref.watch(boardsProvider).value ?? const [];
    final plans = ref.watch(workoutsProvider).value ?? const [];
    final signedIn = ref.watch(authControllerProvider);
    final refreshing = ref.watch(syncControllerProvider);
    final conflicts = ref.watch(syncStatusProvider).value?.conflicts ?? 0;
    final today = DateTime.now();
    final selected = boards.byId(ref.watch(selectedBoardIdProvider));
    final last = ref.watch(lastWorkoutProvider);
    final session = ref.watch(lastSessionProvider).value;
    final interrupted = session == null ? null : plans.byId(session.templateId);
    final canResume =
        interrupted != null && canResumeSession(session!, interrupted);
    final plan = canResume
        ? interrupted
        : last ?? plans.where((w) => w.boardId == selected?.id).firstOrNull;
    final theme = Theme.of(context);
    final profile = ref.watch(accountProfileProvider);
    final status = signedIn ? profile?.label ?? 'Konto Google' : 'Tryb lokalny';

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    AppAssets.brandMark,
                    width: 44,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'CHWYTAK',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      letterSpacing: .6,
                    ),
                  ),
                ),
                if (signedIn)
                  IconButton(
                    tooltip: 'Odśwież plany i tablice',
                    onPressed: refreshing
                        ? null
                        : () async {
                            try {
                              await ref
                                  .read(syncControllerProvider.notifier)
                                  .synchronize();
                            } catch (_) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Nie udało się odświeżyć wszystkich danych. Spróbuj ponownie.',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                    icon: refreshing
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                IconButton(
                  tooltip: '$status • Profil',
                  onPressed: () => context.go(AppRoutes.profile),
                  icon: profile != null
                      ? AccountAvatar(profile: profile, radius: 14)
                      : Icon(
                          signedIn
                              ? Icons.person_rounded
                              : Icons.account_circle_outlined,
                          size: 28,
                        ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              DateFormat('EEEE, d MMMM', 'pl_PL').format(today),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text('Twój trening', style: theme.textTheme.headlineLarge),
            const SizedBox(height: 18),
            if (plan != null) ...[
              Reveal(
                child: _PlanCard(
                  plan: plan,
                  board: boards.byId(plan.boardId),
                  last: last != null,
                  session: canResume ? session : null,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => context.go(AppRoutes.workouts),
                    icon: const Icon(Icons.view_list_outlined),
                    label: const Text('Wszystkie plany'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => context.push(AppRoutes.newWorkout),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Nowy plan'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Reveal(
              delay: const Duration(milliseconds: 65),
              child: TrainingWeek(
                executions: ref.watch(historyProvider).value ?? const [],
                today: today,
                onTap: () => context.go(AppRoutes.progress),
              ),
            ),
            if (conflicts > 0)
              ListTile(
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: theme.colorScheme.error,
                ),
                title: Text('Konflikty synchronizacji ($conflicts)'),
                subtitle: const Text('Wybierz wersję planu w profilu.'),
                onTap: () => context.go(AppRoutes.profile),
              ),
            const SizedBox(height: 12),
            SectionHeader(
              title: 'Moja tablica',
              actionLabel: 'Zmień',
              onAction: () => context.go(AppRoutes.boards),
            ),
            if (selected != null)
              Reveal(
                delay: const Duration(milliseconds: 120),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => context.push(AppRoutes.board(selected.id)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 112,
                            child: BoardMap(board: selected),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              selected.name,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.board,
    required this.last,
    required this.session,
  });
  final WorkoutTemplate plan;
  final BoardDefinition? board;
  final bool last;
  final WorkoutSession? session;

  @override
  Widget build(BuildContext context) {
    final sets = plan.exercises.fold(0, (sum, e) => sum + e.sets);
    void open() {
      if (session != null) {
        context.push(AppRoutes.runWorkout(plan.id), extra: session!.id);
      } else {
        context.push(AppRoutes.workout(plan.id));
      }
    }

    return Material(
      color: AppColors.darkPanel,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: CustomPaint(
          painter: const _Contours(),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Caption(
                  session != null
                      ? 'Przerwany trening'
                      : last
                      ? 'Ostatni plan'
                      : 'Na Twoją tablicę',
                  color: AppColors.accent,
                ),
                const SizedBox(height: 10),
                Text(
                  plan.name,
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(color: Colors.white, fontSize: 30),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (board != null) board!.name,
                    levelLabel(plan.level),
                  ].join('  ·  '),
                  style: const TextStyle(color: AppColors.onDarkPanelMuted),
                ),
                const SizedBox(height: 18),
                if (session case final current?)
                  Text(
                    [
                      phaseLabel(current.phase),
                      if (current.phase != WorkoutPhase.warmup)
                        'Seria ${current.displaySetNumber}',
                      if (current.isPaused)
                        formatClock(current.pausedRemainingSeconds ?? 0),
                    ].join('  ·  '),
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: AppColors.accent),
                  )
                else
                  Wrap(
                    spacing: 18,
                    runSpacing: 6,
                    children: [
                      _Fact(
                        Icons.timer_outlined,
                        '${plan.estimatedMinutes} min',
                      ),
                      _Fact(Icons.layers_outlined, setsLabel(sets)),
                      _Fact(
                        Icons.repeat_rounded,
                        '${plan.exercises.fold(0, (sum, e) => sum + e.sets * e.reps)} powt.',
                      ),
                    ],
                  ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: open,
                  label: Text(
                    session != null ? 'Wznów trening' : 'Zobacz plan',
                  ),
                  icon: const Icon(Icons.arrow_forward_rounded),
                  iconAlignment: IconAlignment.end,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.value);
  final IconData icon;
  final String value;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 18, color: AppColors.accent),
      const SizedBox(width: 5),
      Text(
        value,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
    ],
  );
}

/// Elevation contours stay on the trailing edge behind the plan title.
class _Contours extends CustomPainter {
  const _Contours();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width, 0);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (var i = 0; i < 20; i++) {
      final d = i * 9.0;
      line.color = AppColors.accent.withValues(alpha: .28 - i * .013);
      canvas.drawPath(
        Path()
          ..moveTo(-42 - d, -10)
          ..cubicTo(-52 - d, 50, -5 - d, 21, -25 - d, 75)
          ..cubicTo(-40 - d, 126, 30 - d, 110, 44 - d * .45, 150 + d * .35)
          ..quadraticBezierTo(36 - d * .5, 205 + d * .2, 64, 200 + d * .45),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_Contours oldDelegate) => false;
}
