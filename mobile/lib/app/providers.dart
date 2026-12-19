import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/database/app_database.dart';
import '../core/network/mobile_api_client.dart';
import '../core/storage/preference_keys.dart';
import '../core/sync/sync_coordinator.dart';
import '../features/auth/auth_gateway.dart';
import '../features/boards/data/board_api_mapper.dart';
import '../features/boards/domain/board_catalog.dart';
import '../features/history/domain/workout_execution.dart';
import '../features/media/video_gateway.dart';
import '../features/workouts/data/workout_api_mapper.dart';
import '../features/workouts/domain/workout.dart';
import '../features/workouts/domain/workout_catalog.dart';
import '../features/workouts/domain/workout_session.dart';
import 'app_state.dart';

final databaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('AppDatabase not provided'),
);
final lastSessionProvider = FutureProvider.autoDispose<WorkoutSession?>(
  (ref) => ref.watch(databaseProvider).getLastSession(),
);
final initialAppDataProvider = Provider<InitialAppData>(
  (ref) => throw UnimplementedError('InitialAppData not provided'),
);
final mobileApiClientProvider = Provider<MobileApiClient>(
  (ref) => throw UnimplementedError('MobileApiClient not provided'),
);
final authGatewayProvider = Provider<AuthGateway>(
  (ref) => throw UnimplementedError('AuthGateway not provided'),
);

final videoGatewayProvider = Provider<VideoGateway>(
  (ref) => R2VideoGateway(ref.watch(mobileApiClientProvider)),
);

final appControllerProvider = NotifierProvider<AppController, AppState>(
  AppController.new,
);

final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  final database = ref.watch(databaseProvider);
  final api = ref.watch(mobileApiClientProvider);
  final coordinator = SyncCoordinator(
    database: database,
    connectivity: Connectivity(),
    transport: ApiSyncTransport(api: api, database: database),
    onQueueChanged: () =>
        ref.read(appControllerProvider.notifier).refreshPendingSyncCount(),
  );
  unawaited(coordinator.start());
  ref.onDispose(() => unawaited(coordinator.dispose()));
  return coordinator;
});

class AppController extends Notifier<AppState> {
  late AppDatabase _database;
  late MobileApiClient _api;
  late AuthGateway _auth;

  @override
  AppState build() {
    _database = ref.watch(databaseProvider);
    _api = ref.watch(mobileApiClientProvider);
    _auth = ref.watch(authGatewayProvider);
    final initial = ref.watch(initialAppDataProvider);
    final result = AppState(
      boards: initial.boards,
      workouts: initial.workouts,
      executions: initial.executions,
      selectedBoardId: initial.selectedBoardId,
      lastWorkoutId: initial.lastWorkoutId,
      themeMode: initial.themeMode,
      pendingSyncCount: initial.pendingSyncCount,
      conflictSyncCount: initial.conflictSyncCount,
      isAuthenticated: initial.isAuthenticated,
    );
    Future<void>.microtask(() {
      ref.read(syncCoordinatorProvider);
      if (initial.isAuthenticated) {
        unawaited(refreshFromApi().catchError((Object _) {}));
      }
    });
    return result;
  }

  Future<void> selectBoard(String boardId) async {
    if (state.boardById(boardId) == null) return;
    await _database.setPreference(PreferenceKeys.selectedBoardId, boardId);
    state = state.copyWith(selectedBoardId: boardId);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _database.setPreference(PreferenceKeys.themeMode, mode.name);
    state = state.copyWith(themeMode: mode);
  }

  Future<void> signInWithGoogle() async {
    await _auth.signInWithGoogle();
    state = state.copyWith(isAuthenticated: true);
    Object? refreshFailure;
    try {
      await refreshFromApi();
    } catch (error) {
      refreshFailure = error;
    }
    try {
      await ref.read(syncCoordinatorProvider).synchronizePendingChanges();
    } catch (error) {
      refreshFailure ??= error;
    }
    if (refreshFailure != null) {
      throw StateError(
        'Zalogowano poprawnie, ale synchronizacja nie zakończyła się w pełni: $refreshFailure',
      );
    }
  }

  Future<void> signOut() async {
    await _auth.signOut();
    state = state.copyWith(isAuthenticated: false);
  }

  Future<void> refreshFromApi() async {
    if (!_api.isAuthenticated) return;
    state = state.copyWith(isRefreshing: true);

    var boards = [...state.boards];
    var workouts = [...state.workouts];
    var executions = [...state.executions];
    final failures = <String>[];

    // Each resource is isolated: a missing/failed catalog endpoint must not
    // prevent the app from refreshing workouts or execution history.
    try {
      final items = await _getAllItems('/hangboards');
      for (final item in items) {
        try {
          final mapped = BoardApiMapper.fromApi(
            _api.asJson(item),
            localBoards: initialBoards,
          );
          if (mapped == null) {
            continue; // Ignore board families outside this MVP.
          }
          await _database.saveBoard(mapped);
          boards = [mapped, ...boards.where((local) => local.id != mapped.id)];
        } catch (error) {
          failures.add('chwytotablice: ${_describeApiError(error)}');
        }
      }
    } catch (error) {
      failures.add('chwytotablice: ${_describeApiError(error)}');
    }

    try {
      final items = await _getAllItems('/workouts');
      for (final item in items) {
        try {
          final remote = WorkoutApiMapper.fromApi(_api.asJson(item));
          final matchingIndex = workouts.indexWhere(
            (local) =>
                local.serverId == remote.serverId || local.id == remote.id,
          );
          if (matchingIndex >= 0) {
            final local = workouts[matchingIndex];
            // Do not overwrite an offline edit which has not reached the server.
            if (await _database.hasPendingSyncForWorkout(local.id)) continue;
            final merged = remote.copyWith(id: local.id);
            workouts[matchingIndex] = merged;
            await _database.saveWorkout(merged);
          } else {
            workouts.add(remote);
            await _database.saveWorkout(remote);
          }
        } catch (error) {
          failures.add('trening: ${_describeApiError(error)}');
        }
      }
    } catch (error) {
      failures.add('treningi: ${_describeApiError(error)}');
    }

    try {
      final items = await _getAllItems('/executions');
      for (final item in items) {
        try {
          final json = _api.asJson(item);
          final serverId = json['id'] as String;
          if (executions.any((entry) => entry.serverExecutionId == serverId)) {
            continue;
          }
          final serverWorkoutId = json['workout_id'] as String;
          final workout = workouts
              .where(
                (entry) =>
                    entry.serverId == serverWorkoutId ||
                    entry.id == serverWorkoutId,
              )
              .firstOrNull;
          if (workout == null) continue;
          final execution = WorkoutExecution(
            id: 'server-$serverId',
            workoutLocalId: workout.id,
            workoutVersion: json['workout_version'] as int,
            performedAt: DateTime.parse(json['performed_at'] as String).toUtc(),
            serverExecutionId: serverId,
            isSynced: true,
          );
          executions.add(execution);
          await _database.saveExecution(execution);
        } catch (error) {
          failures.add('historia: ${_describeApiError(error)}');
        }
      }
    } catch (error) {
      failures.add('historia: ${_describeApiError(error)}');
    }

    state = state.copyWith(
      boards: boards,
      workouts: workouts,
      executions: executions,
    );
    state = state.copyWith(
      isRefreshing: false,
      pendingSyncCount: await _database.pendingSyncCount(),
      conflictSyncCount: await _database.conflictSyncCount(),
    );
    if (failures.isNotEmpty) {
      throw StateError(
        'Częściowa synchronizacja. Dane, które udało się pobrać, zostały zapisane. '
        'Problemy: ${failures.join(' | ')}',
      );
    }
  }

  Future<List<Object?>> _getAllItems(String path) async {
    const pageSize = 100;
    var offset = 0;
    final result = <Object?>[];
    while (true) {
      final response = await _api.get<dynamic>(
        path,
        queryParameters: {'limit': pageSize, 'offset': offset},
      );
      final page = _extractList(response.data, path);
      result.addAll(page);
      if (page.length < pageSize) return result;
      offset += page.length;
    }
  }

  String _describeApiError(Object error) =>
      _api.decodeError(error) ?? error.toString();

  List<Object?> _extractList(Object? payload, String endpoint) {
    if (payload is List) return List<Object?>.from(payload);
    if (payload is Map) {
      for (final key in const ['items', 'results', 'data']) {
        final value = payload[key];
        if (value is List) return List<Object?>.from(value);
      }
    }
    throw FormatException(
      'Endpoint $endpoint zwrócił nieoczekiwaną strukturę danych.',
    );
  }

  Future<void> saveWorkout(WorkoutTemplate workout) async {
    if (workout.isSystem) {
      await _database.saveWorkout(workout);
    } else {
      await _enqueueWorkoutUpsert(workout);
    }
    final updated = [
      ...state.workouts.where((item) => item.id != workout.id),
      workout,
    ]..sort((a, b) => a.name.compareTo(b.name));
    state = state.copyWith(
      workouts: updated,
      pendingSyncCount: await _database.pendingSyncCount(),
    );
  }

  Future<void> _enqueueWorkoutUpsert(WorkoutTemplate workout) async {
    final operationId = const Uuid().v4();
    await _database.saveWorkoutAndEnqueueSync(
      workout: workout,
      operationId: operationId,
      payload: {
        'operation_id': operationId,
        'entity_type': 'workout_plan',
        'entity_id': workout.id,
        'operation': 'UPSERT',
        'data': workout.toJson(),
      },
    );
  }

  Future<WorkoutTemplate?> copyWorkout(String workoutId) async {
    final source = state.workoutById(workoutId);
    if (source == null) return null;
    final copy = duplicateWorkout(
      source,
      newId: const Uuid().v4,
      now: DateTime.now(),
    );
    await saveWorkout(copy);
    return copy;
  }

  Future<void> deleteWorkout(String workoutId) async {
    final workout = state.workoutById(workoutId);
    if (workout == null || workout.isSystem) return;
    final operationId = const Uuid().v4();
    if (workout.serverId == null) {
      await _database.removeSyncOperationsForWorkout(workoutId);
      await _database.deleteWorkout(workoutId);
    } else {
      // A pending update must not re-create the row after the server-side
      // deletion. Remove older plan operations before queuing the tombstone.
      await _database.removeSyncOperationsForWorkout(workoutId);
      await _database.deleteWorkoutAndEnqueueSync(
        workoutId: workoutId,
        operationId: operationId,
        payload: {
          'operation_id': operationId,
          'entity_type': 'workout_plan',
          'entity_id': workoutId,
          'operation': 'DELETE',
          'data': {'server_id': workout.serverId},
        },
      );
    }
    state = state.copyWith(
      workouts: state.workouts.where((item) => item.id != workoutId).toList(),
      pendingSyncCount: await _database.pendingSyncCount(),
    );
  }

  Future<void> selectWorkout(String workoutId) async {
    if (state.workoutById(workoutId) == null) return;
    await _database.setPreference(PreferenceKeys.lastWorkoutId, workoutId);
    state = state.copyWith(lastWorkoutId: workoutId);
  }

  Future<void> completeWorkout(String workoutId, {String? executionId}) async {
    var workout = state.workoutById(workoutId);
    if (workout == null || workout.exercises.isEmpty) return;

    final stableExecutionId = executionId ?? const Uuid().v4();
    // Recover a completion if the app was closed after its SQLite transaction
    // but before the runner marked the session as recorded.
    final existingExecution = await _database.getExecution(stableExecutionId);
    if (existingExecution != null) {
      workout =
          state.workoutById(existingExecution.workoutLocalId) ??
          await _database.getWorkout(existingExecution.workoutLocalId) ??
          workout;
    } else {
      if (workout.serverId == null) {
        if (workout.isSystem) {
          // Never mutate the bundled system template: promote a fresh user copy
          // so the server identity survives restarts.
          final sourceName = workout.name;
          workout =
              duplicateWorkout(
                workout,
                newId: const Uuid().v4,
                now: DateTime.now(),
              ).copyWith(
                name: sourceName,
                subtitle: 'Mój trening',
                isSystem: false,
              );
          await _enqueueWorkoutUpsert(workout);
          final refreshed = [...state.workouts, workout]
            ..sort((a, b) => a.name.compareTo(b.name));
          state = state.copyWith(workouts: refreshed);
        } else if (!await _database.hasPendingSyncForWorkout(workout.id)) {
          // Older locally-created plans may predate the Outbox table.
          await _enqueueWorkoutUpsert(workout);
        }
      }

      final execution = WorkoutExecution(
        id: stableExecutionId,
        workoutLocalId: workout.id,
        workoutVersion: workout.executionVersion,
        performedAt: DateTime.now().toUtc(),
      );
      // A stable Outbox key makes retries safe against duplicate API records.
      final operationId = 'execution-$stableExecutionId';
      await _database.saveExecutionAndEnqueueSync(
        execution: execution,
        operationId: operationId,
        payload: {
          'operation_id': operationId,
          'entity_type': 'workout_execution',
          'entity_id': execution.id,
          'operation': 'UPSERT',
          'data': {
            'execution_local_id': execution.id,
            'workout_local_id': execution.workoutLocalId,
            'performed_at': execution.performedAt.toIso8601String(),
            'workout_version': execution.workoutVersion,
          },
        },
      );
    }

    final executions = await _database.getExecutions();
    state = state.copyWith(
      executions: executions,
      lastWorkoutId: workout.id,
      pendingSyncCount: await _database.pendingSyncCount(),
    );
    if (_api.isAuthenticated) {
      // The local history entry and outbox row are already committed. A
      // temporary network error must not make the user record the same workout
      // again; SyncCoordinator will retry when connectivity returns.
      try {
        await ref.read(syncCoordinatorProvider).synchronizePendingChanges();
      } catch (_) {
        // Keep the execution pending locally; do not duplicate it on retry.
      }
    }
  }

  Future<List<({String operationId, String workoutId, String workoutName})>>
  getWorkoutConflicts() async {
    final rows = await _database.getConflictSyncOperations();
    final conflicts =
        <({String operationId, String workoutId, String workoutName})>[];
    for (final row in rows) {
      try {
        final payload = jsonDecode(row.payload) as Map<String, dynamic>;
        if (payload['entity_type'] != 'workout_plan' ||
            (payload['operation'] as String? ?? 'UPSERT') != 'UPSERT') {
          continue;
        }
        final workoutId = payload['entity_id'] as String;
        final workout =
            state.workoutById(workoutId) ??
            await _database.getWorkout(workoutId);
        if (workout == null) continue;
        conflicts.add((
          operationId: row.id,
          workoutId: workoutId,
          workoutName: workout.name,
        ));
      } catch (_) {
        // Ignore malformed operations in the UI; retain them in the outbox for diagnostics.
      }
    }
    return conflicts;
  }

  /// Resolves an optimistic-concurrency conflict for a private workout.
  /// Keeping local reloads the remote active version as the new If-Match base;
  /// the same idempotency key is then retried. Discarding local accepts remote.
  Future<void> resolveWorkoutConflict(
    String operationId, {
    required bool keepLocal,
  }) async {
    final row = (await _database.getConflictSyncOperations())
        .where((item) => item.id == operationId)
        .firstOrNull;
    if (row == null) return;
    final payload = jsonDecode(row.payload) as Map<String, dynamic>;
    if (payload['entity_type'] != 'workout_plan' ||
        (payload['operation'] as String? ?? 'UPSERT') != 'UPSERT') {
      throw StateError('Ten konflikt nie dotyczy edycji planu treningowego.');
    }
    final localId = payload['entity_id'] as String;
    final local =
        state.workoutById(localId) ?? await _database.getWorkout(localId);
    if (local == null || local.serverId == null) {
      throw StateError('Nie można pobrać wersji serwerowej dla tego planu.');
    }
    final response = await _api.get<Map<String, dynamic>>(
      '/workouts/${local.serverId}',
    );
    final remote = WorkoutApiMapper.fromApi(_api.asJson(response.data));

    if (keepLocal) {
      final currentVersion = remote.activeServerVersion ?? remote.serverVersion;
      if (currentVersion == null) {
        throw StateError('Backend nie zwrócił aktywnej wersji planu.');
      }
      final updated = local.copyWith(
        serverVersion: currentVersion,
        activeServerVersion: currentVersion,
      );
      await _database.saveWorkout(updated);
      await _database.requeueSyncOperation(operationId);
      final workouts = state.workouts
          .map((item) => item.id == localId ? updated : item)
          .toList();
      state = state.copyWith(workouts: workouts);
      await ref.read(syncCoordinatorProvider).synchronizePendingChanges();
    } else {
      final replacement = remote.copyWith(id: localId);
      await _database.saveWorkout(replacement);
      await _database.removeSyncOperationsForWorkout(localId);
      final workouts = [
        ...state.workouts.where((item) => item.id != localId),
        replacement,
      ]..sort((a, b) => a.name.compareTo(b.name));
      state = state.copyWith(workouts: workouts);
    }
    await refreshPendingSyncCount();
  }

  Future<void> refreshPendingSyncCount() async {
    // SyncTransport persists server IDs and version numbers in SQLite. Reload
    // those rows into Riverpod as well, otherwise an immediate edit/completion
    // could still see a stale serverId == null and create a duplicate plan.
    final boards = await _database.getBoards();
    final workouts = await _database.getWorkouts();
    final executions = await _database.getExecutions();
    state = state.copyWith(
      boards: boards.isEmpty ? state.boards : boards,
      workouts: workouts,
      executions: executions,
      pendingSyncCount: await _database.pendingSyncCount(),
      conflictSyncCount: await _database.conflictSyncCount(),
    );
  }
}

final favoritePlansProvider = AsyncNotifierProvider<FavoritePlans, Set<String>>(
  FavoritePlans.new,
);

/// Local bookmarks use stable workout IDs and do not enter the sync queue.
class FavoritePlans extends AsyncNotifier<Set<String>> {
  Future<void> _pending = Future.value();

  @override
  Future<Set<String>> build() async {
    final stored = await ref
        .watch(databaseProvider)
        .getPreference(PreferenceKeys.favoriteWorkouts);
    if (stored == null) return {};
    return (jsonDecode(stored) as List<Object?>).whereType<String>().toSet();
  }

  /// Publishes a new selection only after the device has saved it.
  Future<void> toggle(String id) {
    // Serialize taps on different cards so one write never drops the previous one.
    final save = _pending.then((_) async {
      if (!ref.mounted) return;
      final next = {...await future};
      if (!next.add(id)) next.remove(id);
      await ref
          .read(databaseProvider)
          .setPreference(
            PreferenceKeys.favoriteWorkouts,
            jsonEncode(next.toList()),
          );
      if (ref.mounted) state = AsyncData(next);
    });
    _pending = save.catchError((Object _) {});
    return save;
  }
}
