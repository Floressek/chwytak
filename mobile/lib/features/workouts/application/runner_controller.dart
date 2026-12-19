import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/utils/clock.dart';
import '../../history/application/history_providers.dart';
import '../domain/session_repository.dart';
import '../domain/training_effects.dart';
import '../domain/workout.dart';
import '../domain/workout_engine.dart';
import '../domain/workout_repository.dart';
import '../domain/workout_rules.dart';
import '../domain/workout_session.dart';
import 'workouts_providers.dart';

part 'runner_controller.freezed.dart';

/// Provided by the app's composition root; one instance per open runner.
final trainingEffectsProvider = Provider.autoDispose<TrainingEffects>(
  (ref) => throw UnimplementedError('The app provides training effects'),
);

/// The plan to run and, from the home screen card, the session to resume.
typedef RunnerKey = ({String workoutId, String? resumeSessionId});

final runnerControllerProvider = NotifierProvider.autoDispose
    .family<RunnerController, RunnerState, RunnerKey>(RunnerController.new);

@freezed
abstract class RunnerState with _$RunnerState {
  const factory RunnerState({
    @Default(true) bool loading,

    /// Null until the user starts the workout or a session is resumed.
    WorkoutSession? session,
    @Default(0) int remainingSeconds,
    @Default(true) bool sound,
    @Default(false) bool recording,

    /// The last failed progress save; the session stays in memory.
    Object? saveError,
  }) = _RunnerState;
}

/// Runs one workout: the session moves on absolute deadlines, and every
/// transition is stored, so closing the app never loses progress. The
/// screen drives [tick] and reports when the app goes to the background.
class RunnerController extends Notifier<RunnerState> {
  RunnerController(this._key);

  final RunnerKey _key;
  late SessionRepository _sessions;
  late PreferencesStore _preferences;
  late TrainingEffects _effects;
  late DateTime Function() _now;
  bool _backgrounded = false;
  WorkoutSession? _shown;
  WorkoutSession? _pendingSave;
  Future<void>? _saving;

  @override
  RunnerState build() {
    _sessions = ref.watch(sessionRepositoryProvider);
    _preferences = ref.watch(preferencesStoreProvider);
    _effects = ref.watch(trainingEffectsProvider)..prepare();
    _now = ref.watch(clockProvider);
    // Leaving the runner pauses a running session instead of losing it.
    ref.onDispose(() {
      final current = _shown;
      if (current != null && _isRunning(current)) {
        unawaited(_persist(WorkoutEngine.pause(current, _now())));
      }
    });
    unawaited(_load());
    return const RunnerState();
  }

  WorkoutTemplate? get _plan =>
      (ref.read(workoutsProvider).value ?? const []).byId(_key.workoutId);

  static bool _isRunning(WorkoutSession session) =>
      !session.isPaused && session.phase != WorkoutPhase.completed;

  /// Completes once every progress snapshot so far is stored.
  @visibleForTesting
  Future<void> get saved => _saving ?? Future.value();

  Future<void> _load() async {
    final sound = await _preferences.get(PreferenceKeys.trainingSound) != 'off';
    final plan = _plan;
    final last = await _sessions.getLast();
    if (!ref.mounted) return;
    if (plan == null ||
        plan.exercises.isEmpty ||
        last == null ||
        last.status == SessionStatus.recorded ||
        !sessionFitsPlan(last, plan)) {
      state = state.copyWith(loading: false, sound: sound);
      return;
    }
    final now = _now();
    var session = WorkoutEngine.reconcile(
      session: last,
      template: plan,
      now: now,
    );
    if (_backgrounded) {
      session = WorkoutEngine.pause(session, now);
    } else if (session.id == _key.resumeSessionId && session.isPaused) {
      session = WorkoutEngine.resume(session, now);
    }
    state = state.copyWith(loading: false, sound: sound);
    _show(session, now, signal: false);
    if (session != last) await _persist(session);
  }

  /// Starts a new session; a session already shown stays.
  Future<void> start() async {
    final plan = _plan;
    if (plan == null || plan.exercises.isEmpty || state.session != null) {
      return;
    }
    final now = _now();
    final session = WorkoutEngine.reconcile(
      session: WorkoutEngine.start(
        sessionId: const Uuid().v4(),
        template: plan,
        now: now,
      ),
      template: plan,
      now: now,
    );
    _show(session, now, entering: true);
    await _persist(session);
  }

  /// Moves the clock on; a new phase is stored and signalled. The screen
  /// calls this several times a second.
  void tick() {
    final plan = _plan;
    final current = state.session;
    if (plan == null || current == null || !_isRunning(current)) return;
    final now = _now();
    final next = WorkoutEngine.reconcile(
      session: current,
      template: plan,
      now: now,
    );
    final entering =
        current.phase != next.phase ||
        current.exerciseIndex != next.exerciseIndex ||
        current.setNumber != next.setNumber ||
        current.repNumber != next.repNumber ||
        current.status != next.status;
    final remaining = WorkoutEngine.remainingSeconds(next, now);
    if (!entering && remaining == state.remainingSeconds) return;
    _show(next, now, entering: entering);
    if (entering) {
      _effects.vibrate(strong: next.phase == WorkoutPhase.completed);
      unawaited(_persist(next));
    }
  }

  Future<void> togglePause() async {
    final current = state.session;
    if (current == null || current.phase == WorkoutPhase.completed) return;
    final now = _now();
    final updated = current.isPaused
        ? WorkoutEngine.resume(current, now)
        : WorkoutEngine.pause(current, now);
    _show(updated, now, signal: false);
    await _persist(updated);
  }

  /// Pauses a running session, e.g. before leaving the runner.
  Future<void> pause() async {
    final current = state.session;
    if (current == null || !_isRunning(current)) return;
    final now = _now();
    final paused = WorkoutEngine.pause(current, now);
    _show(paused, now, signal: false);
    await _persist(paused);
  }

  /// The app left the foreground: the clock stops until the user resumes.
  Future<void> backgrounded() {
    _backgrounded = true;
    return pause();
  }

  void foregrounded() => _backgrounded = false;

  Future<void> skipPhase() async {
    final plan = _plan;
    final current = state.session;
    if (plan == null ||
        current == null ||
        current.phase == WorkoutPhase.completed) {
      return;
    }
    final now = _now();
    final running = current.isPaused
        ? WorkoutEngine.resume(current, now)
        : current;
    final updated = WorkoutEngine.skipCurrentPhase(
      session: running,
      template: plan,
      now: now,
    );
    _show(updated, now, entering: true);
    await _persist(updated);
  }

  Future<void> extendRest() async {
    final current = state.session;
    if (current == null) return;
    final now = _now();
    final updated = WorkoutEngine.extendRest(current, now);
    if (updated == current) return;
    _show(updated, now, signal: false);
    await _persist(updated);
  }

  /// Switches the sounds; throws when the choice could not be stored, while
  /// it still applies to this workout.
  Future<void> toggleSound() async {
    final sound = !state.sound;
    state = state.copyWith(sound: sound);
    await _preferences.set(PreferenceKeys.trainingSound, sound ? 'on' : 'off');
  }

  /// Stores a finished workout in the history and closes its session.
  /// Throws when the history entry could not be written.
  Future<void> record() async {
    final current = state.session;
    if (current == null ||
        current.phase != WorkoutPhase.completed ||
        state.recording) {
      return;
    }
    state = state.copyWith(recording: true);
    try {
      await ref
          .read(historyControllerProvider)
          .recordWorkout(_key.workoutId, executionId: current.id);
      final recorded = current.copyWith(
        updatedAt: _now(),
        status: SessionStatus.recorded,
      );
      _shown = recorded;
      if (ref.mounted) state = state.copyWith(session: recorded);
      await _persist(recorded);
    } finally {
      if (ref.mounted) state = state.copyWith(recording: false);
    }
  }

  void _show(
    WorkoutSession session,
    DateTime now, {
    bool entering = false,
    bool signal = true,
  }) {
    final remaining = WorkoutEngine.remainingSeconds(session, now);
    _shown = session;
    state = state.copyWith(session: session, remainingSeconds: remaining);
    _effects.keepAwake(_isRunning(session));
    if (state.sound && signal && !session.isPaused) {
      final cue = trainingCue(session.phase, remaining, entering: entering);
      if (cue != null) _effects.play(cue);
    }
  }

  /// Overlapping saves are coalesced, but the newest snapshot always wins,
  /// e.g. when the app goes to the background during a phase change.
  Future<void> _persist(WorkoutSession session) {
    _pendingSave = session;
    return _saving ??= _drainSaves().whenComplete(() => _saving = null);
  }

  Future<void> _drainSaves() async {
    for (
      var snapshot = _pendingSave;
      snapshot != null;
      snapshot = _pendingSave
    ) {
      _pendingSave = null;
      try {
        await _sessions.save(snapshot);
      } catch (error) {
        if (ref.mounted) state = state.copyWith(saveError: error);
      }
    }
  }
}
