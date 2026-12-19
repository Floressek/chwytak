import '../domain/hold_assignment.dart';
import '../domain/workout.dart';
import '../domain/workout_session.dart';

/// Polish display names for workout values, shared by every workout screen.
String levelLabel(WorkoutLevel? level) => switch (level) {
  null => 'Nie określono',
  WorkoutLevel.beginner => 'Podstawowy',
  WorkoutLevel.intermediate => 'Średniozaawansowany',
  WorkoutLevel.advanced => 'Zaawansowany',
};

String phaseLabel(WorkoutPhase phase) => switch (phase) {
  WorkoutPhase.warmup => 'Rozgrzewka',
  WorkoutPhase.hang => 'Zwis',
  WorkoutPhase.repRest => 'Odpoczynek',
  WorkoutPhase.setRest => 'Przerwa między seriami',
  WorkoutPhase.exerciseRest => 'Przerwa między ćwiczeniami',
  WorkoutPhase.completed => 'Zakończono',
};

String fingerLabel(ClimbingFinger finger) => switch (finger) {
  ClimbingFinger.thumb => 'kciuk',
  ClimbingFinger.indexFinger => 'wskazujący',
  ClimbingFinger.middle => 'środkowy',
  ClimbingFinger.ring => 'serdeczny',
  ClimbingFinger.little => 'mały',
};

/// Grip techniques offered by the editor, keyed by the value stored in a plan.
const gripTechniqueLabels = <String, String>{
  'open_hand': 'Otwarty chwyt (open hand)',
  'half_crimp': 'Half crimp',
  'full_crimp': 'Full crimp',
  'three_finger_drag': 'Trzy palce (drag)',
  'two_finger_pocket': 'Dwa palce – kieszonka',
};
