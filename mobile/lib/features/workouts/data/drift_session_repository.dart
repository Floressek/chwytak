import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../domain/session_repository.dart';
import '../domain/workout_session.dart';
import 'sessions_dao.dart';

class DriftSessionRepository implements SessionRepository {
  DriftSessionRepository(AppDatabase db) : _dao = SessionsDao(db);

  final SessionsDao _dao;

  @override
  Stream<WorkoutSession?> watchLast() =>
      _dao.watchLast().map((row) => row == null ? null : _decode(row));

  @override
  Future<WorkoutSession?> getLast() async {
    final row = await _dao.last();
    return row == null ? null : _decode(row);
  }

  @override
  Future<void> save(WorkoutSession session) => _dao.upsert(
    WorkoutSessionsCompanion.insert(
      id: session.id,
      planId: session.templateId,
      boardId: session.boardId,
      startedAt: _micros(session.startedAt),
      updatedAt: _micros(session.updatedAt),
      exerciseIndex: session.exerciseIndex,
      setNumber: session.setNumber,
      repNumber: session.repNumber,
      phase: session.phase.name,
      isPaused: session.isPaused,
      phaseEndsAt: Value(_microsOrNull(session.phaseEndsAt)),
      pausedRemainingSeconds: Value(session.pausedRemainingSeconds),
      completedAt: Value(_microsOrNull(session.completedAt)),
      status: session.status.name,
    ),
  );

  static int _micros(DateTime value) => value.toUtc().microsecondsSinceEpoch;

  static int? _microsOrNull(DateTime? value) =>
      value == null ? null : _micros(value);

  static DateTime? _timeOrNull(int? value) =>
      value == null ? null : fromMicros(value);

  static WorkoutSession _decode(WorkoutSessionRow row) => WorkoutSession(
    id: row.id,
    templateId: row.planId,
    boardId: row.boardId,
    startedAt: fromMicros(row.startedAt),
    updatedAt: fromMicros(row.updatedAt),
    exerciseIndex: row.exerciseIndex,
    setNumber: row.setNumber,
    repNumber: row.repNumber,
    phase: WorkoutPhase.values.byName(row.phase),
    isPaused: row.isPaused,
    phaseEndsAt: _timeOrNull(row.phaseEndsAt),
    pausedRemainingSeconds: row.pausedRemainingSeconds,
    completedAt: _timeOrNull(row.completedAt),
    status: SessionStatus.values.byName(row.status),
  );
}
