import 'hold_assignment.dart';
import 'workout.dart';
import 'workout_limits.dart';
import 'workout_session.dart';

/// Returns a hand that uses more than one of [assignments], or null. The API
/// accepts one hold per hand in a set; two pockets need one hand each.
Hand? handWithSeveralHolds(Iterable<HoldAssignment> assignments) {
  for (final hand in Hand.values) {
    final used = assignments.where((item) => item.forHand(hand).enabled);
    if (used.length > 1) return hand;
  }
  return null;
}

/// Result of reading the optional added-load field.
typedef LoadInput = ({bool isValid, double? kg});

/// Parses the added load. Empty text means no extra weight; `,` is accepted
/// as the decimal separator and values outside the limits are invalid.
LoadInput parseLoadKg(String text) {
  final normalized = text.trim().replaceAll(',', '.');
  if (normalized.isEmpty) return (isValid: true, kg: null);
  final value = double.tryParse(normalized);
  if (value == null ||
      !value.isFinite ||
      value < 0 ||
      value > WorkoutLimits.maxLoadKg) {
    return (isValid: false, kg: null);
  }
  return (isValid: true, kg: value);
}

/// True when a plan or exercise name fits the server limit after trimming.
bool isValidName(String name) {
  final trimmed = name.trim();
  return trimmed.isNotEmpty && trimmed.length <= WorkoutLimits.maxNameLength;
}

/// True when a plan or exercise description fits the server limit.
bool isValidDescription(String description) =>
    description.trim().length <= WorkoutLimits.maxDescriptionLength;

/// True when [session] belongs to [plan] and points at one of its exercises.
bool sessionFitsPlan(WorkoutSession session, WorkoutTemplate plan) =>
    session.templateId == plan.id &&
    session.exerciseIndex >= 0 &&
    session.exerciseIndex < plan.exercises.length;

/// An interrupted session that is still running and can continue on [plan].
bool canResumeSession(WorkoutSession session, WorkoutTemplate plan) =>
    session.status == SessionStatus.active && sessionFitsPlan(session, plan);
