import 'dart:async';

import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

void main() {
  test(
    'concurrent 401s share one refresh and retry with the new token',
    () async {
      final backend = FakeBackend()..issueTokens();
      final api = fakeClient(backend, refreshToken: 'refresh-0');
      await api.initialize();
      final release = Completer<void>();
      backend.on('GET /workouts', (request) async {
        if (request.headers['Authorization'] == 'Bearer access-1') {
          await release.future;
          return const FakeResponse(401, {'detail': 'Expired'});
        }
        return const FakeResponse(200, []);
      });

      final first = api.get<List<dynamic>>('/workouts');
      final second = api.get<List<dynamic>>('/workouts');
      await Future<void>.delayed(Duration.zero);
      release.complete();
      await Future.wait([first, second]);

      // One refresh at start-up, one shared by both expired requests.
      expect(
        backend.calls.where((call) => call == 'POST /auth/refresh'),
        hasLength(2),
      );
      final retries = backend.requests
          .where((request) => request.path == '/workouts')
          .map((request) => request.headers['Authorization'])
          .toList();
      expect(retries, [
        'Bearer access-1',
        'Bearer access-1',
        'Bearer access-2',
        'Bearer access-2',
      ]);
    },
  );

  test(
    'an offline start keeps the session and refreshes on first use',
    () async {
      final backend = FakeBackend();
      backend.on('POST /auth/refresh', (request) => throw offline(request));
      final tokens = MemoryTokenStore('refresh-0');
      final api = MobileApiClient(
        dio: Dio(BaseOptions(baseUrl: 'http://test/api/v1'))
          ..httpClientAdapter = backend,
        tokenStore: tokens,
      );

      await api.initialize();

      expect(api.isAuthenticated, isTrue);
      expect(tokens.token, 'refresh-0');
      backend
        ..issueTokens()
        ..on('GET /workouts', (_) => const FakeResponse(200, []));
      await api.get<List<dynamic>>('/workouts');
      expect(backend.requests.last.headers['Authorization'], 'Bearer access-1');
    },
  );

  test('a rejected refresh token ends the session', () async {
    final backend = FakeBackend()
      ..on('POST /auth/refresh', (_) => const FakeResponse(401));
    final tokens = MemoryTokenStore('refresh-0');
    final api = MobileApiClient(
      dio: Dio(BaseOptions(baseUrl: 'http://test/api/v1'))
        ..httpClientAdapter = backend,
      tokenStore: tokens,
    );
    final changes = <bool>[];
    api.sessionChanges.listen(changes.add);

    await api.initialize();
    await Future<void>.delayed(Duration.zero);

    expect(api.isAuthenticated, isFalse);
    expect(tokens.token, isNull);
    expect(changes, [false]);
    expect(api.get<void>('/workouts'), throwsA(isA<NotSignedIn>()));
  });

  test('signing out offline still deletes the token from the device', () async {
    final backend = FakeBackend()
      ..issueTokens()
      ..on('POST /auth/logout', (request) => throw offline(request));
    final tokens = MemoryTokenStore('refresh-0');
    final api = MobileApiClient(
      dio: Dio(BaseOptions(baseUrl: 'http://test/api/v1'))
        ..httpClientAdapter = backend,
      tokenStore: tokens,
    );
    await api.initialize();

    expect(await api.signOut(), isFalse);
    expect(api.isAuthenticated, isFalse);
    expect(tokens.token, isNull);
  });

  test('list endpoints are read page by page', () async {
    final backend = FakeBackend()..issueTokens();
    backend.on('GET /executions', (request) {
      final offset = request.queryParameters['offset'] as int;
      final size = offset == 0 ? 100 : 3;
      return FakeResponse(200, [
        for (var i = 0; i < size; i++) {'id': '${offset + i}'},
      ]);
    });
    final api = fakeClient(backend, refreshToken: 'refresh-0');
    await api.initialize();

    expect(await api.getAll('/executions'), hasLength(103));
  });
}
