import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_provider.dart';
import '../network/mobile_api_client.dart';
import 'outbox_dao.dart';
import 'sync_coordinator.dart';
import 'sync_operation.dart';

final outboxDaoProvider = Provider<OutboxDao>(
  (ref) => OutboxDao(ref.watch(appDatabaseProvider)),
);

/// One handler per synced entity type; the app's composition root registers
/// them, because core code never imports features.
final syncHandlersProvider = Provider<List<SyncHandler>>(
  (ref) => throw UnimplementedError('The app registers sync handlers'),
);

/// Connectivity events; tests run without the platform plugin.
final connectivityProvider = Provider<Connectivity?>((ref) => Connectivity());

final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  final api = ref.watch(mobileApiClientProvider);
  final coordinator = SyncCoordinator(
    outbox: ref.watch(outboxDaoProvider),
    handlers: ref.watch(syncHandlersProvider),
    isSignedIn: () => api.isAuthenticated,
    connectivity: ref.watch(connectivityProvider),
  );
  unawaited(coordinator.start());
  ref.onDispose(() => unawaited(coordinator.dispose()));
  return coordinator;
});

/// Live counts of queued operations.
final syncStatusProvider = StreamProvider<SyncStatus>(
  (ref) => ref.watch(outboxDaoProvider).watchStatus(),
);
