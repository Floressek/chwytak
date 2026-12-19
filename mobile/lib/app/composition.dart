import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show Override, ProviderListenable, Refreshable;

import '../core/database/app_database.dart';
import '../core/database/database_provider.dart';
import '../core/network/mobile_api_client.dart';
import '../core/storage/preference_keys.dart';
import '../core/storage/preferences_store.dart';
import '../core/sync/sync_providers.dart';
import '../features/auth/application/auth_controller.dart';
import '../features/auth/data/drift_local_account_data.dart';
import '../features/auth/domain/auth_gateway.dart';
import '../features/boards/application/boards_providers.dart';
import '../features/boards/data/drift_board_repository.dart';
import '../features/history/application/history_providers.dart';
import '../features/history/data/drift_execution_repository.dart';
import '../features/history/data/execution_sync_handler.dart';
import '../features/media/application/video_providers.dart';
import '../features/media/data/r2_video_gateway.dart';
import '../features/workouts/application/runner_controller.dart';
import '../features/workouts/application/workouts_providers.dart';
import '../features/workouts/data/device_training_effects.dart';
import '../features/workouts/data/drift_session_repository.dart';
import '../features/workouts/data/drift_workout_repository.dart';
import '../features/workouts/data/workout_plan_sync_handler.dart';
import '../features/workouts/domain/training_effects.dart';

/// Binds every interface the features declare to its implementation. The
/// only place that knows about the database, the API client and features
/// at once. [trainingEffects] replaces sound, wake lock and vibration.
List<Override> appOverrides({
  required AppDatabase database,
  required MobileApiClient api,
  required AuthGateway auth,
  TrainingEffects Function()? trainingEffects,
}) => [
  appDatabaseProvider.overrideWithValue(database),
  mobileApiClientProvider.overrideWithValue(api),
  authGatewayProvider.overrideWithValue(auth),
  localAccountDataProvider.overrideWith(
    (ref) => DriftLocalAccountData(ref.watch(appDatabaseProvider)),
  ),
  boardRepositoryProvider.overrideWith(
    (ref) => DriftBoardRepository(
      ref.watch(appDatabaseProvider),
      ref.watch(mobileApiClientProvider),
    ),
  ),
  workoutRepositoryProvider.overrideWith(
    (ref) => DriftWorkoutRepository(
      ref.watch(appDatabaseProvider),
      ref.watch(mobileApiClientProvider),
    ),
  ),
  sessionRepositoryProvider.overrideWith(
    (ref) => DriftSessionRepository(ref.watch(appDatabaseProvider)),
  ),
  executionRepositoryProvider.overrideWith(
    (ref) => DriftExecutionRepository(
      ref.watch(appDatabaseProvider),
      ref.watch(mobileApiClientProvider),
    ),
  ),
  trainingEffectsProvider.overrideWith((ref) {
    if (trainingEffects != null) return trainingEffects();
    final device = DeviceTrainingEffects();
    ref.onDispose(device.dispose);
    return device;
  }),
  videoGatewayProvider.overrideWith(
    (ref) => R2VideoGateway(ref.watch(mobileApiClientProvider)),
  ),
  syncHandlersProvider.overrideWith((ref) {
    final database = ref.watch(appDatabaseProvider);
    final client = ref.watch(mobileApiClientProvider);
    return [
      WorkoutPlanSyncHandler(database, client),
      ExecutionSyncHandler(database, client),
    ];
  }),
];

/// Seeds bundled boards and plans, then waits for the first value of
/// everything the screens read, so the first frame shows data instead of a
/// spinner. Riverpod pauses providers nobody listens to, so each one gets a
/// listener for the container's lifetime.
Future<void> warmUp(ProviderContainer container) async {
  await container.read(boardRepositoryProvider).seedBuiltIns();
  await container.read(workoutRepositoryProvider).seedBuiltIns();
  Future<Object?> first<T>(
    ProviderListenable<AsyncValue<T>> provider,
    Refreshable<Future<T>> future,
  ) {
    container.listen(provider, (_, _) {});
    return container.read(future);
  }

  await Future.wait<Object?>([
    first(boardsProvider, boardsProvider.future),
    first(workoutsProvider, workoutsProvider.future),
    first(historyProvider, historyProvider.future),
    first(lastSessionProvider, lastSessionProvider.future),
    first(syncStatusProvider, syncStatusProvider.future),
    for (final key in const [
      PreferenceKeys.selectedBoardId,
      PreferenceKeys.lastWorkoutId,
      PreferenceKeys.themeMode,
      PreferenceKeys.accountProfile,
    ])
      first(preferenceProvider(key), preferenceProvider(key).future),
  ]);
}
