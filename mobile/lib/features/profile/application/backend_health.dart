import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/backend_health_service.dart';

export '../../../core/network/backend_health_service.dart'
    show BackendHealthResult;

final backendHealthServiceProvider = Provider<BackendHealthService>(
  (ref) => BackendHealthService(),
);
