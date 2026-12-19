import 'package:freezed_annotation/freezed_annotation.dart';

part 'hold_assignment.freezed.dart';
part 'hold_assignment.g.dart';

enum ClimbingFinger { thumb, indexFinger, middle, ring, little }

enum Hand { left, right }

/// How one hand uses one hold: whether it holds it and with which fingers.
@freezed
abstract class HandGripConfiguration with _$HandGripConfiguration {
  const factory HandGripConfiguration({
    @Default(true) bool enabled,
    @Default(<ClimbingFinger>[]) List<ClimbingFinger> fingers,
  }) = _HandGripConfiguration;

  const HandGripConfiguration._();

  factory HandGripConfiguration.fromJson(Map<String, dynamic> json) =>
      _$HandGripConfigurationFromJson(json);

  /// An unused hand needs nothing; a used hand needs at least one finger.
  bool get isComplete => !enabled || fingers.isNotEmpty;
}

/// Left- and right-hand settings for one hold, stored per hold and exercise.
@freezed
abstract class HoldAssignment with _$HoldAssignment {
  const factory HoldAssignment({
    required String holdId,
    @Default(HandGripConfiguration()) HandGripConfiguration leftHand,
    @Default(HandGripConfiguration()) HandGripConfiguration rightHand,
  }) = _HoldAssignment;

  const HoldAssignment._();

  /// Both hands enabled with no fingers chosen yet, so the user must pick them.
  factory HoldAssignment.empty(String holdId) => HoldAssignment(holdId: holdId);

  factory HoldAssignment.fromJson(Map<String, dynamic> json) =>
      _$HoldAssignmentFromJson(json);

  HandGripConfiguration forHand(Hand hand) =>
      hand == Hand.left ? leftHand : rightHand;

  HoldAssignment withHand(Hand hand, HandGripConfiguration configuration) =>
      hand == Hand.left
      ? copyWith(leftHand: configuration)
      : copyWith(rightHand: configuration);

  bool get usesAnyHand => leftHand.enabled || rightHand.enabled;

  /// Ready to train: some hand holds it and every holding hand has fingers.
  bool get isComplete =>
      usesAnyHand && leftHand.isComplete && rightHand.isComplete;
}
