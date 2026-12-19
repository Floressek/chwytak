import 'dart:async';

import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/storage/preference_keys.dart';
import 'package:chwytak/core/storage/preferences_store.dart';
import 'package:chwytak/core/sync/outbox_dao.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/features/auth/application/auth_controller.dart';
import 'package:chwytak/features/boards/domain/board_catalog.dart';
import 'package:chwytak/features/history/application/history_providers.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/workouts/application/workouts_providers.dart';
import 'package:chwytak/features/workouts/data/workout_plan_rows.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late FakeBackend backend;
  late ProviderContainer container;

  Future<void> openSignedIn() async {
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
  }

  // Data is written through repositories, which never upload on their own.
  setUp(() async {
    db = memoryDatabase();
    backend = FakeBackend()..issueTokens();
    await openSignedIn();
    final preferences = PreferencesStore(db);
    for (final (key, value) in [
      (PreferenceKeys.themeMode, 'dark'),
      (PreferenceKeys.trainingSound, 'off'),
      (PreferenceKeys.selectedBoardId, initialBoards.last.id),
      (PreferenceKeys.lastWorkoutId, 'mine'),
      (PreferenceKeys.favoriteWorkouts, '["mine"]'),
      (PreferenceKeys.workoutEditorDraft(null), '{}'),
      (PreferenceKeys.workoutEditorDraft('mine'), '{}'),
      (PreferenceKeys.bundledPlanCopy(initialWorkouts.first.id), 'mine'),
    ]) {
      await preferences.set(key, value);
    }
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
    await container
        .read(workoutRepositoryProvider)
        .save(initialWorkouts.first.copyWith(id: 'mine', isSystem: false));
    await container
        .read(executionRepositoryProvider)
        .record(
          WorkoutExecution(
            id: 'session-1',
            workoutLocalId: 'mine',
            workoutVersion: 1,
            performedAt: DateTime.utc(2026, 12, 19),
          ),
        );
    final now = DateTime.utc(2026, 12, 19);
    await container
        .read(sessionRepositoryProvider)
        .save(
          WorkoutSession(
            id: 'session-1',
            templateId: 'mine',
            boardId: initialBoards.first.id,
            startedAt: now,
            updatedAt: now,
            exerciseIndex: 0,
            setNumber: 1,
            repNumber: 1,
            phase: WorkoutPhase.hang,
            isPaused: true,
            pausedRemainingSeconds: 5,
          ),
        );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> expectOnlyDeviceDataLeft() async {
    final plans = await db.select(db.workoutPlans).get();
    expect(plans.map((row) => row.id).toSet(), {
      ...initialWorkouts.map((plan) => plan.id),
      'shared',
    });
    expect(await db.select(db.boards).get(), hasLength(initialBoards.length));
    expect(await db.select(db.workoutExecutions).get(), isEmpty);
    expect(await db.select(db.workoutSessions).get(), isEmpty);
    expect((await OutboxDao(db).status()).unsynced, 0);
    final preferences = {
      for (final row in await db.select(db.preferences).get())
        row.key: row.value,
    };
    expect(preferences, {
      PreferenceKeys.themeMode: 'dark',
      PreferenceKeys.trainingSound: 'off',
      PreferenceKeys.selectedBoardId: initialBoards.last.id,
    });
  }

  test('reports unsynced changes before signing out', () async {
    // The private plan and its history are both still queued.
    expect(
      await container.read(authControllerProvider.notifier).unsyncedChanges(),
      2,
    );
  });

  test('signing out revokes the session and keeps only device data', () async {
    backend.on('POST /auth/logout', (_) => const FakeResponse(204));

    final revoked = await container
        .read(authControllerProvider.notifier)
        .signOut();

    expect(revoked, isTrue);
    expect(container.read(authControllerProvider), isFalse);
    expect(backend.calls, contains('POST /auth/logout'));
    await expectOnlyDeviceDataLeft();
    expect(await container.read(favoritePlansProvider.future), isEmpty);
  });

  test('signing out offline still removes the account data', () async {
    backend.on('POST /auth/logout', (request) => throw offline(request));

    final revoked = await container
        .read(authControllerProvider.notifier)
        .signOut();

    expect(revoked, isFalse);
    expect(container.read(authControllerProvider), isFalse);
    await expectOnlyDeviceDataLeft();
  });

  test(
    'signing out during an upload leaves nothing of the account behind',
    () async {
      final release = Completer<void>();
      backend
        ..on('POST /auth/logout', (_) => const FakeResponse(204))
        ..on('POST /workouts', (request) async {
          await release.future;
          return FakeResponse(201, {
            ...request.data as Map<String, Object?>,
            'id': 'srv-mine',
            'version': 1,
            'active_version': 1,
            'owner_id': 'owner',
            'created_at': '2026-12-19T10:00:00Z',
            'has_video': false,
          });
        });
      final upload = container
          .read(syncCoordinatorProvider)
          .synchronizePendingChanges();
      await Future<void>.delayed(Duration.zero);

      final signOut = container.read(authControllerProvider.notifier).signOut();
      // Long enough for a sign-out that does not wait to finish its wipe.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      release.complete();
      await Future.wait([upload, signOut]);

      await expectOnlyDeviceDataLeft();
    },
  );
}
