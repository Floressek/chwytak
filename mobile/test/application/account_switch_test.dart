import 'dart:async';

import 'package:chwytak/app/composition.dart';
import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/errors/user_message.dart';
import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:chwytak/core/storage/preference_keys.dart';
import 'package:chwytak/core/storage/preferences_store.dart';
import 'package:chwytak/core/sync/outbox_dao.dart';
import 'package:chwytak/core/sync/sync_providers.dart';
import 'package:chwytak/features/auth/application/auth_controller.dart';
import 'package:chwytak/features/auth/domain/account_profile.dart';
import 'package:chwytak/features/history/application/history_providers.dart';
import 'package:chwytak/features/history/domain/workout_execution.dart';
import 'package:chwytak/features/workouts/application/workouts_providers.dart';
import 'package:chwytak/features/workouts/domain/workout_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

/// Google's own sign-in finishes a moment after the backend issued tokens,
/// which gives anything listening to the session time to react.
class _SlowGateway extends ApiAuthGateway {
  _SlowGateway(super.api);

  @override
  Future<AccountProfile> signInWithGoogle() async {
    final profile = await super.signInWithGoogle();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return profile;
  }
}

void main() {
  late AppDatabase db;
  late FakeBackend backend;
  late MobileApiClient api;
  late ProviderContainer container;

  Future<void> open({String? refreshToken}) async {
    api = fakeClient(backend, refreshToken: refreshToken);
    await api.initialize();
    container = ProviderContainer(
      overrides: [
        ...appOverrides(database: db, api: api, auth: _SlowGateway(api)),
        connectivityProvider.overrideWithValue(null),
      ],
      retry: (_, _) => null,
    );
    await warmUp(container);
  }

  /// A private plan and its history, queued for upload while signed out.
  Future<void> leaveUnsentData({String? boundTo}) async {
    if (boundTo != null) {
      await PreferencesStore(db).set(PreferenceKeys.accountId, boundTo);
    }
    await container
        .read(workoutRepositoryProvider)
        .save(initialWorkouts.first.copyWith(id: 'mine', isSystem: false));
    await container
        .read(executionRepositoryProvider)
        .record(
          WorkoutExecution(
            id: 'session-1',
            workoutLocalId: 'mine',
            workoutVersion: 1,
            performedAt: DateTime.utc(2026, 12, 19),
          ),
        );
  }

  void googleSignsIn(String subject) =>
      backend.on('POST /auth/google', (_) => tokenPair(1, subject: subject));

  Future<String?> boundAccount() =>
      PreferencesStore(db).get(PreferenceKeys.accountId);

  Future<bool> hasPlan(String id) async =>
      await (db.select(
        db.workoutPlans,
      )..where((row) => row.id.equals(id))).getSingleOrNull() !=
      null;

  setUp(() {
    db = memoryDatabase();
    backend = FakeBackend();
    for (final path in ['/hangboards', '/executions']) {
      backend.on('GET $path', (_) => const FakeResponse(200, []));
    }
    // The server lists what it stored, like the real one.
    final stored = <Map<String, Object?>>[];
    backend
      ..on('GET /workouts', (_) => FakeResponse(200, stored))
      ..on('POST /workouts', (request) {
        final body = request.data as Map<String, Object?>;
        final plan = {
          ...body,
          'id': 'srv-mine',
          'version': 1,
          'active_version': 1,
          'owner_id': 'owner',
          'created_at': '2026-12-19T10:00:00Z',
          'has_video': false,
        };
        stored.add(plan);
        return FakeResponse(201, plan);
      });
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('another account signing in never receives the previous data', () async {
    await open();
    await leaveUnsentData(boundTo: 'account-a');
    googleSignsIn('account-b');
    // Anything reacting to the new session tries to upload at once.
    final reacting = api.sessionChanges.listen(
      (_) => unawaited(
        container.read(syncCoordinatorProvider).synchronizePendingChanges(),
      ),
    );
    addTearDown(reacting.cancel);

    final outcome = await container
        .read(authControllerProvider.notifier)
        .signIn();
    await container.read(syncCoordinatorProvider).idle();

    expect(outcome, (removedOtherAccount: true, syncError: null));
    expect(
      backend.calls.where((call) => call.startsWith('POST /workouts')),
      isEmpty,
    );
    expect(backend.calls, isNot(contains('POST /executions')));
    expect(await hasPlan('mine'), isFalse);
    expect(await db.select(db.workoutExecutions).get(), isEmpty);
    expect((await OutboxDao(db).status()).unsynced, 0);
    expect(await boundAccount(), 'account-b');
  });

  test('the same account keeps its data and sends it', () async {
    await open();
    await leaveUnsentData(boundTo: 'account-a');
    googleSignsIn('account-a');

    final outcome = await container
        .read(authControllerProvider.notifier)
        .signIn();

    expect(outcome.removedOtherAccount, isFalse);
    expect(await hasPlan('mine'), isTrue);
    expect(backend.calls, contains('POST /workouts'));
    expect(await boundAccount(), 'account-a');
  });

  test('data made while never signed in joins the first account', () async {
    await open();
    await leaveUnsentData();
    googleSignsIn('account-b');

    final outcome = await container
        .read(authControllerProvider.notifier)
        .signIn();

    expect(outcome.removedOtherAccount, isFalse);
    expect(await hasPlan('mine'), isTrue);
    expect(backend.calls, contains('POST /workouts'));
    expect(await boundAccount(), 'account-b');
  });

  test('a failed download is reported and the sign-in stays', () async {
    await open();
    googleSignsIn('account-b');
    for (final path in ['/hangboards', '/executions']) {
      backend.on('GET $path', (_) => const FakeResponse(500));
    }

    final outcome = await container
        .read(authControllerProvider.notifier)
        .signIn();

    expect(container.read(authControllerProvider), isTrue);
    expect(
      outcome.syncError,
      isA<PartialSyncFailure>().having(
        (failure) => failure.failures.keys,
        'failed parts',
        ['chwytotablice', 'historia'],
      ),
    );
  });

  test('a restored session of another account clears the data', () async {
    backend.issueTokens(subject: 'account-b');
    await open(refreshToken: 'refresh-0');
    await leaveUnsentData(boundTo: 'account-a');

    await container.read(authControllerProvider.notifier).bindRestoredSession();

    expect(await hasPlan('mine'), isFalse);
    expect(await boundAccount(), 'account-b');
  });

  test('a binding that cannot be stored ends the restored session', () async {
    backend.issueTokens(subject: 'account-b');
    await open(refreshToken: 'refresh-0');
    await leaveUnsentData(boundTo: 'account-a');
    await db.customStatement(
      'CREATE TRIGGER fail_preferences BEFORE INSERT ON preferences '
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
    );

    await container.read(authControllerProvider.notifier).bindRestoredSession();

    expect(api.isAuthenticated, isFalse);
    expect(await hasPlan('mine'), isTrue);
    expect(await boundAccount(), 'account-a');
  });

  test('an offline start leaves the binding for later', () async {
    backend.on('POST /auth/refresh', (request) => throw offline(request));
    await open(refreshToken: 'refresh-0');
    await leaveUnsentData(boundTo: 'account-a');

    await container.read(authControllerProvider.notifier).bindRestoredSession();

    expect(api.accountId, isNull);
    expect(await hasPlan('mine'), isTrue);
    expect(await boundAccount(), 'account-a');
  });

  test('the account comes from the access token subject', () async {
    backend.issueTokens(subject: 'account-b');
    final client = fakeClient(backend, refreshToken: 'refresh-0');
    expect(client.accountId, isNull);

    await client.initialize();

    expect(client.accountId, 'account-b');
  });

  test('a token without a readable subject gives no account', () async {
    backend.issueTokens();
    final client = fakeClient(backend, refreshToken: 'refresh-0');

    await client.initialize();

    expect(client.isAuthenticated, isTrue);
    expect(client.accountId, isNull);
  });
}
