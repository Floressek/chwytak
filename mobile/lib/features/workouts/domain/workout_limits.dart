/// Inclusive range of a whole-number workout parameter.
class IntRange {
  const IntRange(this.min, this.max);

  final int min;
  final int max;

  bool contains(int value) => value >= min && value <= max;
}

/// Parameter ranges the app accepts when a plan is created or edited. They
/// stay within the backend limits, which are wider.
class WorkoutLimits {
  const WorkoutLimits._();

  static const sets = IntRange(1, 20);
  static const reps = IntRange(1, 30);
  static const hangSeconds = IntRange(1, 60);
  static const repRestSeconds = IntRange(0, 600);
  static const setRestSeconds = IntRange(0, 1800);
  static const warmupSeconds = IntRange(0, 3600);

  /// Optional added load in kilograms; an empty field means no extra weight.
  static const maxLoadKg = 300;

  /// Backend limits for a whole plan definition.
  static const maxTotalSets = 100;
  static const maxNameLength = 160;

  /// Backend limit for plan and exercise descriptions.
  static const maxDescriptionLength = 2000;
}
