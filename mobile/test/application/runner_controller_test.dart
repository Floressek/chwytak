import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/core/utils/clock.dart';
import 'package:chwytak/features/workouts/application/runner_controller.dart';
import 'package:chwytak/features/workouts/application/workouts_providers.dart';
import 'package:chwytak/features/workouts/domain/training_effects.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

class _Effects implements TrainingEffects {
  bool awake = false;
  final cues = <TrainingCue>[];
  final vibrations = <bool>[];

  @override
  void prepare() {}

  @override
  void keepAwake(bool enabled) => awake = enabled;

  @override
  void play(TrainingCue cue) => cues.add(cue);

  @override
  void vibrate({required bool strong}) => vibrations.add(strong);
}

void main() {
  final plan = initialWorkouts.first;
  final start = DateTime.utc(2026, 12, 19, 10);
  late AppDatabase db;
  late ProviderContainer container;
  late _Effects effects;
  late DateTime now;
  ProviderSubscription<RunnerState>? screen;

  RunnerKey key({String? resume}) =>
      (workoutId: plan.id, resumeSessionId: resume);

  Future<RunnerController> open({String? resume}) async {
    screen = container.listen(
      runnerControllerProvider(key(resume: resume)),
      (_, _) {},
    );
    for (var i = 0; i < 100 && screen!.read().loading; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(screen!.read().loading, isFalse);
    return container.read(
      runnerControllerProvider(key(resume: resume)).notifier,
    );
  }

  RunnerState state() => screen!.read();

  Future<WorkoutSession?> stored() =>
      container.read(sessionRepositoryProvider).getLast();

  void advance(int seconds) => now = now.add(Duration(seconds: seconds));

  setUp(() async {
    db = memoryDatabase();
    now = start;
    effects = _Effects();
    final api = fakeClient(FakeBackend());
    container = ProviderContainer(
      overrides: [
        ...appOverrides(
          database: db,
          api: api,
          auth: ApiAuthGateway(api),
          trainingEffects: () => effects,
        ),
        connectivityProvider.overrideWithValue(null),
        clockProvider.overrideWithValue(() => now),
      ],
      retry: (_, _) => null,
    );
    await warmUp(container);
  });

  tearDown(() async {
    screen?.close();
    screen = null;
    container.dispose();
    await db.close();
  });

  test('starting stores the session and keeps the screen on', () async {
    final runner = await open();

    await runner.start();

    expect(state().session?.phase, WorkoutPhase.warmup);
    expect(state().remainingSeconds, plan.warmupSeconds);
    expect((await stored())?.id, state().session?.id);
    expect(effects.awake, isTrue);
  });

  test('ticks move into the next phase with a cue and a vibration', () async {
    final runner = await open();
    await runner.start();

    advance(plan.warmupSeconds - 2);
    runner.tick();
    advance(2);
    runner.tick();
    await runner.saved;

    expect(state().session?.phase, WorkoutPhase.hang);
    expect(effects.cues, [TrainingCue.tick, TrainingCue.hang]);
    expect(effects.vibrations, [false]);
    expect((await stored())?.phase, WorkoutPhase.hang);
  });

  test('a paused clock stands still until resumed', () async {
    final runner = await open();
    await runner.start();
    advance(10);
    runner.tick();

    await runner.togglePause();
    final left = state().remainingSeconds;
    advance(60);
    runner.tick();

    expect(state().session?.isPaused, isTrue);
    expect(state().remainingSeconds, left);
    expect(effects.awake, isFalse);

    await runner.togglePause();

    expect(state().session?.isPaused, isFalse);
    expect(state().remainingSeconds, left);
  });

  test('going to the background pauses and stores the session', () async {
    final runner = await open();
    await runner.start();

    await runner.backgrounded();

    expect((await stored())?.isPaused, isTrue);
    expect(effects.awake, isFalse);
  });

  test('leaving the runner pauses a running session', () async {
    final runner = await open();
    await runner.start();

    screen!.close();
    screen = null;
    for (var i = 0; i < 100 && !((await stored())?.isPaused ?? false); i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect((await stored())?.isPaused, isTrue);
  });

  test('a change during a save is stored after it', () async {
    final runner = await open();

    // The pause arrives while the start is still being written.
    final started = runner.start();
    final paused = runner.togglePause();
    await Future.wait([started, paused]);
    await runner.saved;

    expect(state().session?.isPaused, isTrue);
    expect(await stored(), state().session);
  });

  test('a session from the home card resumes, others stay paused', () async {
    final runner = await open();
    await runner.start();
    await runner.togglePause();
    final id = state().session!.id;
    screen!.close();
    screen = null;

    await open();
    expect(state().session?.isPaused, isTrue);
    screen!.close();
    screen = null;

    await open(resume: id);
    expect(state().session?.isPaused, isFalse);
    expect(state().session?.id, id);
  });

  test('recording a finished workout adds history and closes it', () async {
    final runner = await open();
    await runner.start();
    for (var i = 0; i < 200; i++) {
      if (state().session?.phase == WorkoutPhase.completed) break;
      await runner.skipPhase();
    }
    expect(state().session?.phase, WorkoutPhase.completed);

    await runner.record();

    expect(await db.select(db.workoutExecutions).get(), hasLength(1));
    expect((await stored())?.status, SessionStatus.recorded);
    expect(state().recording, isFalse);
  });

  test('a failed save is reported and the session stays', () async {
    final runner = await open();
    await db.customStatement(
      'CREATE TRIGGER fail_sessions BEFORE INSERT ON workout_sessions '
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
    );

    await runner.start();

    expect(state().saveError, isNotNull);
    expect(state().session?.phase, WorkoutPhase.warmup);
  });
}
