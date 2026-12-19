import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/routing/app_routes.dart';
import '../features/boards/presentation/board_detail_screen.dart';
import '../features/boards/presentation/boards_screen.dart';
import '../features/history/presentation/history_screen.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/profile/presentation/profile_screen.dart';
import '../features/workouts/presentation/workout_detail_screen.dart';
import '../features/workouts/presentation/workout_editor_screen.dart';
import '../features/workouts/presentation/workout_list_screen.dart';
import '../features/workouts/presentation/workout_runner_screen.dart';
import 'app_shell.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: AppRoutes.home,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.home,
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.workouts,
                builder: (context, state) => const WorkoutListScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.boards,
                builder: (context, state) => const BoardsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.progress,
                builder: (context, state) => const HistoryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: AppRoutes.profile,
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.boardDetail,
        builder: (context, state) => BoardDetailScreen(
          boardId: state.pathParameters[AppRoutes.idParam]!,
        ),
      ),
      GoRoute(
        path: AppRoutes.newWorkout,
        builder: (context, state) => const WorkoutEditorScreen(),
      ),
      GoRoute(
        path: AppRoutes.workoutEdit,
        builder: (context, state) => WorkoutEditorScreen(
          workoutId: state.pathParameters[AppRoutes.idParam]!,
        ),
      ),
      GoRoute(
        path: AppRoutes.workoutDetail,
        builder: (context, state) => WorkoutDetailScreen(
          workoutId: state.pathParameters[AppRoutes.idParam]!,
        ),
      ),
      GoRoute(
        path: AppRoutes.workoutRun,
        builder: (context, state) => WorkoutRunnerScreen(
          workoutId: state.pathParameters[AppRoutes.idParam]!,
          resumeSessionId: state.extra as String?,
        ),
      ),
    ],
  );
});
