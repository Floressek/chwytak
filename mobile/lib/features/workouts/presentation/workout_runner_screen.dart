import 'dart:async';
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/user_message.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/training_ui.dart';
import '../../boards/application/boards_providers.dart';
import '../../boards/domain/board_repository.dart';
import '../../boards/widgets/board_map.dart';
import '../../media/presentation/workout_video_player.dart';
import '../application/runner_controller.dart';
import '../application/workouts_providers.dart';
import '../domain/workout_engine.dart';
import '../domain/workout_repository.dart';
import '../domain/workout_session.dart';
import 'workout_labels.dart';

/// Interactive workout runner. The countdown is driven by absolute phase
/// deadlines and every state transition is cached locally for offline resume.
class WorkoutRunnerScreen extends ConsumerStatefulWidget {
  const WorkoutRunnerScreen({
    required this.workoutId,
    this.resumeSessionId,
    super.key,
  });
  final String workoutId;
  final String? resumeSessionId;

  @override
  ConsumerState<WorkoutRunnerScreen> createState() =>
      _WorkoutRunnerScreenState();
}

class _WorkoutRunnerScreenState extends ConsumerState<WorkoutRunnerScreen>
    with WidgetsBindingObserver {
  late final RunnerKey _key = (
    workoutId: widget.workoutId,
    resumeSessionId: widget.resumeSessionId,
  );
  Timer? _ticker;

  RunnerController get _runner =>
      ref.read(runnerControllerProvider(_key).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _runner.tick(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _runner.foregrounded();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_runner.backgrounded());
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _soundButton(bool sound) => IconButton(
    tooltip: sound ? 'Wycisz sygnały' : 'Włącz sygnały',
    icon: Icon(sound ? Icons.volume_up_rounded : Icons.volume_off_rounded),
    onPressed: () async {
      try {
        await _runner.toggleSound();
      } catch (_) {
        _showMessage('Ustawienie dźwięku obowiązuje tylko w tej sesji.');
      }
    },
  );

  Future<void> _confirmComplete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Zapisać trening w historii?'),
        content: const Text(
          'Wynik zapisze się na tym urządzeniu. Synchronizacja wymaga zalogowania i połączenia z internetem.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Jeszcze nie'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Zapisz w historii'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _runner.record();
      if (mounted) context.go(AppRoutes.progress);
    } catch (error) {
      _showMessage('Nie udało się zapisać treningu. ${userMessage(error)}');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runner = ref.watch(runnerControllerProvider(_key));
    ref.listen(
      runnerControllerProvider(_key).select((state) => state.saveError),
      (_, error) {
        if (error != null) {
          _showMessage(
            'Nie udało się zapisać postępu treningu. ${userMessage(error)}',
          );
        }
      },
    );
    final workout = (ref.watch(workoutsProvider).value ?? const []).byId(
      widget.workoutId,
    );
    if (runner.loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (workout == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
          child: Text('Nie znaleziono lokalnego planu treningowego.'),
        ),
      );
    }
    if (workout.exercises.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Plan nie zawiera ćwiczeń.')),
      );
    }
    final session = runner.session;
    final board = (ref.watch(boardsProvider).value ?? const []).byId(
      workout.boardId,
    );
    if (session == null) {
      final firstExercise = workout.exercises.first;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Przygotowanie'),
          actions: [_soundButton(runner.sound)],
        ),
        bottomNavigationBar: ActionBar(
          child: FilledButton.icon(
            onPressed: _runner.start,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Rozpocznij trening'),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
          children: [
            Caption(board?.name ?? 'Trening'),
            const SizedBox(height: 8),
            Text(
              workout.name,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 20),
            if (workout.warmupSeconds > 0) ...[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Rozgrzewka'),
                  trailing: Text(
                    formatClock(workout.warmupSeconds),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              const SizedBox(height: 20),
            ],
            const Caption('Pierwsze ćwiczenie'),
            const SizedBox(height: 6),
            Text(
              firstExercise.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (board != null)
              BoardMap(
                board: board,
                selectedHoldIds: firstExercise.holdsForSet(1).toSet(),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 24,
              runSpacing: 10,
              children: [
                Metric(
                  '${firstExercise.sets} × ${firstExercise.reps}',
                  'Serie × powt.',
                ),
                Metric('${firstExercise.hangSeconds} s', 'Zwis'),
                Metric('${firstExercise.restSeconds} s', 'Przerwa'),
              ],
            ),
            const SizedBox(height: 16),
            Text(firstExercise.description),
            const SizedBox(height: 20),
            Text(
              workout.warmupSeconds > 0
                  ? 'Po rozgrzewce timer automatycznie rozpocznie pierwszy zwis.'
                  : 'Timer rozpocznie pierwszy zwis od razu.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    final index = session.exerciseIndex
        .clamp(0, workout.exercises.length - 1)
        .toInt();
    final isDone = session.phase == WorkoutPhase.completed;
    final isWarmup = session.phase == WorkoutPhase.warmup;
    final isRepRest = session.phase == WorkoutPhase.repRest;
    final isSetRest = session.phase == WorkoutPhase.setRest;
    final isExerciseRest = session.phase == WorkoutPhase.exerciseRest;
    final displayIndex = isExerciseRest && index < workout.exercises.length - 1
        ? index + 1
        : index;
    final exercise = workout.exercises[displayIndex];
    final displaySetNumber = session.displaySetNumber;
    final displayRepNumber = isExerciseRest || isSetRest
        ? 1
        : (isRepRest ? session.repNumber + 1 : session.repNumber);
    final phaseTitle = phaseLabel(session.phase);
    final remainingSeconds = runner.remainingSeconds;
    final timerText = formatClock(remainingSeconds);
    final selectedHolds = exercise.holdsForSet(displaySetNumber).toSet();
    final plannedDuration = switch (session.phase) {
      WorkoutPhase.warmup => workout.warmupSeconds,
      WorkoutPhase.hang => exercise.hangSeconds,
      WorkoutPhase.repRest => workout.exercises[index].restSeconds,
      WorkoutPhase.setRest => workout.exercises[index].setRestSeconds,
      WorkoutPhase.exerciseRest => workout.exercises[index].setRestSeconds,
      WorkoutPhase.completed => 0,
    };
    // Keep progress moving even when extra rest exceeds the original duration.
    final phaseDuration = session.phase.isRest
        ? max(
            plannedDuration,
            WorkoutEngine.remainingSeconds(session, session.updatedAt),
          )
        : plannedDuration;
    final progress = phaseDuration <= 0
        ? 1.0
        : (1 - (remainingSeconds / phaseDuration)).clamp(0.0, 1.0).toDouble();
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final finalSeconds =
        !session.isPaused && remainingSeconds <= 3 && remainingSeconds > 0;
    final active = session.phase == WorkoutPhase.hang && !session.isPaused;
    final next = isDone
        ? null
        : WorkoutEngine.skipCurrentPhase(
            session: session,
            template: workout,
            now: session.updatedAt,
          );
    final nextLabel = next == null
        ? ''
        : next.phase == WorkoutPhase.completed
        ? 'Koniec treningu'
        : '${phaseLabel(next.phase)} • ${WorkoutEngine.remainingSeconds(next, next.updatedAt)} s';
    final pauseButton = FilledButton.icon(
      onPressed: _runner.togglePause,
      icon: Icon(
        session.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
      ),
      label: Text(session.isPaused ? 'Wznów' : 'Pauza'),
    );
    final skipButton = OutlinedButton.icon(
      onPressed: _runner.skipPhase,
      icon: const Icon(Icons.skip_next_rounded),
      label: const Text('Pomiń etap'),
    );
    final extraRest = TextButton.icon(
      onPressed: _runner.extendRest,
      icon: const Icon(Icons.more_time_rounded),
      label: const Text('+15 s przerwy'),
    );
    final landscape =
        !isDone && MediaQuery.orientationOf(context) == Orientation.landscape;
    final clock = TweenAnimationBuilder<double>(
      key: ValueKey(finalSeconds ? remainingSeconds : 0),
      tween: Tween(begin: finalSeconds && !reduceMotion ? 1.045 : 1.0, end: 1),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 270),
      curve: Curves.easeOutCubic,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: FittedBox(
        fit: landscape ? BoxFit.contain : BoxFit.scaleDown,
        child: Text(
          timerText,
          style: TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 116,
            height: landscape ? 1.05 : null,
            letterSpacing: -4,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: active ? AppColors.ink : AppColors.accent,
          ),
        ),
      ),
    );
    final timer = TweenAnimationBuilder<double>(
      key: ValueKey((session.phase, session.isPaused)),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      tween: Tween(begin: reduceMotion ? 1.0 : .97, end: 1),
      builder: (context, value, child) =>
          Transform.scale(scale: value, child: child),
      child: Container(
        padding: EdgeInsets.all(landscape ? 14 : 20),
        decoration: BoxDecoration(
          color: active ? AppColors.accent : AppColors.darkPanel,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  session.isPaused ? 'Pauza • $phaseTitle' : phaseTitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: active ? AppColors.ink : Colors.white,
                  ),
                ),
              ),
            ),
            if (landscape) Expanded(child: clock) else clock,
            TweenAnimationBuilder<double>(
              // Reset on a new phase instead of animating backwards across the whole bar.
              key: ValueKey((
                session.phase,
                index,
                session.setNumber,
                session.repNumber,
              )),
              tween: Tween(end: progress),
              duration: reduceMotion || session.isPaused
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 9,
                borderRadius: BorderRadius.circular(8),
                color: active ? AppColors.ink : AppColors.accent,
                backgroundColor: active ? Colors.black26 : Colors.white24,
              ),
            ),
            SizedBox(height: landscape ? 8 : 14),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Dalej • $nextLabel',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: active ? AppColors.ink : Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    Widget landscapeBody() => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Row(
          children: [
            Expanded(flex: 2, child: timer),
            const SizedBox(width: 16),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Seria $displaySetNumber/${exercise.sets}  ·  Powt. $displayRepNumber/${exercise.reps}',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    pauseButton,
                    if (session.phase.isRest)
                      extraRest
                    else
                      const SizedBox(height: 10),
                    skipButton,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    Widget portraitBody() => ListView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
      children: [
        if (isDone) ...[
          const SizedBox(height: 28),
          TweenAnimationBuilder<double>(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 500),
            tween: Tween(begin: reduceMotion ? 1.0 : 0.0, end: 1),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Icon(
              Icons.check_circle_rounded,
              size: 88,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Trening ukończony',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: 24),
          Reveal(
            delay: const Duration(milliseconds: 100),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Caption('Podsumowanie planu'),
                    const SizedBox(height: 10),
                    Text(workout.name, style: theme.textTheme.titleLarge),
                    if (board != null)
                      Text(board.name, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 24,
                      runSpacing: 10,
                      children: [
                        Metric('${workout.exercises.length}', 'Ćwiczenia'),
                        Metric(
                          '${workout.exercises.fold(0, (n, e) => n + e.sets)}',
                          'Serie',
                        ),
                        Metric(
                          '${workout.exercises.fold(0, (n, e) => n + e.sets * e.reps)}',
                          'Powtórzenia',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Zapisz trening, aby zobaczyć go w historii.',
            textAlign: TextAlign.center,
          ),
        ] else ...[
          timer,
          if (session.phase.isRest) extraRest,
          const SizedBox(height: 20),
          Caption(
            '${isExerciseRest || isWarmup ? 'Następne ćwiczenie' : 'Ćwiczenie'} ${displayIndex + 1}/${workout.exercises.length}',
          ),
          const SizedBox(height: 6),
          Text(exercise.name, style: theme.textTheme.titleLarge),
          const SizedBox(height: 14),
          Wrap(
            spacing: 24,
            runSpacing: 10,
            children: [
              Metric('$displaySetNumber/${exercise.sets}', 'Seria'),
              Metric('$displayRepNumber/${exercise.reps}', 'Powtórzenie'),
              Metric('${exercise.hangSeconds} s', 'Zwis'),
            ],
          ),
          const SizedBox(height: 16),
          if (board != null) ...[
            Text(
              'Ustawienie chwytów',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            BoardMap(board: board, selectedHoldIds: selectedHolds),
            const SizedBox(height: 8),
            ...selectedHolds.map((holdId) {
              final hold = board.holds
                  .where((item) => item.id == holdId)
                  .firstOrNull;
              final assignment = exercise.assignmentForHold(holdId);
              final left = assignment == null || !assignment.leftHand.enabled
                  ? 'wyłączona'
                  : assignment.leftHand.fingers.map(fingerLabel).join(', ');
              final right = assignment == null || !assignment.rightHand.enabled
                  ? 'wyłączona'
                  : assignment.rightHand.fingers.map(fingerLabel).join(', ');
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.back_hand_outlined),
                title: Text(hold?.label ?? holdId),
                subtitle: Text(
                  [
                    if (assignment?.leftHand.enabled ?? false) 'Lewa • $left',
                    if (assignment?.rightHand.enabled ?? false)
                      'Prawa • $right',
                  ].join('\n'),
                ),
              );
            }),
          ],
          Text(exercise.description, style: theme.textTheme.bodyMedium),
        ],
        if (workout.hasVideo && workout.serverId != null) ...[
          const SizedBox(height: 18),
          WorkoutVideoPlayer(
            workoutId: workout.serverId!,
            version: workout.executionVersion,
          ),
        ],
        if (!isDone) ...[
          const SizedBox(height: 16),
          Text(
            'Postęp zapisuje się na tym urządzeniu.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_runner.pause());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            landscape ? exercise.name : workout.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (!isDone) _soundButton(runner.sound),
            IconButton(
              tooltip: 'Szczegóły planu',
              onPressed: () async {
                final router = GoRouter.of(context);
                await _runner.pause();
                if (!mounted) return;
                router.push(AppRoutes.workout(workout.id));
              },
              icon: const Icon(Icons.info_outline_rounded),
            ),
          ],
        ),
        bottomNavigationBar: landscape
            ? null
            : ActionBar(
                child: isDone
                    ? FilledButton.icon(
                        onPressed: runner.recording ? null : _confirmComplete,
                        icon: const Icon(Icons.check_circle_outline_rounded),
                        label: Text(
                          runner.recording
                              ? 'Zapisywanie…'
                              : 'Zapisz w historii',
                        ),
                      )
                    : Row(
                        children: [
                          Expanded(child: pauseButton),
                          const SizedBox(width: 10),
                          Expanded(child: skipButton),
                        ],
                      ),
              ),
        body: landscape ? landscapeBody() : portraitBody(),
      ),
    );
  }
}
