import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/sync/sync_providers.dart';
import '../domain/session_repository.dart';
import '../domain/workout.dart';
import '../domain/workout_catalog.dart';
import '../domain/workout_repository.dart';
import '../domain/workout_session.dart';

/// Provided by the app's composition root.
final workoutRepositoryProvider = Provider<WorkoutRepository>(
  (ref) => throw UnimplementedError('The app provides the workout repository'),
);

/// Provided by the app's composition root.
final sessionRepositoryProvider = Provider<SessionRepository>(
  (ref) => throw UnimplementedError('The app provides the session repository'),
);

/// All plans, sorted by name.
final workoutsProvider = StreamProvider<List<WorkoutTemplate>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchAll(),
);

/// The plan opened most recently, if it still exists.
final lastWorkoutProvider = Provider<WorkoutTemplate?>((ref) {
  final id = ref.watch(preferenceProvider(PreferenceKeys.lastWorkoutId)).value;
  if (id == null) return null;
  return (ref.watch(workoutsProvider).value ?? const []).byId(id);
});

/// The most recently started session, finished or not.
final lastSessionProvider = StreamProvider<WorkoutSession?>(
  (ref) => ref.watch(sessionRepositoryProvider).watchLast(),
);

final workoutsControllerProvider = Provider<WorkoutsController>(
  (ref) => WorkoutsController(ref),
);

/// Plan changes. Each write is stored locally first; queued uploads then
/// start in the background.
class WorkoutsController {
  WorkoutsController(this._ref);

  final Ref _ref;

  WorkoutRepository get _repository => _ref.read(workoutRepositoryProvider);

  void _pushInBackground() => unawaited(
    _ref
        .read(syncCoordinatorProvider)
        .synchronizePendingChanges()
        .catchError((Object _) {}),
  );

  Future<void> save(WorkoutTemplate plan) async {
    await _repository.save(plan);
    _pushInBackground();
  }

  /// Saves a private copy of [planId] and returns it.
  Future<WorkoutTemplate?> copy(String planId) async {
    final source = await _repository.getById(planId);
    if (source == null) return null;
    final copy = duplicateWorkout(
      source,
      newId: const Uuid().v4,
      now: DateTime.now(),
    );
    await save(copy);
    return copy;
  }

  /// Deletes a private plan; shared plans cannot be deleted here.
  Future<void> delete(String planId) async {
    final plan = await _repository.getById(planId);
    if (plan == null || plan.isSystem) return;
    await _repository.delete(plan);
    _pushInBackground();
  }

  Future<void> select(String planId) => _ref
      .read(preferencesStoreProvider)
      .set(PreferenceKeys.lastWorkoutId, planId);

  Future<List<WorkoutConflict>> conflicts() => _repository.conflicts();

  Future<void> resolveConflict(
    String operationId, {
    required bool keepLocal,
  }) async {
    await _repository.resolveConflict(operationId, keepLocal: keepLocal);
    if (keepLocal) {
      await _ref.read(syncCoordinatorProvider).synchronizePendingChanges();
    }
  }
}

final favoritePlansProvider = AsyncNotifierProvider<FavoritePlans, Set<String>>(
  FavoritePlans.new,
);

/// Local bookmarks use stable plan IDs and do not enter the sync queue.
class FavoritePlans extends AsyncNotifier<Set<String>> {
  Future<void> _pending = Future.value();

  @override
  Future<Set<String>> build() async {
    final stored = await ref
        .watch(preferencesStoreProvider)
        .get(PreferenceKeys.favoriteWorkouts);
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
          .read(preferencesStoreProvider)
          .set(PreferenceKeys.favoriteWorkouts, jsonEncode(next.toList()));
      if (ref.mounted) state = AsyncData(next);
    });
    _pending = save.catchError((Object _) {});
    return save;
  }
}
