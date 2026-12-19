import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/sync/sync_providers.dart';
import '../../sync/application/sync_controller.dart';
import '../../workouts/application/workouts_providers.dart';
import '../domain/account_profile.dart';
import '../domain/auth_gateway.dart';

/// Provided by the app's composition root.
final authGatewayProvider = Provider<AuthGateway>(
  (ref) => throw UnimplementedError('The app provides the auth gateway'),
);

/// Provided by the app's composition root.
final localAccountDataProvider = Provider<LocalAccountData>(
  (ref) => throw UnimplementedError('The app provides account data cleanup'),
);

/// What signing in did besides starting the session.
typedef SignInOutcome = ({bool removedOtherAccount, Object? syncError});

/// True while the user is signed in to the API.
final authControllerProvider = NotifierProvider<AuthController, bool>(
  AuthController.new,
);

/// The Google profile of the signed-in account; null while signed out and
/// for a session that started before the app stored profiles.
final accountProfileProvider = Provider<AccountProfile?>((ref) {
  if (!ref.watch(authControllerProvider)) return null;
  return AccountProfile.tryDecode(
    ref.watch(preferenceProvider(PreferenceKeys.accountProfile)).value,
  );
});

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

  /// Signs in, binds the local data to the account and stores its Google
  /// profile, then downloads data and sends changes made while signed out.
  /// Data left by another account is removed before anything is sent. A
  /// failed synchronization does not undo the sign-in; it is returned instead.
  Future<SignInOutcome> signIn() async {
    final gateway = ref.read(authGatewayProvider);
    final removed = await ref.read(syncCoordinatorProvider).hold(() async {
      final profile = await gateway.signInWithGoogle();
      try {
        final removed = await _bind(gateway.accountId);
        // After binding, which removes another account's profile with its data.
        await ref
            .read(preferencesStoreProvider)
            .set(PreferenceKeys.accountProfile, profile.encode());
        return removed;
      } catch (_) {
        // Unbound data must not be sent to this account later.
        await gateway.signOut();
        rethrow;
      }
    });
    state = true;
    try {
      await ref.read(syncControllerProvider.notifier).synchronize();
      return (removedOtherAccount: removed, syncError: null);
    } catch (error) {
      return (removedOtherAccount: removed, syncError: error);
    }
  }

  /// Binds a session restored at startup like [signIn] does, before the first
  /// synchronization. After an offline start the account is not known yet.
  /// A binding that cannot be stored ends the session instead of failing
  /// the start.
  Future<void> bindRestoredSession() async {
    final gateway = ref.read(authGatewayProvider);
    await ref.read(syncCoordinatorProvider).hold(() async {
      try {
        await _bind(gateway.accountId);
      } catch (_) {
        // Unbound data must not be sent; the user signs in again.
        await gateway.signOut();
      }
    });
  }

  Future<bool> _bind(String? accountId) async {
    // The backend always issues a `sub`; without one the data stays.
    if (accountId == null) return false;
    final removed = await ref.read(localAccountDataProvider).bindTo(accountId);
    if (removed) ref.invalidate(favoritePlansProvider);
    return removed;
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
