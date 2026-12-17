import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/training_ui.dart';
import '../../boards/widgets/board_map.dart';
import '../../media/workout_video_player.dart';
import '../domain/models.dart';
import '../domain/workout_engine.dart';
import 'training_signals.dart';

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
  static const _soundPreference = 'training.sound';
  late final AppDatabase _database;
  late final TrainingSignals _signals;
  bool _sound = true;
  bool _backgrounded = false;
  WorkoutSession? _session;
  Timer? _ticker;
  int _remainingSeconds = 0;
  bool _loading = true;
  bool _savingCompletion = false;
  bool _persisting = false;
  WorkoutSession? _pendingSessionSave;

  @override
  void initState() {
    super.initState();
    _database = ref.read(databaseProvider);
    _signals = ref.read(trainingSignalsProvider)..prepare();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _onTick(),
    );
    Future<void>.microtask(_loadOrStartSession);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _backgrounded = false;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _backgrounded = true;
      _pauseForBackground();
    }
  }

  Future<void> _loadOrStartSession() async {
    final workout = ref
        .read(appControllerProvider)
        .workoutById(widget.workoutId);
    if (workout == null || workout.exercises.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    _sound = await _database.getPreference(_soundPreference) != 'off';
    final last = await _database.getLastSession();
    if (!mounted) return;
    if (last == null ||
        last.templateId != workout.id ||
        (last.status != 'active' && last.status != 'completed') ||
        last.exerciseIndex < 0 ||
        last.exerciseIndex >= workout.exercises.length) {
      setState(() => _loading = false);
      return;
    }

    final now = DateTime.now().toUtc();
    var session = WorkoutEngine.reconcile(
      session: last,
      template: workout,
      now: now,
    );
    if (_backgrounded) {
      session = WorkoutEngine.pause(session, now);
    } else if (session.id == widget.resumeSessionId && session.isPaused) {
      session = WorkoutEngine.resume(session, now);
    }
    _loading = false;
    _updateTimer(session, WorkoutEngine.remainingSeconds(session, now));
    if (session != last) await _persist(session);
  }

  void _updateTimer(
    WorkoutSession session,
    int remaining, {
    bool entering = false,
    bool signal = false,
  }) {
    setState(() {
      _session = session;
      _remainingSeconds = remaining;
    });
    _signals.keepAwake(
      !session.isPaused && session.phase != WorkoutPhase.completed,
    );
    if (_sound && signal && !session.isPaused) {
      final cue = trainingCue(session.phase, remaining, entering: entering);
      if (cue != null) _signals.play(cue);
    }
  }

  Future<void> _extendRest() async {
    final current = _session;
    if (current == null) return;
    final now = DateTime.now().toUtc();
    final updated = WorkoutEngine.extendRest(current, now);
    if (current == updated) return;
    _updateTimer(updated, WorkoutEngine.remainingSeconds(updated, now));
    await _persist(updated);
  }

  Widget _soundButton() => IconButton(
    tooltip: _sound ? 'Wycisz sygnały' : 'Włącz sygnały',
    icon: Icon(_sound ? Icons.volume_up_rounded : Icons.volume_off_rounded),
    onPressed: () async {
      setState(() => _sound = !_sound);
      try {
        await _database.setPreference(_soundPreference, _sound ? 'on' : 'off');
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Ustawienie dźwięku obowiązuje tylko w tej sesji.'),
            ),
          );
        }
      }
    },
  );

  Future<void> _startWorkout() async {
    final workout = ref
        .read(appControllerProvider)
        .workoutById(widget.workoutId);
    if (workout == null || workout.exercises.isEmpty || _session != null) {
      return;
    }
    final now = DateTime.now().toUtc();
    final initial = WorkoutEngine.start(
      sessionId: const Uuid().v4(),
      template: workout,
      now: now,
    );
    final session = WorkoutEngine.reconcile(
      session: initial,
      template: workout,
      now: now,
    );
    if (!mounted) return;
    _updateTimer(
      session,
      WorkoutEngine.remainingSeconds(session, now),
      entering: true,
      signal: true,
    );
    await _persist(session);
  }

  void _onTick() {
    final workout = ref
        .read(appControllerProvider)
        .workoutById(widget.workoutId);
    final current = _session;
    if (workout == null ||
        current == null ||
        current.isPaused ||
        current.phase == WorkoutPhase.completed) {
      return;
    }

    final now = DateTime.now().toUtc();
    final reconciled = WorkoutEngine.reconcile(
      session: current,
      template: workout,
      now: now,
    );
    final changed = _sessionChanged(current, reconciled);
    final remaining = WorkoutEngine.remainingSeconds(reconciled, now);
    if (changed || remaining != _remainingSeconds) {
      _updateTimer(reconciled, remaining, entering: changed, signal: true);
    }
    if (changed) {
      if (reconciled.phase == WorkoutPhase.completed) {
        unawaited(HapticFeedback.heavyImpact());
      } else {
        unawaited(HapticFeedback.mediumImpact());
      }
      unawaited(_persist(reconciled));
    }
  }

  bool _sessionChanged(WorkoutSession a, WorkoutSession b) =>
      a.phase != b.phase ||
      a.exerciseIndex != b.exerciseIndex ||
      a.setNumber != b.setNumber ||
      a.repNumber != b.repNumber ||
      a.status != b.status;

  Future<void> _persist(WorkoutSession session) async {
    // Coalesce overlapping writes, but always persist the newest snapshot. This
    // matters when the app is backgrounded while a phase transition is saving.
    _pendingSessionSave = session;
    if (_persisting) return;
    _persisting = true;
    try {
      while (_pendingSessionSave != null) {
        final snapshot = _pendingSessionSave!;
        _pendingSessionSave = null;
        await _database.saveSession(snapshot);
        if (mounted) ref.invalidate(lastSessionProvider);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Nie udało się zapisać postępu treningu: $error'),
          ),
        );
      }
    } finally {
      _persisting = false;
    }
    if (_pendingSessionSave != null) {
      unawaited(_persist(_pendingSessionSave!));
    }
  }

  Future<void> _pauseForBackground() async {
    final current = _session;
    if (current == null ||
        current.isPaused ||
        current.phase == WorkoutPhase.completed) {
      return;
    }
    final paused = WorkoutEngine.pause(current, DateTime.now().toUtc());
    if (!mounted) return;
    _updateTimer(paused, paused.pausedRemainingSeconds!);
    await _persist(paused);
  }

  Future<void> _togglePause() async {
    final current = _session;
    final workout = ref
        .read(appControllerProvider)
        .workoutById(widget.workoutId);
    if (current == null ||
        workout == null ||
        current.phase == WorkoutPhase.completed) {
      return;
    }
    final now = DateTime.now().toUtc();
    final updated = current.isPaused
        ? WorkoutEngine.resume(current, now)
        : WorkoutEngine.pause(current, now);
    _updateTimer(updated, WorkoutEngine.remainingSeconds(updated, now));
    await _persist(updated);
  }

  Future<void> _skipPhase() async {
    final current = _session;
    final workout = ref
        .read(appControllerProvider)
        .workoutById(widget.workoutId);
    if (current == null ||
        workout == null ||
        current.phase == WorkoutPhase.completed) {
      return;
    }
    final now = DateTime.now().toUtc();
    var base = current;
    if (base.isPaused) base = WorkoutEngine.resume(base, now);
    final updated = WorkoutEngine.skipCurrentPhase(
      session: base,
      template: workout,
      now: now,
    );
    _updateTimer(
      updated,
      WorkoutEngine.remainingSeconds(updated, now),
      entering: true,
      signal: true,
    );
    await _persist(updated);
  }

  Future<void> _confirmComplete() async {
    final current = _session;
    if (current == null ||
        current.phase != WorkoutPhase.completed ||
        _savingCompletion) {
      return;
    }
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

    setState(() => _savingCompletion = true);
    try {
      await ref
          .read(appControllerProvider.notifier)
          .completeWorkout(widget.workoutId, executionId: current.id);
      final recorded = current.copyWith(
        updatedAt: DateTime.now().toUtc(),
        status: 'recorded',
      );
      await _database.saveSession(recorded);
      if (mounted) ref.invalidate(lastSessionProvider);
      if (mounted) context.go('/progress');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się zapisać treningu: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingCompletion = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    final current = _session;
    if (current != null &&
        !current.isPaused &&
        current.phase != WorkoutPhase.completed) {
      final paused = WorkoutEngine.pause(current, DateTime.now().toUtc());
      unawaited(_persist(paused));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(trainingSignalsProvider);
    final state = ref.watch(appControllerProvider);
    final workout = state.workoutById(widget.workoutId);
    if (_loading) {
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
    final session = _session;
    final board = state.boardById(workout.boardId);
    if (session == null) {
      final firstExercise = workout.exercises.first;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Przygotowanie'),
          actions: [_soundButton()],
        ),
        bottomNavigationBar: ActionBar(
          child: FilledButton.icon(
            onPressed: _startWorkout,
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
    final phaseTitle = phaseLabel(session.phase.name);
    final timerText = formatClock(_remainingSeconds);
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
        : (1 - (_remainingSeconds / phaseDuration)).clamp(0.0, 1.0).toDouble();
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final finalSeconds =
        !session.isPaused && _remainingSeconds <= 3 && _remainingSeconds > 0;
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
        : '${phaseLabel(next.phase.name)} • ${WorkoutEngine.remainingSeconds(next, next.updatedAt)} s';
    final pauseButton = FilledButton.icon(
      onPressed: _togglePause,
      icon: Icon(
        session.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
      ),
      label: Text(session.isPaused ? 'Wznów' : 'Pauza'),
    );
    final skipButton = OutlinedButton.icon(
      onPressed: _skipPhase,
      icon: const Icon(Icons.skip_next_rounded),
      label: const Text('Pomiń etap'),
    );
    final extraRest = TextButton.icon(
      onPressed: _extendRest,
      icon: const Icon(Icons.more_time_rounded),
      label: const Text('+15 s przerwy'),
    );
    final landscape =
        !isDone && MediaQuery.orientationOf(context) == Orientation.landscape;
    final clock = TweenAnimationBuilder<double>(
      key: ValueKey(finalSeconds ? _remainingSeconds : 0),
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
            color: active ? AppTheme.ink : AppTheme.accent,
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
          color: active ? AppTheme.accent : const Color(0xFF202527),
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
                    color: active ? AppTheme.ink : Colors.white,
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
                color: active ? AppTheme.ink : AppTheme.accent,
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
                  color: active ? AppTheme.ink : Colors.white,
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
                        Metric('${workout.exerciseCount}', 'Ćwiczenia'),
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
                  : assignment.leftHand.fingers.map(_fingerLabel).join(', ');
              final right = assignment == null || !assignment.rightHand.enabled
                  ? 'wyłączona'
                  : assignment.rightHand.fingers.map(_fingerLabel).join(', ');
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
            version: workout.serverVersion ?? workout.activeServerVersion ?? 1,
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
        if (didPop) unawaited(_pauseForBackground());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            landscape ? exercise.name : workout.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (!isDone) _soundButton(),
            IconButton(
              tooltip: 'Szczegóły planu',
              onPressed: () async {
                final router = GoRouter.of(context);
                await _pauseForBackground();
                if (!mounted) return;
                router.push('/workouts/${workout.id}');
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
                        onPressed: _savingCompletion ? null : _confirmComplete,
                        icon: const Icon(Icons.check_circle_outline_rounded),
                        label: Text(
                          _savingCompletion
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

String _fingerLabel(ClimbingFinger finger) => switch (finger) {
  ClimbingFinger.thumb => 'kciuk',
  ClimbingFinger.indexFinger => 'wskazujący',
  ClimbingFinger.middle => 'środkowy',
  ClimbingFinger.ring => 'serdeczny',
  ClimbingFinger.little => 'mały',
};
