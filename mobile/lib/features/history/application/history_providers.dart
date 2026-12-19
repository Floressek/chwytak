import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/sync/sync_providers.dart';
import '../../workouts/application/workouts_providers.dart';
import '../../workouts/domain/workout.dart';
import '../../workouts/domain/workout_catalog.dart';
import '../../workouts/domain/workout_rules.dart';
import '../domain/execution_repository.dart';
import '../domain/workout_execution.dart';

/// Provided by the app's composition root.
final executionRepositoryProvider = Provider<ExecutionRepository>(
  (ref) =>
      throw UnimplementedError('The app provides the execution repository'),
);

/// Recorded workouts, newest first.
final historyProvider = StreamProvider<List<WorkoutExecution>>(
  (ref) => ref.watch(executionRepositoryProvider).watchAll(),
);

final historyControllerProvider = Provider<HistoryController>(
  (ref) => HistoryController(ref),
);

class HistoryController {
  HistoryController(this._ref);

  final Ref _ref;

  /// Records a finished workout under [executionId], the session's ID, so a
  /// retry after a crash cannot add a second entry. The entry and its upload
  /// are stored before any network call; the upload then runs in the
  /// background.
  Future<void> recordWorkout(
    String planId, {
    required String executionId,
  }) async {
    final executions = _ref.read(executionRepositoryProvider);
    final plans = _ref.read(workoutRepositoryProvider);
    final existing = await executions.getById(executionId);
    var planIdUsed = existing?.workoutLocalId;
    if (existing == null) {
      var plan = await plans.getById(planId);
      if (plan == null || plan.exercises.isEmpty) return;
      if (plan.serverId == null) {
        if (plan.isSystem) plan = await _privateCopyOf(plan);
        if (plan.serverId == null && !await plans.hasUnsyncedChanges(plan.id)) {
          // A plan whose earlier upload was discarded must be queued again.
          await plans.save(plan);
        }
      }
      await executions.record(
        WorkoutExecution(
          id: executionId,
          workoutLocalId: plan.id,
          workoutVersion: plan.executionVersion,
          performedAt: DateTime.now().toUtc(),
        ),
      );
      planIdUsed = plan.id;
    }
    await _ref
        .read(preferencesStoreProvider)
        .set(PreferenceKeys.lastWorkoutId, planIdUsed!);
    unawaited(
      _ref
          .read(syncCoordinatorProvider)
          .synchronizePendingChanges()
          .catchError((Object _) {}),
    );
  }

  /// History needs a server plan. A bundled plan has none, so its history
  /// goes to a private copy, made once and reused while it still trains the
  /// same way.
  Future<WorkoutTemplate> _privateCopyOf(WorkoutTemplate bundled) async {
    final plans = _ref.read(workoutRepositoryProvider);
    final preferences = _ref.read(preferencesStoreProvider);
    final key = PreferenceKeys.bundledPlanCopy(bundled.id);
    final earlierId = await preferences.get(key);
    final earlier = earlierId == null ? null : await plans.getById(earlierId);
    if (earlier != null && sameTraining(earlier, bundled)) return earlier;
    final copy = duplicateWorkout(
      bundled,
      newId: const Uuid().v4,
      now: DateTime.now(),
    ).copyWith(name: bundled.name, subtitle: 'Mój trening');
    await plans.save(copy);
    await preferences.set(key, copy.id);
    return copy;
  }
}
