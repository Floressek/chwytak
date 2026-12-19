import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The current UTC time; tests replace it to control time.
final clockProvider = Provider<DateTime Function()>(
  (ref) =>
      () => DateTime.now().toUtc(),
);
