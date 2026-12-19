import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/features/history/application/history_providers.dart';
import 'package:chwytak/features/sync/application/sync_controller.dart';
import 'package:chwytak/features/workouts/application/workouts_providers.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  final bundled = initialWorkouts.first;
  late AppDatabase db;
  late ProviderContainer container;

  late FakeBackend backend;

  setUp(() async {
    db = memoryDatabase();
    backend = FakeBackend()..issueTokens();
    // A server that stores what it receives and lists it back.
    final stored = <Map<String, Object?>>[];
    backend
      ..on('GET /hangboards', (_) => const FakeResponse(200, []))
      ..on('GET /executions', (_) => const FakeResponse(200, []))
      ..on('GET /workouts', (_) => FakeResponse(200, stored))
      ..on('POST /workouts', (request) {
        final plan = {
          ...request.data as Map<String, Object?>,
          'id': 'srv-${stored.length}',
          'version': 1,
          'active_version': 1,
          'owner_id': 'owner',
          'created_at': '2026-12-19T10:00:00Z',
          'has_video': false,
        };
        stored.add(plan);
        return FakeResponse(201, plan);
      })
      ..on(
        'POST /executions',
        (request) => FakeResponse(201, {
          ...request.data as Map<String, Object?>,
          'id': 'exe-${request.hashCode}',
        }),
      );
    final api = fakeClient(backend, refreshToken: 'refresh-0');
    await api.initialize();
    container = ProviderContainer(
      overrides: [
        ...appOverrides(database: db, api: api, auth: ApiAuthGateway(api)),
        connectivityProvider.overrideWithValue(null),
      ],
      retry: (_, _) => null,
    );
    await warmUp(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> run(String executionId, {String? planId}) => container
      .read(historyControllerProvider)
      .recordWorkout(planId ?? bundled.id, executionId: executionId);

  Future<void> synchronize() =>
      container.read(syncControllerProvider.notifier).synchronize();

  Future<List<String>> privatePlans() async => [
    for (final row in await db.select(db.workoutPlans).get())
      if (!row.isSystem) row.id,
  ];

  Future<String> planOf(String executionId) async =>
      (await container.read(executionRepositoryProvider).getById(executionId))!
          .workoutLocalId;

  test('repeating a bundled plan keeps one private copy', () async {
    await run('run-1');
    await run('run-2');

    final copies = await privatePlans();
    expect(copies, hasLength(1));
    expect(
      [await planOf('run-1'), await planOf('run-2')],
      [copies.single, copies.single],
    );
  });

  test('the copy is reused after it went to the server and back', () async {
    for (final plan in initialWorkouts) {
      await run('first-${plan.id}', planId: plan.id);
      await synchronize();
      await run('second-${plan.id}', planId: plan.id);
      await synchronize();
    }

    final copies = await privatePlans();
    expect(copies, hasLength(initialWorkouts.length));
    for (final id in copies) {
      final copy = await container.read(workoutRepositoryProvider).getById(id);
      expect(copy?.serverSets, isNotNull, reason: 'downloaded from the server');
    }
  });

  test('an edited copy is left alone and a new one is made', () async {
    await run('run-1');
    final plans = container.read(workoutRepositoryProvider);
    final copy = (await plans.getById(await planOf('run-1')))!;
    await plans.save(
      copy.copyWith(
        exercises: [
          copy.exercises.first.copyWith(reps: copy.exercises.first.reps + 1),
          ...copy.exercises.skip(1),
        ],
      ),
    );

    await run('run-2');

    expect(await privatePlans(), hasLength(2));
    expect(await planOf('run-2'), isNot(copy.id));
  });
}
