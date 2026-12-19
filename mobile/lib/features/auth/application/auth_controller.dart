import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/sync/sync_providers.dart';
import '../../sync/application/sync_controller.dart';
import '../../workouts/application/workouts_providers.dart';
import '../domain/auth_gateway.dart';

/// Provided by the app's composition root.
final authGatewayProvider = Provider<AuthGateway>(
  (ref) => throw UnimplementedError('The app provides the auth gateway'),
);

/// Provided by the app's composition root.
final localAccountDataProvider = Provider<LocalAccountData>(
  (ref) => throw UnimplementedError('The app provides account data cleanup'),
);

/// True while the user is signed in to the API.
final authControllerProvider = NotifierProvider<AuthController, bool>(
  AuthController.new,
);

class AuthController extends Notifier<bool> {
  @override
  bool build() {
    final gateway = ref.watch(authGatewayProvider);
    final subscription = gateway.sessionChanges.listen((signedIn) {
      if (ref.mounted) state = signedIn;
    });
    ref.onDispose(subscription.cancel);
    return gateway.isSignedIn;
  }

  /// Signs in, then downloads data and sends changes made before signing in;
  /// plans created locally join the account that signs in.
  Future<void> signIn() async {
    await ref.read(authGatewayProvider).signInWithGoogle();
    state = true;
    try {
      await ref.read(syncControllerProvider.notifier).synchronize();
    } catch (error) {
      throw StateError(
        'Zalogowano poprawnie, ale synchronizacja nie zakończyła się w pełni: $error',
      );
    }
  }

  /// Changes that have not reached the server and would be lost on sign-out.
  Future<int> unsyncedChanges() async =>
      (await ref.read(outboxDaoProvider).status()).unsynced;

  /// Ends the session and removes this account's data from the device.
  /// Returns whether the backend revoked the session; offline it expires on
  /// its own, and the local data is removed either way.
  Future<bool> signOut() async {
    final revoked = await ref.read(authGatewayProvider).signOut();
    // An upload already in flight could store its result after the wipe.
    await ref.read(syncCoordinatorProvider).idle();
    await ref.read(localAccountDataProvider).clear();
    ref.invalidate(favoritePlansProvider);
    state = false;
    return revoked;
  }
}
