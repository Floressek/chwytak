import 'dart:async';

import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:chwytak/core/sync/outbox_dao.dart';
import 'package:chwytak/core/sync/sync_coordinator.dart';
import 'package:chwytak/core/sync/sync_operation.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/history/data/drift_execution_repository.dart';
import 'package:chwytak/features/history/data/execution_sync_handler.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/workouts/data/drift_workout_repository.dart';
import 'package:chwytak/features/workouts/data/workout_plan_rows.dart';
import 'package:chwytak/features/workouts/data/workout_plan_sync_handler.dart';
import 'package:chwytak/features/workouts/domain/workout.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

WorkoutTemplate privatePlan(String id, {String? name, String? serverId}) =>
    initialWorkouts.first.copyWith(
      id: id,
      name: name ?? 'Plan $id',
      isSystem: false,
      serverId: serverId,
      serverVersion: serverId == null ? null : 1,
      activeServerVersion: serverId == null ? null : 1,
    );

/// The created workout as the API echoes it back.
FakeResponse created(RequestOptions request, String id, {int version = 1}) =>
    FakeResponse(201, {
      ...request.data as Map<String, Object?>,
      'id': id,
      'version': version,
      'active_version': version,
      'owner_id': 'owner',
      'created_at': '2026-12-19T10:00:00Z',
      'has_video': false,
    });

void main() {
  late AppDatabase db;
  late FakeBackend backend;
  late MobileApiClient api;
  late DriftWorkoutRepository plans;
  late DriftExecutionRepository executions;
  late OutboxDao outbox;
  late SyncCoordinator sync;

  setUp(() async {
    db = memoryDatabase();
    backend = FakeBackend()..issueTokens();
    api = fakeClient(backend, refreshToken: 'refresh-0');
    await api.initialize();
    plans = DriftWorkoutRepository(db, api);
    executions = DriftExecutionRepository(db, api);
    outbox = OutboxDao(db);
    sync = SyncCoordinator(
      outbox: outbox,
      handlers: [
        WorkoutPlanSyncHandler(db, api),
        ExecutionSyncHandler(db, api),
      ],
      isSignedIn: () => api.isAuthenticated,
    );
  });
  tearDown(() => db.close());

  Future<List<SyncOperationRow>> queue() => db.select(db.syncOperations).get();

  test('a corrupt queued row is set aside and the rest still syncs', () async {
    await db
        .into(db.syncOperations)
        .insert(
          SyncOperationsCompanion.insert(
            id: 'corrupt',
            entityType: 'workout_plan',
            entityId: 'other',
            operation: 'upsert',
            payload: 'not json',
            createdAt: 0,
          ),
        );
    await plans.save(privatePlan('a'));
    backend.on('POST /workouts', (request) => created(request, 'srv-a'));

    await sync.synchronizePendingChanges();

    final rows = await queue();
    expect(rows.single.id, 'corrupt');
    expect(rows.single.status, 'failed');
    expect(rows.single.lastError, 'FormatException');
    expect((await plans.getById('a'))!.serverId, 'srv-a');
  });

  test(
    'a rejected plan does not hold back other plans, but its later edits wait',
    () async {
      await plans.save(privatePlan('a', name: 'Rejected'));
      await plans.save(privatePlan('a', name: 'Rejected, edited'));
      await plans.save(privatePlan('b'));
      backend.on('POST /workouts', (request) {
        final name = (request.data as Map<String, Object?>)['name'];
        return name == 'Plan b'
            ? created(request, 'srv-b')
            : const FakeResponse(422, {'detail': 'Invalid'});
      });

      await sync.synchronizePendingChanges();

      final rows = await queue();
      expect(
        [for (final row in rows) (row.entityId, row.status, row.lastError)],
        [('a', 'failed', 'http_422'), ('a', 'pending', null)],
      );
      expect((await plans.getById('b'))!.serverId, 'srv-b');
      expect(
        backend.calls.where((call) => call == 'POST /workouts'),
        hasLength(2),
      );
    },
  );

  test(
    'a network failure stops the pass and keeps operations pending',
    () async {
      await plans.save(privatePlan('a'));
      await plans.save(privatePlan('b'));
      backend.on('POST /workouts', (request) => throw offline(request));

      await sync.synchronizePendingChanges();

      final rows = await queue();
      expect(rows.map((row) => row.status), ['pending', 'pending']);
      expect(rows.first.attempts, 1);
      expect(rows.first.lastError, 'network_connectionError');
      expect(
        backend.calls.where((call) => call == 'POST /workouts'),
        hasLength(1),
      );
    },
  );

  test(
    'history waits for its plan and is sent once the plan reached the server',
    () async {
      await plans.save(privatePlan('a'));
      await executions.record(
        WorkoutExecution(
          id: 'session-1',
          workoutLocalId: 'a',
          workoutVersion: 1,
          performedAt: DateTime.utc(2026, 12, 19, 9),
        ),
      );
      backend
        ..on('POST /workouts', (request) => created(request, 'srv-a'))
        ..on('POST /executions', (request) {
          expect(request.data, {
            'workout_id': 'srv-a',
            'workout_version': 1,
            'performed_at': '2026-12-19T09:00:00.000Z',
          });
          expect(request.headers['Idempotency-Key'], 'execution-session-1');
          return const FakeResponse(201, {'id': 'srv-execution'});
        });

      await sync.synchronizePendingChanges();

      expect(await queue(), isEmpty);
      final recorded = await executions.getById('session-1');
      expect(recorded!.isSynced, isTrue);
      expect(recorded.serverExecutionId, 'srv-execution');
    },
  );

  test('a conflict holds back the history of that plan only', () async {
    await plans.save(privatePlan('a', serverId: 'srv-a'));
    await executions.record(
      WorkoutExecution(
        id: 'session-1',
        workoutLocalId: 'a',
        workoutVersion: 1,
        performedAt: DateTime.utc(2026, 12, 19, 9),
      ),
    );
    backend.on('POST /workouts/srv-a/versions', (request) {
      expect(request.headers['If-Match'], '1');
      return const FakeResponse(409, {'detail': 'Conflict'});
    });

    await sync.synchronizePendingChanges();

    final rows = await queue();
    expect(
      [for (final row in rows) (row.entityType, row.status)],
      [('workout_plan', 'conflict'), ('workout_execution', 'pending')],
    );
    expect(backend.calls, isNot(contains('POST /executions')));
    expect(
      await outbox.status(),
      isA<SyncStatus>()
          .having((status) => status.conflicts, 'conflicts', 1)
          .having((status) => status.unsynced, 'unsynced', 2),
    );
  });

  group('a change made while its upload is in flight', () {
    late Completer<void> release;

    setUp(() {
      release = Completer<void>();
      backend
        ..on('POST /workouts', (request) async {
          await release.future;
          return created(request, 'srv-a');
        })
        ..on(
          'POST /workouts/srv-a/versions',
          (request) => created(request, 'srv-a', version: 2),
        )
        ..on('DELETE /workouts/srv-a', (_) => const FakeResponse(204));
    });

    test('a deletion is not undone and reaches the server', () async {
      await plans.save(privatePlan('a'));
      final running = sync.synchronizePendingChanges();
      await Future<void>.delayed(Duration.zero);
      await plans.delete((await plans.getById('a'))!);
      release.complete();
      await running;

      expect(await plans.getById('a'), isNull);
      expect(backend.calls, contains('DELETE /workouts/srv-a'));
      expect(await queue(), isEmpty);
    });

    test(
      'a newer edit keeps its content and gains the server identity',
      () async {
        await plans.save(privatePlan('a', name: 'First'));
        final running = sync.synchronizePendingChanges();
        await Future<void>.delayed(Duration.zero);
        await plans.save(privatePlan('a', name: 'Second'));
        release.complete();
        await running;

        final plan = (await plans.getById('a'))!;
        expect(
          (plan.name, plan.serverId, plan.serverVersion),
          ('Second', 'srv-a', 2),
        );
        expect(await queue(), isEmpty);
      },
    );
  });

  test('operations keep the order they were queued in', () async {
    for (var index = 0; index < 50; index++) {
      await outbox.enqueue(
        id: 'op-${49 - index}',
        entityType: 'workout_plan',
        entityId: 'a',
        type: SyncOperationType.upsert,
        payload: const {},
      );
    }

    final rows = await outbox.pendingAfter(createdAt: -1, id: '');

    expect(rows.map((row) => row.id), [
      for (var index = 0; index < 50; index++) 'op-${49 - index}',
    ]);
  });

  group('a change whose response was lost', () {
    final performed = DateTime.utc(2026, 12, 19, 9);

    Map<String, Object?> serverExecution(String id, {int version = 1}) => {
      'id': id,
      'workout_id': 'srv-a',
      'workout_version': version,
      'performed_at': performed.toIso8601String(),
    };

    test('a created plan claims the copy a download added', () async {
      var attempts = 0;
      backend
        ..on('POST /workouts', (request) {
          // The server stores it, but the first answer never arrives.
          if (++attempts == 1) throw offline(request);
          return created(request, 'srv-a');
        })
        ..on(
          'GET /workouts',
          (_) => FakeResponse(200, [apiWorkout(id: 'srv-a', name: 'Plan a')]),
        )
        ..on(
          'GET /executions',
          (_) => FakeResponse(200, [serverExecution('exe-1')]),
        );
      await plans.save(privatePlan('a'));

      await sync.synchronizePendingChanges();
      expect(await plans.refreshFromApi(), isEmpty);
      expect(await executions.refreshFromApi(), isEmpty);
      await sync.synchronizePendingChanges();

      expect(await plans.getById('srv-a'), isNull);
      expect((await plans.getById('a'))?.serverId, 'srv-a');
      final history = await db.select(db.workoutExecutions).get();
      expect(history.map((row) => (row.id, row.planId)), [
        ('server-exe-1', 'a'),
      ]);
      expect(await queue(), isEmpty);
    });

    test('a recorded workout claims the copy a download added', () async {
      await db
          .into(db.workoutPlans)
          .insert(encodePlan(privatePlan('a', serverId: 'srv-a')));
      var attempts = 0;
      backend
        ..on('POST /executions', (request) {
          if (++attempts == 1) throw offline(request);
          return FakeResponse(201, serverExecution('exe-1'));
        })
        ..on(
          'GET /executions',
          (_) => FakeResponse(200, [serverExecution('exe-1')]),
        );
      await executions.record(
        WorkoutExecution(
          id: 'e1',
          workoutLocalId: 'a',
          workoutVersion: 1,
          performedAt: performed,
        ),
      );

      await sync.synchronizePendingChanges();
      expect(await executions.refreshFromApi(), isEmpty);
      await sync.synchronizePendingChanges();

      final history = await db.select(db.workoutExecutions).get();
      expect(history.map((row) => (row.id, row.serverExecutionId)), [
        ('e1', 'exe-1'),
      ]);
      expect(await queue(), isEmpty);
    });
  });

  test(
    'a workout done after queued edits gets the version they create',
    () async {
      await db
          .into(db.workoutPlans)
          .insert(
            encodePlan(
              privatePlan(
                'a',
                serverId: 'srv-a',
              ).copyWith(serverVersion: 3, activeServerVersion: 3),
            ),
          );
      Object? sentVersion;
      backend
        ..on(
          'POST /workouts/srv-a/versions',
          (request) => created(request, 'srv-a', version: 4),
        )
        ..on('POST /executions', (request) {
          sentVersion = (request.data as Map)['workout_version'];
          return FakeResponse(201, {
            'id': 'exe-1',
            'workout_id': 'srv-a',
            'workout_version': sentVersion,
            'performed_at': '2026-12-19T09:00:00Z',
          });
        });
      final edited = (await plans.getById('a'))!.copyWith(name: 'Edited');
      await plans.save(edited);
      await executions.record(
        WorkoutExecution(
          id: 'e1',
          workoutLocalId: 'a',
          workoutVersion: edited.executionVersion,
          performedAt: DateTime.utc(2026, 12, 19, 9),
        ),
      );

      await sync.synchronizePendingChanges();

      expect(sentVersion, 4);
      expect((await executions.getById('e1'))?.workoutVersion, 4);
    },
  );

  test('each queued edit is sent with its own board version', () async {
    await db
        .into(db.workoutPlans)
        .insert(encodePlan(privatePlan('a', serverId: 'srv-a')));
    final sent = <(Object?, Object?)>[];
    var version = 1;
    backend.on('POST /workouts/srv-a/versions', (request) {
      final body = request.data as Map;
      sent.add((body['hangboard_id'], body['hangboard_version']));
      return created(request, 'srv-a', version: ++version);
    });
    final first = (await plans.getById('a'))!
        .copyWith(boardId: initialBoards.first.id, hangboardVersion: 1);
    await plans.save(first);
    await plans.save(
      first.copyWith(boardId: initialBoards.last.id, hangboardVersion: 3),
    );

    await sync.synchronizePendingChanges();

    expect(sent, [(initialBoards.first.id, 1), (initialBoards.last.id, 3)]);
  });

  test('an operation no handler knows is set aside', () async {
    await outbox.enqueue(
      id: 'mystery',
      entityType: 'unknown',
      entityId: '1',
      type: SyncOperationType.upsert,
      payload: const {},
    );

    await sync.synchronizePendingChanges();

    final row = (await queue()).single;
    expect(row.status, 'failed');
    expect(row.lastError, 'UnsupportedError');
  });

  test('nothing is sent while signed out', () async {
    await plans.save(privatePlan('a'));
    await api.clearSession();

    await sync.synchronizePendingChanges();

    expect((await queue()).single.status, 'pending');
    expect(backend.calls, isNot(contains('POST /workouts')));
  });
}
