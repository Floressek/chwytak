String formatClock(int seconds) {
  final safeSeconds = seconds < 0 ? 0 : seconds;
  final minutes = safeSeconds ~/ 60;
  final remainder = safeSeconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${remainder.toString().padLeft(2, '0')}';
}

/// Uses Polish count forms, including the exception for 12–14.
String countLabel(int n, String one, String few, String many) {
  final plural =
      n % 10 >= 2 && n % 10 <= 4 && !(n % 100 >= 12 && n % 100 <= 14);
  return '$n ${n == 1
      ? one
      : plural
      ? few
      : many}';
}

String setsLabel(int count) => countLabel(count, 'seria', 'serie', 'serii');
