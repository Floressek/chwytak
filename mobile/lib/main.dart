import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_state.dart';
import 'app/chwytak_app.dart';
import 'app/providers.dart';
import 'core/database/app_database.dart';
import 'core/network/mobile_api_client.dart';
import 'core/storage/preference_keys.dart';
import 'features/auth/auth_gateway.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pl_PL');

  final database = AppDatabase();
  await database.seedAndRefreshBuiltIns();

  final api = MobileApiClient();
  final auth = GoogleAuthGateway(api);
  final isAuthenticated = await auth.restoreSession();

  final boards = await database.getBoards();
  final workouts = await database.getWorkouts();
  final executions = await database.getExecutions();
  final savedBoardId = await database.getPreference(
    PreferenceKeys.selectedBoardId,
  );
  final selectedBoardId = boards.any((board) => board.id == savedBoardId)
      ? savedBoardId!
      : (boards.isEmpty ? '' : boards.first.id);
  final savedLastWorkoutId = await database.getPreference(
    PreferenceKeys.lastWorkoutId,
  );
  final lastWorkoutId =
      workouts.any((workout) => workout.id == savedLastWorkoutId)
      ? savedLastWorkoutId
      : null;
  final savedThemeMode = await database.getPreference(PreferenceKeys.themeMode);
  final themeMode = ThemeMode.values.firstWhere(
    (mode) => mode.name == savedThemeMode,
    orElse: () => ThemeMode.system,
  );

  final initialData = InitialAppData(
    boards: boards,
    workouts: workouts,
    executions: executions,
    pendingSyncCount: await database.pendingSyncCount(),
    conflictSyncCount: await database.conflictSyncCount(),
    selectedBoardId: selectedBoardId,
    lastWorkoutId: lastWorkoutId,
    themeMode: themeMode,
    isAuthenticated: isAuthenticated,
  );

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(database),
        initialAppDataProvider.overrideWithValue(initialData),
        mobileApiClientProvider.overrideWithValue(api),
        authGatewayProvider.overrideWithValue(auth),
      ],
      child: const ChwytakApp(),
    ),
  );
}
