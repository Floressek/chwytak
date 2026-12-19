import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:chwytak/core/sync/outbox_dao.dart';
import 'package:chwytak/core/sync/sync_operation.dart';
import 'package:chwytak/features/history/data/drift_execution_repository.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/workouts/data/drift_workout_repository.dart';
import 'package:chwytak/features/workouts/data/workout_plan_rows.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

WorkoutTemplate privatePlan(String id, {String? serverId, String? name}) =>
    initialWorkouts.first.copyWith(
      id: id,
      name: name ?? 'Plan $id',
      subtitle: 'Mój opis',
      goal: 'Mój cel',
      isSystem: false,
      serverId: serverId,
      serverVersion: serverId == null ? null : 1,
      activeServerVersion: serverId == null ? null : 1,
    );

void main() {
  late AppDatabase db;
  late FakeBackend backend;
  late MobileApiClient api;
  late DriftWorkoutRepository plans;
  late OutboxDao outbox;

  setUp(() async {
    db = memoryDatabase();
    backend = FakeBackend()..issueTokens();
    api = fakeClient(backend, refreshToken: 'refresh-0');
    await api.initialize();
    plans = DriftWorkoutRepository(db, api);
    outbox = OutboxDao(db);
  });
  tearDown(() => db.close());

  test(
    'saving a private plan stores it and queues its upload together',
    () async {
      await plans.save(privatePlan('a'));
      await plans.save(initialWorkouts.first);

      final row = (await outbox.byStatus(SyncOperationStatus.pending)).single;
      expect(
        (row.entityType, row.entityId, row.operation),
        (workoutPlanEntity, 'a', 'upsert'),
      );
      expect(await plans.getById('a'), privatePlan('a'));
      expect(await plans.hasUnsyncedChanges(initialWorkouts.first.id), isFalse);
    },
  );

  test('a failing write leaves neither the plan nor its operation', () async {
    // The operation ID is generated after the plan row is written.
    final failing = DriftWorkoutRepository(
      db,
      api,
      newId: () => throw StateError('interrupted'),
    );

    await expectLater(failing.save(privatePlan('a')), throwsStateError);

    expect(await plans.getById('a'), isNull);
    expect((await outbox.status()).unsynced, 0);
  });

  test('a refresh keeps unsynced edits and the device-only labels', () async {
    await plans.save(privatePlan('edited', serverId: 'srv-edited'));
    await db
        .into(db.workoutPlans)
        .insertOnConflictUpdate(
          encodePlan(privatePlan('clean', serverId: 'srv-clean')),
        );
    backend.on(
      'GET /workouts',
      (_) => FakeResponse(200, [
        apiWorkout(id: 'srv-edited', name: 'Server edit', version: 2),
        apiWorkout(id: 'srv-clean', name: 'Server rename', version: 3),
        apiWorkout(id: 'srv-new', name: 'Shared', ownerId: null),
      ]),
    );

    expect(await plans.refreshFromApi(), isEmpty);

    expect((await plans.getById('edited'))!.name, 'Plan edited');
    final clean = (await plans.getById('clean'))!;
    expect((clean.name, clean.serverVersion), ('Server rename', 3));
    expect((clean.subtitle, clean.goal), ('Mój opis', 'Mój cel'));
    final shared = (await plans.getById('srv-new'))!;
    expect(shared.isSystem, isTrue);
  });

  test('plans the server no longer lists leave the device', () async {
    for (final plan in [
      privatePlan('gone', serverId: 'srv-gone'),
      privatePlan('kept', serverId: 'srv-kept'),
      initialWorkouts.first,
    ]) {
      await db.into(db.workoutPlans).insert(encodePlan(plan));
    }
    // An edit still waiting to be sent keeps its plan.
    await plans.save(privatePlan('edited', serverId: 'srv-edited'));
    await DriftExecutionRepository(db, api).record(
      WorkoutExecution(
        id: 'run',
        workoutLocalId: 'gone',
        workoutVersion: 1,
        performedAt: DateTime.utc(2026, 12, 19),
      ),
    );
    backend.on(
      'GET /workouts',
      (_) => FakeResponse(200, [apiWorkout(id: 'srv-kept')]),
    );

    expect(await plans.refreshFromApi(), isEmpty);

    expect(await plans.getById('gone'), isNull);
    for (final id in ['kept', 'edited', initialWorkouts.first.id]) {
      expect(await plans.getById(id), isNotNull, reason: id);
    }
    expect(await db.select(db.workoutExecutions).get(), isEmpty);
    final queued = await db.select(db.syncOperations).get();
    expect(queued.map((row) => row.entityId), ['edited']);
  });

  test('a plan that fails to map does not stop the others', () async {
    backend.on(
      'GET /workouts',
      (_) => FakeResponse(200, [
        apiWorkout(id: 'broken', sets: const []),
        apiWorkout(id: 'fine'),
      ]),
    );

    final errors = await plans.refreshFromApi();

    expect(errors.single, isA<FormatException>());
    expect(await plans.getById('fine'), isNotNull);
  });

  test(
    'deleting a synced plan removes its history and queues the server deletion',
    () async {
      final executions = DriftExecutionRepository(db, api);
      await plans.save(privatePlan('a', serverId: 'srv-a'));
      await executions.record(
        WorkoutExecution(
          id: 'session-1',
          workoutLocalId: 'a',
          workoutVersion: 1,
          performedAt: DateTime.utc(2026, 12, 19),
        ),
      );

      await plans.delete(privatePlan('a', serverId: 'srv-a'));

      expect(await plans.getById('a'), isNull);
      expect(await executions.getById('session-1'), isNull);
      final row = (await outbox.byStatus(SyncOperationStatus.pending)).single;
      expect(
        (row.entityId, row.operation, row.payload),
        ('a', 'delete', '{"server_id":"srv-a"}'),
      );
    },
  );

  test(
    'deleting a plan that never reached the server queues nothing',
    () async {
      await plans.save(privatePlan('a'));

      await plans.delete(privatePlan('a'));

      expect(await outbox.status().then((status) => status.unsynced), 0);
    },
  );

  test(
    'seeding refreshes bundled plans and keeps downloaded and private ones',
    () async {
      await db
          .into(db.workoutPlans)
          .insert(
            encodePlan(
              initialWorkouts.first.copyWith(
                id: 'retired',
                name: 'Old bundled',
              ),
            ),
          );
      await db
          .into(db.workoutPlans)
          .insert(
            encodePlan(
              initialWorkouts.first.copyWith(
                id: 'shared',
                serverId: 'srv-shared',
              ),
            ),
          );
      await plans.save(privatePlan('mine'));

      await plans.seedBuiltIns();

      final ids = (await plans.watchAll().first).map((plan) => plan.id).toSet();
      expect(ids, {
        ...initialWorkouts.map((plan) => plan.id),
        'shared',
        'mine',
      });
    },
  );

  group('conflicts', () {
    setUp(() async {
      await plans.save(privatePlan('a', serverId: 'srv-a', name: 'Local'));
      final row = (await outbox.byStatus(SyncOperationStatus.pending)).single;
      await outbox.markConflict(row.id);
      backend.on(
        'GET /workouts/srv-a',
        (_) => FakeResponse(
          200,
          apiWorkout(id: 'srv-a', name: 'Remote', version: 4),
        ),
      );
    });

    test('are listed with the plan name', () async {
      final conflict = (await plans.conflicts()).single;
      expect((conflict.planId, conflict.planName), ('a', 'Local'));
    });

    test(
      'keeping the local plan bases it on the active server version',
      () async {
        final operationId = (await plans.conflicts()).single.operationId;

        await plans.resolveConflict(operationId, keepLocal: true);

        final plan = (await plans.getById('a'))!;
        expect((plan.name, plan.serverVersion), ('Local', 4));
        expect((await outbox.byId(operationId))!.status, 'pending');
      },
    );

    test('taking the server version drops the local change', () async {
      final operationId = (await plans.conflicts()).single.operationId;

      await plans.resolveConflict(operationId, keepLocal: false);

      expect((await plans.getById('a'))!.name, 'Remote');
      expect(await plans.hasUnsyncedChanges('a'), isFalse);
    });
  });
}
