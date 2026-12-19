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
  static const accountProfile = 'account_profile';
  static const lastWorkoutId = 'last_workout_id';
  static const favoriteWorkouts = 'favorite_workouts';
  static const workoutEditorDraftPrefix = 'workout_editor_draft:';
  static const bundledPlanCopyPrefix = 'bundled_plan_copy:';

  /// Unsaved editor state; a new plan uses the shared `new` slot.
  static String workoutEditorDraft(String? workoutId) =>
      '$workoutEditorDraftPrefix${workoutId ?? 'new'}';

  /// The private copy that holds the history of a bundled plan.
  static String bundledPlanCopy(String bundledPlanId) =>
      '$bundledPlanCopyPrefix$bundledPlanId';

  /// Exact keys of account data; keys with [userScopedPrefixes] are too.
  static const userScopedPrefixes = [
    workoutEditorDraftPrefix,
    bundledPlanCopyPrefix,
  ];

  /// Exact keys of account data.
  static const userScoped = [
    accountId,
    accountProfile,
    lastWorkoutId,
    favoriteWorkouts,
  ];
}
