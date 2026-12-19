import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/sync/outbox_dao.dart';
import 'package:chwytak/features/history/data/drift_execution_repository.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/workouts/data/drift_session_repository.dart';
import 'package:chwytak/features/workouts/data/workout_plan_rows.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:chwytak/features/workouts/domain/workout_session.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

WorkoutSession session(String id, DateTime startedAt) => WorkoutSession(
  id: id,
  templateId: 'plan',
  boardId: 'beastmaker-1000',
  startedAt: startedAt,
  updatedAt: startedAt.add(const Duration(minutes: 3)),
  exerciseIndex: 1,
  setNumber: 2,
  repNumber: 3,
  phase: WorkoutPhase.setRest,
  isPaused: false,
  phaseEndsAt: startedAt.add(const Duration(minutes: 4, milliseconds: 250)),
);

void main() {
  late AppDatabase db;

  setUp(() => db = memoryDatabase());
  tearDown(() => db.close());

  group('sessions', () {
    test('every state survives the columns exactly', () async {
      final sessions = DriftSessionRepository(db);
      final running = session('running', DateTime.utc(2026, 12, 19, 8));
      final paused = running.copyWith(
        id: 'paused',
        isPaused: true,
        phaseEndsAt: null,
        pausedRemainingSeconds: 42,
      );
      final recorded = running.copyWith(
        id: 'recorded',
        phase: WorkoutPhase.completed,
        completedAt: DateTime.utc(2026, 12, 19, 8, 30),
        status: SessionStatus.recorded,
      );

      for (final item in [running, paused, recorded]) {
        await sessions.save(item);
        expect(await sessions.getLast(), item);
      }
    });

    test('the last session is the one started most recently', () async {
      final sessions = DriftSessionRepository(db);
      await sessions.save(session('new', DateTime.utc(2026, 12, 19, 9)));
      await sessions.save(session('old', DateTime.utc(2026, 12, 18, 9)));

      expect((await sessions.watchLast().first)!.id, 'new');
    });

    test('the database rejects an unknown session status', () async {
      final row = WorkoutSessionsCompanion.insert(
        id: 'bad',
        planId: 'plan',
        boardId: 'board',
        startedAt: 0,
        updatedAt: 0,
        exerciseIndex: 0,
        setNumber: 1,
        repNumber: 1,
        phase: 'hang',
        isPaused: false,
        status: 'abandoned',
      );
      expect(
        db.into(db.workoutSessions).insert(row),
        throwsA(isA<SqliteException>()),
      );
    });
  });

  group('history', () {
    test(
      'recording the same session twice keeps one entry and one upload',
      () async {
        final backend = FakeBackend();
        final history = DriftExecutionRepository(db, fakeClient(backend));
        final execution = WorkoutExecution(
          id: 'session-1',
          workoutLocalId: 'plan',
          workoutVersion: 2,
          performedAt: DateTime.utc(2026, 12, 19, 9),
        );

        await history.record(execution);
        await history.record(execution.copyWith(workoutVersion: 3));

        expect(await history.watchAll().first, [execution]);
        expect((await OutboxDao(db).status()).pending, 1);
      },
    );

    test('a refresh adds server history of known plans once', () async {
      final backend = FakeBackend()..issueTokens();
      final api = fakeClient(backend, refreshToken: 'refresh-0');
      await api.initialize();
      await db
          .into(db.workoutPlans)
          .insert(
            encodePlan(
              initialWorkouts.first.copyWith(id: 'local', serverId: 'srv-plan'),
            ),
          );
      Map<String, Object?> item(String id, String planId) => {
        'id': id,
        'workout_id': planId,
        'workout_version': 1,
        'performed_at': '2026-12-18T07:00:00Z',
      };
      backend.on(
        'GET /executions',
        (_) => FakeResponse(200, [
          item('e1', 'srv-plan'),
          item('e2', 'srv-unknown'),
        ]),
      );
      final history = DriftExecutionRepository(db, api);

      expect(await history.refreshFromApi(), isEmpty);
      expect(await history.refreshFromApi(), isEmpty);

      final entry = (await history.watchAll().first).single;
      expect(
        (entry.id, entry.workoutLocalId, entry.isSynced),
        ('server-e1', 'local', true),
      );
    });
  });
}
