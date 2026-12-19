import '../../domain/workout_draft.dart';
import '../../domain/workout_limits.dart';
import '../../domain/workout_rules.dart';

/// What the editor tells the user about a draft it cannot save.
String draftIssueMessage(DraftIssue issue) {
  final exercise = 'Ćwiczenie ${(issue.exercise ?? 0) + 1}';
  final set = issue.sets.isEmpty ? '' : ', seria ${issue.sets.first + 1}';
  String range(IntRange limits, String label) =>
      '$exercise: sprawdź $label (${limits.min}–${limits.max}).';
  return switch (issue.kind) {
    DraftIssueKind.name =>
      '$exercise: podaj nazwę do ${WorkoutLimits.maxNameLength} znaków.',
    DraftIssueKind.description =>
      '$exercise: opis może mieć najwyżej '
          '${WorkoutLimits.maxDescriptionLength} znaków.',
    DraftIssueKind.sets => range(WorkoutLimits.sets, 'liczbę serii'),
    DraftIssueKind.reps => range(WorkoutLimits.reps, 'liczbę powtórzeń'),
    DraftIssueKind.hang => range(WorkoutLimits.hangSeconds, 'czas zwisu'),
    DraftIssueKind.repRest => range(
      WorkoutLimits.repRestSeconds,
      'odpoczynek między powtórzeniami',
    ),
    DraftIssueKind.setRest => range(
      WorkoutLimits.setRestSeconds,
      'odpoczynek między seriami',
    ),
    DraftIssueKind.load || DraftIssueKind.setLoad =>
      '$exercise$set: obciążenie musi mieścić się w zakresie '
          '0–${WorkoutLimits.maxLoadKg} kg.',
    DraftIssueKind.setHolds =>
      '$exercise: wybierz chwyty dla serii '
          '${issue.sets.map((index) => index + 1).join(', ')}.',
    DraftIssueKind.holds => '$exercise: wybierz co najmniej jeden chwyt.',
    DraftIssueKind.hand =>
      '$exercise: dla każdego chwytu włącz lewą lub prawą rękę.',
    DraftIssueKind.fingers =>
      '$exercise: wybierz palce dla każdej aktywnej ręki.',
    DraftIssueKind.severalHoldsPerHand =>
      '$exercise$set: wybierz najwyżej jeden chwyt na każdą rękę.',
    DraftIssueKind.warmup =>
      'Rozgrzewka musi trwać od ${WorkoutLimits.warmupSeconds.min} do '
          '${WorkoutLimits.warmupSeconds.max} sekund.',
    DraftIssueKind.tooManySets =>
      'Plan może mieć łącznie najwyżej ${WorkoutLimits.maxTotalSets} serii.',
    DraftIssueKind.board => 'Wybierz chwytotablicę.',
  };
}

String? validateWholeNumber(String? value, IntRange limits) {
  final parsed = value == null ? null : int.tryParse(value);
  return parsed == null || !limits.contains(parsed)
      ? 'Wpisz wartość od ${limits.min} do ${limits.max}'
      : null;
}

String? validateName(String? value, {required String missing}) {
  if (isValidName(value ?? '')) return null;
  return (value ?? '').trim().isEmpty
      ? missing
      : 'Nazwa może mieć najwyżej ${WorkoutLimits.maxNameLength} znaków';
}

String? validateDescription(String? value) => isValidDescription(value ?? '')
    ? null
    : 'Opis może mieć najwyżej ${WorkoutLimits.maxDescriptionLength} znaków';

String? validateLoad(String? value) => parseLoadKg(value ?? '').isValid
    ? null
    : 'Podaj obciążenie od 0 do ${WorkoutLimits.maxLoadKg} kg.';
