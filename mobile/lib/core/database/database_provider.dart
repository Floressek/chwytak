import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

/// The open local database; the app's composition root provides it.
final appDatabaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('The app provides the database'),
);
