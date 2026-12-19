import 'package:material_ui/material_ui.dart';

import '../features/boards/domain/board.dart';
import '../features/history/domain/workout_execution.dart';
import '../features/workouts/domain/workout.dart';

class AppState {
  const AppState({
    required this.boards,
    required this.workouts,
    required this.executions,
    required this.selectedBoardId,
    required this.lastWorkoutId,
    required this.themeMode,
    required this.pendingSyncCount,
    required this.conflictSyncCount,
    required this.isAuthenticated,
    this.isRefreshing = false,
  });

  final List<BoardDefinition> boards;
  final List<WorkoutTemplate> workouts;
  final List<WorkoutExecution> executions;
  final String selectedBoardId;
  final String? lastWorkoutId;
  final ThemeMode themeMode;
  final int pendingSyncCount;
  final int conflictSyncCount;
  final bool isAuthenticated;
  final bool isRefreshing;

  WorkoutTemplate? get lastWorkout =>
      lastWorkoutId == null ? null : workoutById(lastWorkoutId!);

  List<WorkoutExecution> get history =>
      executions.toList()
        ..sort((a, b) => b.performedAt.compareTo(a.performedAt));

  BoardDefinition? boardById(String id) {
    for (final board in boards) {
      if (board.id == id) return board;
    }
    return null;
  }

  WorkoutTemplate? workoutById(String id) {
    for (final workout in workouts) {
      if (workout.id == id) return workout;
    }
    return null;
  }

  AppState copyWith({
    List<BoardDefinition>? boards,
    List<WorkoutTemplate>? workouts,
    List<WorkoutExecution>? executions,
    String? selectedBoardId,
    String? lastWorkoutId,
    bool clearLastWorkoutId = false,
    ThemeMode? themeMode,
    int? pendingSyncCount,
    int? conflictSyncCount,
    bool? isAuthenticated,
    bool? isRefreshing,
  }) => AppState(
    boards: boards ?? this.boards,
    workouts: workouts ?? this.workouts,
    executions: executions ?? this.executions,
    selectedBoardId: selectedBoardId ?? this.selectedBoardId,
    lastWorkoutId: clearLastWorkoutId
        ? null
        : (lastWorkoutId ?? this.lastWorkoutId),
    themeMode: themeMode ?? this.themeMode,
    pendingSyncCount: pendingSyncCount ?? this.pendingSyncCount,
    conflictSyncCount: conflictSyncCount ?? this.conflictSyncCount,
    isAuthenticated: isAuthenticated ?? this.isAuthenticated,
    isRefreshing: isRefreshing ?? this.isRefreshing,
  );
}

class InitialAppData {
  const InitialAppData({
    required this.boards,
    required this.workouts,
    required this.executions,
    required this.pendingSyncCount,
    required this.conflictSyncCount,
    required this.selectedBoardId,
    required this.lastWorkoutId,
    required this.themeMode,
    required this.isAuthenticated,
  });

  final List<BoardDefinition> boards;
  final List<WorkoutTemplate> workouts;
  final List<WorkoutExecution> executions;
  final int pendingSyncCount;
  final int conflictSyncCount;
  final String selectedBoardId;
  final String? lastWorkoutId;
  final ThemeMode themeMode;
  final bool isAuthenticated;
}
