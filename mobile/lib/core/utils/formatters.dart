String formatClock(int seconds) {
  final safeSeconds = seconds < 0 ? 0 : seconds;
  final minutes = safeSeconds ~/ 60;
  final remainder = safeSeconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${remainder.toString().padLeft(2, '0')}';
}

String formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final remainingMinutes = minutes % 60;
  return remainingMinutes == 0
      ? '$hours godz.'
      : '$hours godz. $remainingMinutes min';
}

String levelLabel(String level) => switch (level) {
  'beginner' => 'Podstawowy',
  'intermediate' => 'Średniozaawansowany',
  'advanced' => 'Zaawansowany',
  _ => level,
};

String phaseLabel(String phase) => switch (phase) {
  'warmup' => 'Rozgrzewka',
  'hang' => 'Zwis',
  'repRest' => 'Odpoczynek',
  'setRest' => 'Przerwa między seriami',
  'exerciseRest' => 'Przerwa między ćwiczeniami',
  'completed' => 'Zakończono',
  _ => phase,
};
