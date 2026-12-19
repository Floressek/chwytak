/// Keys of the local preferences table. One registry prevents two features
/// from writing to the same key.
class PreferenceKeys {
  const PreferenceKeys._();

  // Device settings, kept after signing out.
  static const selectedBoardId = 'selected_board_id';
  static const themeMode = 'theme_mode';
  static const trainingSound = 'training.sound';

  // One account's data, removed when the user signs out.
  static const accountId = 'account_id';
  static const lastWorkoutId = 'last_workout_id';
  static const favoriteWorkouts = 'favorite_workouts';
  static const workoutEditorDraftPrefix = 'workout_editor_draft:';

  /// Unsaved editor state; a new plan uses the shared `new` slot.
  static String workoutEditorDraft(String? workoutId) =>
      '$workoutEditorDraftPrefix${workoutId ?? 'new'}';

  /// Exact keys of account data; drafts are matched by their prefix.
  static const userScoped = [accountId, lastWorkoutId, favoriteWorkouts];
}
