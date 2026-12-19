/// Keys of the local preferences table. One registry prevents two features
/// from writing to the same key.
class PreferenceKeys {
  const PreferenceKeys._();

  static const selectedBoardId = 'selected_board_id';
  static const lastWorkoutId = 'last_workout_id';
  static const themeMode = 'theme_mode';
  static const favoriteWorkouts = 'favorite_workouts';
  static const trainingSound = 'training.sound';

  /// Unsaved editor state; a new plan uses the shared `new` slot.
  static String workoutEditorDraft(String? workoutId) =>
      'workout_editor_draft:${workoutId ?? 'new'}';
}
