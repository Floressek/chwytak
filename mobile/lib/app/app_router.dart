import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/workouts',
                builder: (context, state) => const WorkoutListScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/boards',
                builder: (context, state) => const BoardsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/progress',
                builder: (context, state) => const HistoryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/boards/:id',
        builder: (context, state) =>
            BoardDetailScreen(boardId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/workouts/new',
        builder: (context, state) => const WorkoutEditorScreen(),
      ),
      GoRoute(
        path: '/workouts/:id/edit',
        builder: (context, state) =>
            WorkoutEditorScreen(workoutId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/workouts/:id',
        builder: (context, state) =>
            WorkoutDetailScreen(workoutId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/workouts/:id/run',
        builder: (context, state) => WorkoutRunnerScreen(
          workoutId: state.pathParameters['id']!,
          resumeSessionId: state.extra as String?,
        ),
      ),
    ],
  );
});
