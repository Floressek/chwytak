import 'dart:async';

import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/storage/preference_keys.dart';
import 'package:chwytak/core/storage/preferences_store.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/features/auth/application/auth_controller.dart';
import 'package:chwytak/features/auth/domain/account_profile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  late AppDatabase db;
  late FakeBackend backend;
  late ApiAuthGateway gateway;
  late ProviderContainer container;

  final previous = AccountProfile(
    email: 'previous@example.com',
    displayName: 'Previous Climber',
  );

  Future<void> open() async {
    final api = fakeClient(backend);
    await api.initialize();
    gateway = ApiAuthGateway(api);
    container = ProviderContainer(
      overrides: [
        ...appOverrides(database: db, api: api, auth: gateway),
        connectivityProvider.overrideWithValue(null),
      ],
      retry: (_, _) => null,
    );
    await warmUp(container);
  }

  /// The profile shown once one matching [matches] reaches the provider.
  Future<AccountProfile?> shownProfile(bool Function(AccountProfile?) matches) {
    final shown = Completer<AccountProfile?>();
    final subscription = container.listen(accountProfileProvider, (_, next) {
      if (matches(next) && !shown.isCompleted) shown.complete(next);
    }, fireImmediately: true);
    return shown.future
        .timeout(const Duration(seconds: 2))
        .whenComplete(subscription.close);
  }

  Future<String?> stored() =>
      PreferencesStore(db).get(PreferenceKeys.accountProfile);

  setUp(() {
    db = memoryDatabase();
    backend = FakeBackend()
      ..on('POST /auth/google', (_) => tokenPair(1, subject: 'account-b'));
    for (final path in ['/hangboards', '/workouts', '/executions']) {
      backend.on('GET $path', (_) => const FakeResponse(200, []));
    }
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('signing in shows the chosen Google account until sign-out', () async {
    await open();
    expect(await shownProfile((_) => true), isNull);

    await container.read(authControllerProvider.notifier).signIn();

    expect(await shownProfile((profile) => profile != null), gateway.profile);

    await container.read(authControllerProvider.notifier).signOut();

    expect(await shownProfile((profile) => profile == null), isNull);
    expect(await stored(), isNull);
  });

  test(
    'another account replaces the profile left by the previous one',
    () async {
      final preferences = PreferencesStore(db);
      await preferences.set(PreferenceKeys.accountId, 'account-a');
      await preferences.set(PreferenceKeys.accountProfile, previous.encode());
      await open();

      final outcome = await container
          .read(authControllerProvider.notifier)
          .signIn();

      expect(outcome.removedOtherAccount, isTrue);
      expect(await shownProfile((profile) => profile != null), gateway.profile);
      expect(AccountProfile.tryDecode(await stored()), gateway.profile);
    },
  );

  test('a profile stays hidden while no one is signed in', () async {
    await PreferencesStore(db)
        .set(PreferenceKeys.accountProfile, previous.encode());
    await open();

    expect(container.read(authControllerProvider), isFalse);
    expect(await shownProfile((_) => true), isNull);
  });
}
