import 'dart:async';
import 'dart:convert';

import 'package:chwytak/core/database/app_database.dart';
import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:chwytak/core/network/token_store.dart';
import 'package:chwytak/features/auth/domain/account_profile.dart';
import 'package:chwytak/features/auth/domain/auth_gateway.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

/// An empty database in memory, safe for widget tests.
AppDatabase memoryDatabase() => AppDatabase(
  DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true),
);

class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this.token]);

  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String value) async => token = value;

  @override
  Future<void> delete() async => token = null;
}

/// One canned answer of [FakeBackend].
class FakeResponse {
  const FakeResponse(this.status, [this.body]);

  final int status;
  final Object? body;
}

typedef FakeHandler = FutureOr<FakeResponse> Function(RequestOptions request);

/// Answers Dio requests by `METHOD /path`; unknown routes return 404. A
/// handler may throw a [DioException] to simulate a network failure.
class FakeBackend implements HttpClientAdapter {
  final routes = <String, FakeHandler>{};
  final requests = <RequestOptions>[];

  List<String> get calls => [
    for (final request in requests) '${request.method} ${request.path}',
  ];

  void on(String route, FakeHandler handler) => routes[route] = handler;

  /// A refresh endpoint that rotates numbered token pairs; with [subject]
  /// the access tokens are JWTs for that user.
  void issueTokens({String? subject}) {
    var issued = 0;
    on('POST /auth/refresh', (_) => tokenPair(++issued, subject: subject));
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final handler = routes['${options.method} ${options.path}'];
    final response = handler == null
        ? const FakeResponse(404, {'detail': 'Resource not found'})
        : await handler(options);
    return ResponseBody.fromString(
      response.body == null ? '' : jsonEncode(response.body),
      response.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

DioException offline(RequestOptions request) => DioException(
  requestOptions: request,
  type: DioExceptionType.connectionError,
);

/// A client talking to [backend]; signed in when [refreshToken] is given.
MobileApiClient fakeClient(FakeBackend backend, {String? refreshToken}) =>
    MobileApiClient(
      dio: Dio(BaseOptions(baseUrl: 'http://test/api/v1'))
        ..httpClientAdapter = backend,
      tokenStore: MemoryTokenStore(refreshToken),
    );

/// Signs in through the API client only, without the Google plugin.
class ApiAuthGateway implements AuthGateway {
  ApiAuthGateway(this.api);

  final MobileApiClient api;

  /// The Google account the next sign-in picks.
  AccountProfile profile = AccountProfile(
    email: 'climber@example.com',
    displayName: 'Ada Climber',
    photoUrl: 'https://example.com/ada.png',
  );

  @override
  bool get isSignedIn => api.isAuthenticated;

  @override
  String? get accountId => api.accountId;

  @override
  Stream<bool> get sessionChanges => api.sessionChanges;

  @override
  Future<bool> restoreSession() async {
    await api.initialize();
    return api.isAuthenticated;
  }

  @override
  Future<AccountProfile> signInWithGoogle() async {
    await api.exchangeGoogleToken('google-token');
    return profile;
  }

  @override
  Future<bool> signOut() => api.signOut();
}

/// A token response; with [subject] the access token is a JWT for that user.
FakeResponse tokenPair(int serial, {String? subject}) => FakeResponse(200, {
  'access_token': subject == null ? 'access-$serial' : jwt(subject, serial),
  'refresh_token': 'refresh-$serial',
  'expires_in': 600,
  'token_type': 'bearer',
});

/// An unsigned JWT with the claims the app reads.
String jwt(String subject, [int serial = 0]) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.'
      '${part({'sub': subject, 'jti': '$serial'})}.signature';
}

/// A workout as the API returns it.
Map<String, dynamic> apiWorkout({
  required String id,
  String name = 'Server plan',
  String? ownerId = 'owner',
  int version = 1,
  List<Map<String, dynamic>>? sets,
  Map<String, dynamic> extra = const {},
}) => {
  'id': id,
  'name': name,
  'hangboard_id': 'beastmaker-1000',
  'hangboard_version': 1,
  'sets':
      sets ??
      [
        {
          'repetitions': 5,
          'hang_duration_seconds': 7,
          'rest_between_repetitions_seconds': 3,
          'rest_after_set_seconds': 120,
          'grips': [
            {
              'hand': 'LEFT',
              'hold_id': 'bm1000_top_left',
              'fingers': ['MIDDLE', 'RING'],
            },
          ],
        },
      ],
  'version': version,
  'active_version': version,
  'owner_id': ownerId,
  'created_at': '2026-12-01T10:00:00Z',
  'has_video': false,
  ...extra,
};
