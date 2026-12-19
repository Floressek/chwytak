import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/user_message.dart';
import '../../../core/network/mobile_api_client.dart';
import '../../../core/sync/sync_providers.dart';
import '../../boards/application/boards_providers.dart';
import '../../history/application/history_providers.dart';
import '../../workouts/application/workouts_providers.dart';

/// True while a full synchronization runs.
final syncControllerProvider = NotifierProvider<SyncController, bool>(
  SyncController.new,
);

/// Downloads server data and sends queued changes.
class SyncController extends Notifier<bool> {
  @override
  bool build() => false;

  /// Sends queued changes, then refreshes boards, plans and history. Whatever
  /// succeeds is stored; afterwards a [PartialSyncFailure] names what failed.
  Future<void> synchronize() async {
    final api = ref.read(mobileApiClientProvider);
    if (!api.isAuthenticated || state) return;
    state = true;
    final failures = <String, Object>{};
    void collect(String part, List<Object> errors) {
      if (errors.isNotEmpty) failures.putIfAbsent(part, () => errors.first);
    }

    try {
      // Sending first lets a change whose response was lost claim its server
      // row before a download could add that row as a second copy.
      try {
        await ref.read(syncCoordinatorProvider).synchronizePendingChanges();
      } catch (error) {
        collect('wysyłanie zmian', [error]);
      }
      collect(
        'chwytotablice',
        await ref.read(boardRepositoryProvider).refreshFromApi(),
      );
      // History refers to plans, so plans come first.
      collect(
        'treningi',
        await ref.read(workoutRepositoryProvider).refreshFromApi(),
      );
      collect(
        'historia',
        await ref.read(executionRepositoryProvider).refreshFromApi(),
      );
    } finally {
      if (ref.mounted) state = false;
    }
    if (failures.isNotEmpty) throw PartialSyncFailure(failures);
  }

  /// Gives operations the API rejected another try.
  Future<void> retryFailed() async {
    await ref.read(outboxDaoProvider).requeueFailed();
    await ref.read(syncCoordinatorProvider).synchronizePendingChanges();
  }

  /// Drops rejected operations; their changes stay on this device only.
  Future<void> discardFailed() => ref.read(outboxDaoProvider).discardFailed();
}
