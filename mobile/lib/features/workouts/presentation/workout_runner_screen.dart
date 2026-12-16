import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../app/providers.dart';
import '../../boards/widgets/board_map.dart';
import '../../media/workout_video_player.dart';
import '../domain/models.dart';
import '../domain/workout_engine.dart';

/// Interactive workout runner. The countdown is driven by absolute phase
/// deadlines and every state transition is cached locally for offline resume.
class WorkoutRunnerScreen extends ConsumerStatefulWidget {
  const WorkoutRunnerScreen({required this.workoutId, super.key});
  final String workoutId;

  @override
  ConsumerState<WorkoutRunnerScreen> createState() =>
      _WorkoutRunnerScreenState();
}

class _WorkoutRunnerScreenState extends ConsumerState<WorkoutRunnerScreen>
    with WidgetsBindingObserver {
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
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _onTick(),
    );
    Future<void>.microtask(_loadOrStartSession);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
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

    final database = ref.read(databaseProvider);
    final last = await database.getLastSession();
    WorkoutSession session;
    if (last == null ||
        last.templateId != workout.id ||
        (last.status != 'active' && last.status != 'completed') ||
        last.exerciseIndex < 0 ||
        last.exerciseIndex >= workout.exercises.length) {
      if (mounted) {
        setState(() {
          _session = null;
          _remainingSeconds = 0;
          _loading = false;
        });
      }
      return;
    }

    session = last.isPaused || last.phase == WorkoutPhase.completed
        ? last
        : WorkoutEngine.reconcile(
            session: last,
            template: workout,
            now: DateTime.now().toUtc(),
          );
    await database.saveSession(session);
    if (!mounted) return;
    setState(() {
      _session = session;
      _remainingSeconds = WorkoutEngine.remainingSeconds(
        session,
        DateTime.now().toUtc(),
      );
      _loading = false;
    });
  }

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
    setState(() {
      _session = session;
      _remainingSeconds = WorkoutEngine.remainingSeconds(session, now);
    });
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
        current.phase == WorkoutPhase.completed ||
        _persisting) {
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
    if (changed) {
      setState(() {
        _session = reconciled;
        _remainingSeconds = remaining;
      });
      if (reconciled.phase == WorkoutPhase.completed) {
        unawaited(HapticFeedback.heavyImpact());
      } else {
        unawaited(HapticFeedback.mediumImpact());
      }
      unawaited(_persist(reconciled));
    } else if (remaining != _remainingSeconds && mounted) {
      setState(() => _remainingSeconds = remaining);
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
        await ref.read(databaseProvider).saveSession(snapshot);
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
    setState(() {
      _session = paused;
      _remainingSeconds = WorkoutEngine.remainingSeconds(
        paused,
        DateTime.now().toUtc(),
      );
    });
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
    setState(() {
      _session = updated;
      _remainingSeconds = WorkoutEngine.remainingSeconds(updated, now);
    });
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
    setState(() {
      _session = updated;
      _remainingSeconds = WorkoutEngine.remainingSeconds(updated, now);
    });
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
          'Trening zostanie dodany do historii i wysłany do backendu, gdy będzie dostępne połączenie.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('JESZCZE NIE'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ZAPISZ W HISTORII'),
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
      await ref.read(databaseProvider).saveSession(recorded);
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
      unawaited(_saveOnDispose(paused));
    }
    super.dispose();
  }

  Future<void> _saveOnDispose(WorkoutSession session) async {
    try {
      await ref.read(databaseProvider).saveSession(session);
    } catch (_) {
      // The app may be tearing down its ProviderScope at the same time.
    }
  }

  @override
  Widget build(BuildContext context) {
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
        appBar: AppBar(title: const Text('Przygotowanie treningu')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
          children: [
            Text(
              workout.name,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 5),
            Text(
              '${board?.name ?? 'Chwytotablica'} · około ${workout.estimatedMinutes} min',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 18),
            if (board != null) ...[
              BoardMap(
                board: board,
                selectedHoldIds: firstExercise.allHoldIds.toSet(),
                compact: true,
              ),
              const SizedBox(height: 14),
            ],
            Text(
              'Pierwsze ćwiczenie',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 5),
            Text(
              firstExercise.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 5),
            Text(
              firstExercise.description,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _CounterChip(label: '${firstExercise.sets} serii'),
                _CounterChip(label: '${firstExercise.reps} powtórzeń'),
                _CounterChip(label: '${firstExercise.hangSeconds} s zwisu'),
                _CounterChip(
                  label: '${firstExercise.restSeconds} s odpoczynku',
                ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _startWorkout,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('ROZPOCZNIJ TRENING'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              workout.warmupSeconds > 0
                  ? 'Po rozpoczęciu uruchomi się timer rozgrzewki, a potem aplikacja automatycznie przejdzie do kolejnych etapów.'
                  : 'Po rozpoczęciu uruchomi się timer zwisu i automatyczne przejścia między powtórzeniami, seriami i ćwiczeniami.',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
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
    final displaySetNumber = isExerciseRest
        ? 1
        : (isSetRest ? session.setNumber + 1 : session.setNumber);
    final displayRepNumber = isExerciseRest || isSetRest
        ? 1
        : (isRepRest ? session.repNumber + 1 : session.repNumber);
    final phaseTitle = _phaseTitle(session.phase);
    final timerText = _formatTime(_remainingSeconds);
    final selectedHolds = exercise.holdsForSet(displaySetNumber).toSet();
    final phaseDuration = switch (session.phase) {
      WorkoutPhase.warmup => workout.warmupSeconds,
      WorkoutPhase.hang => exercise.hangSeconds,
      WorkoutPhase.repRest => workout.exercises[index].restSeconds,
      WorkoutPhase.setRest => workout.exercises[index].setRestSeconds,
      WorkoutPhase.exerciseRest => workout.exercises[index].setRestSeconds,
      WorkoutPhase.completed => 0,
    };
    final progress = phaseDuration <= 0
        ? 1.0
        : (1 - (_remainingSeconds / phaseDuration)).clamp(0.0, 1.0).toDouble();
    final primaryColor = session.phase == WorkoutPhase.hang
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.tertiary;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Trening'),
        actions: [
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
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
        children: [
          Text(workout.name, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
            '${board?.name ?? 'Chwytotablica'} · ${isExerciseRest ? 'Następne ćwiczenie' : 'Ćwiczenie'} ${displayIndex + 1}/${workout.exercises.length}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
            decoration: BoxDecoration(
              color: isDone
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              children: [
                Text(
                  isDone ? 'GOTOWE' : phaseTitle.toUpperCase(),
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(letterSpacing: 1.2),
                ),
                const SizedBox(height: 8),
                Text(
                  timerText,
                  style: Theme.of(context).textTheme.displayLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: primaryColor,
                  ),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: LinearProgressIndicator(value: progress, minHeight: 8),
                ),
                const SizedBox(height: 8),
                Text(
                  isDone
                      ? 'Wykonałeś wszystkie etapy treningu.'
                      : (session.isPaused
                            ? 'Trening wstrzymany'
                            : 'Czas do kolejnego etapu'),
                  style: Theme.of(context).textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                if (!isDone) ...[
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _togglePause,
                          icon: Icon(
                            session.isPaused
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                          ),
                          label: Text(session.isPaused ? 'WZNÓW' : 'PAUZA'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _skipPhase,
                          icon: const Icon(Icons.skip_next_rounded),
                          label: const Text('POMIŃ ETAP'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (!isWarmup && !isDone) ...[
            Text(exercise.name, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              exercise.description,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _CounterChip(label: 'SERIA $displaySetNumber/${exercise.sets}'),
                _CounterChip(
                  label: 'POWTÓRZENIE $displayRepNumber/${exercise.reps}',
                ),
                _CounterChip(label: 'ZWIS ${exercise.hangSeconds} s'),
              ],
            ),
            const SizedBox(height: 18),
            if (board != null) ...[
              Text(
                'Ustawienie chwytów',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              BoardMap(
                board: board,
                selectedHoldIds: selectedHolds,
                compact: true,
              ),
              const SizedBox(height: 8),
              ...selectedHolds.map((holdId) {
                final hold = board.holds
                    .where((item) => item.id == holdId)
                    .firstOrNull;
                final assignment = exercise.assignmentForHold(holdId);
                final left = assignment == null || !assignment.leftHand.enabled
                    ? 'wyłączona'
                    : assignment.leftHand.fingers.map(_fingerLabel).join(', ');
                final right =
                    assignment == null || !assignment.rightHand.enabled
                    ? 'wyłączona'
                    : assignment.rightHand.fingers.map(_fingerLabel).join(', ');
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.back_hand_outlined),
                  title: Text(hold?.label ?? holdId),
                  subtitle: Text('Lewa ręka: $left\nPrawa ręka: $right'),
                  isThreeLine: true,
                );
              }),
            ],
          ] else if (isWarmup) ...[
            Text(
              'Przygotuj się do pierwszego ćwiczenia',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(exercise.name, style: Theme.of(context).textTheme.bodyMedium),
          ],
          if (workout.hasVideo && workout.serverId != null) ...[
            const SizedBox(height: 18),
            WorkoutVideoPlayer(
              workoutId: workout.serverId!,
              version:
                  workout.serverVersion ?? workout.activeServerVersion ?? 1,
            ),
          ],
          if (isDone) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _savingCompletion ? null : _confirmComplete,
              icon: _savingCompletion
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_circle_outline_rounded),
              label: Text(
                _savingCompletion ? 'ZAPISYWANIE…' : 'ZAPISZ W HISTORII',
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'Postęp jest zapisywany lokalnie. Po powrocie do aplikacji możesz wznowić wstrzymany etap.',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

String _phaseTitle(WorkoutPhase phase) => switch (phase) {
  WorkoutPhase.warmup => 'Rozgrzewka',
  WorkoutPhase.hang => 'Zwis',
  WorkoutPhase.repRest => 'Odpoczynek między powtórzeniami',
  WorkoutPhase.setRest => 'Odpoczynek między seriami',
  WorkoutPhase.exerciseRest => 'Przerwa przed kolejnym ćwiczeniem',
  WorkoutPhase.completed => 'Trening zakończony',
};

String _formatTime(int seconds) {
  final minutes = seconds ~/ 60;
  final remaining = seconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${remaining.toString().padLeft(2, '0')}';
}

String _fingerLabel(ClimbingFinger finger) => switch (finger) {
  ClimbingFinger.thumb => 'kciuk',
  ClimbingFinger.indexFinger => 'wskazujący',
  ClimbingFinger.middle => 'środkowy',
  ClimbingFinger.ring => 'serdeczny',
  ClimbingFinger.little => 'mały',
};

class _CounterChip extends StatelessWidget {
  const _CounterChip({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) =>
      Chip(label: Text(label), visualDensity: VisualDensity.compact);
}
