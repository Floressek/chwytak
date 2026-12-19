import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import 'token_store.dart';

/// No refresh token is stored: the user has to sign in first.
class NotSignedIn implements Exception {
  const NotSignedIn();
}

/// The backend rejected the stored refresh token, so it was deleted.
class SessionExpired implements Exception {
  const SessionExpired();
}

/// Authenticated HTTP client for the mobile API. Only the rotating refresh
/// token is persisted; the short-lived access token remains in memory and is
/// fetched on demand, so an offline start keeps the user signed in.
class MobileApiClient {
  MobileApiClient({Dio? dio, TokenStore? tokenStore})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: AppConfig.apiV1BaseUrl,
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              sendTimeout: const Duration(seconds: 20),
              headers: const {'Accept': 'application/json'},
            ),
          ),
      _tokens = tokenStore ?? const SecureTokenStore();

  final Dio _dio;
  final TokenStore _tokens;
  final _sessionChanges = StreamController<bool>.broadcast();
  String? _accessToken;
  String? _refreshToken;
  Future<void>? _refreshing;

  /// True while a refresh token is stored, even before the first access token.
  bool get isAuthenticated => _refreshToken != null;

  /// Emits the new [isAuthenticated] value after each sign-in or sign-out,
  /// including a session the backend ended.
  Stream<bool> get sessionChanges => _sessionChanges.stream;

  /// Loads the stored session. Network errors keep it for a later retry; only
  /// a refresh token the backend rejects ends it.
  Future<void> initialize() async {
    _refreshToken = await _tokens.read();
    if (_refreshToken == null) return;
    try {
      await refreshSession();
    } on SessionExpired {
      // Already cleared; the user signs in again.
    } on DioException {
      // Offline or the backend is down: refresh on the first request instead.
    }
  }

  Future<void> exchangeGoogleToken(String idToken) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/auth/google',
      data: {'id_token': idToken},
    );
    await _acceptTokenResponse(response.data!);
  }

  /// Rotates the token pair. Concurrent callers share one request, because
  /// the backend consumes a refresh token on its first use.
  Future<void> refreshSession() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final token = _refreshToken;
    if (token == null) throw const NotSignedIn();
    final Response<Map<String, dynamic>> response;
    try {
      response = await _dio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refresh_token': token},
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401 || status == 422) {
        await clearSession();
        throw const SessionExpired();
      }
      rethrow;
    }
    await _acceptTokenResponse(response.data!);
  }

  /// Revokes the refresh token when the backend is reachable and always
  /// deletes it from this device. Returns whether the backend revoked it.
  Future<bool> signOut() async {
    final token = _refreshToken;
    try {
      if (token == null) return true;
      await _dio.post<void>('/auth/logout', data: {'refresh_token': token});
      return true;
    } on DioException {
      // Unrevoked tokens expire on the server; this device no longer has it.
      return false;
    } finally {
      await clearSession();
    }
  }

  Future<void> clearSession() async {
    final wasAuthenticated = isAuthenticated;
    _accessToken = null;
    _refreshToken = null;
    await _tokens.delete();
    if (wasAuthenticated) _sessionChanges.add(false);
  }

  Future<void> _acceptTokenResponse(Map<String, dynamic> body) async {
    final access = body['access_token'] as String?;
    final refresh = body['refresh_token'] as String?;
    if (access == null ||
        access.isEmpty ||
        refresh == null ||
        refresh.isEmpty) {
      throw const FormatException('Backend zwrócił niekompletną parę tokenów.');
    }
    final wasAuthenticated = isAuthenticated;
    _accessToken = access;
    _refreshToken = refresh;
    await _tokens.write(refresh);
    if (!wasAuthenticated) _sessionChanges.add(true);
  }

  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) => _request<T>(
    (token) => _dio.get<T>(
      path,
      queryParameters: queryParameters,
      options: Options(headers: {'Authorization': 'Bearer $token'}),
    ),
  );

  Future<Response<T>> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? headers,
  }) => _request<T>(
    (token) => _dio.post<T>(
      path,
      data: data,
      options: Options(
        headers: {...?headers, 'Authorization': 'Bearer $token'},
      ),
    ),
  );

  Future<Response<T>> delete<T>(String path, {Map<String, dynamic>? headers}) =>
      _request<T>(
        (token) => _dio.delete<T>(
          path,
          options: Options(
            headers: {...?headers, 'Authorization': 'Bearer $token'},
          ),
        ),
      );

  /// Reads every page of a list endpoint that takes `limit` and `offset`.
  Future<List<Map<String, dynamic>>> getAll(
    String path, {
    int pageSize = 100,
  }) async {
    final result = <Map<String, dynamic>>[];
    while (true) {
      final response = await get<List<dynamic>>(
        path,
        queryParameters: {'limit': pageSize, 'offset': result.length},
      );
      final page = response.data ?? const [];
      result.addAll(page.map(asJson));
      if (page.length < pageSize) return result;
    }
  }

  Future<Response<T>> _request<T>(
    Future<Response<T>> Function(String token) send,
  ) async {
    if (!isAuthenticated) throw const NotSignedIn();
    var token = _accessToken;
    if (token == null) {
      await refreshSession();
      token = _accessToken!;
    }
    try {
      return await send(token);
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) rethrow;
      // Another request may have refreshed while this one was in flight.
      if (_accessToken == token) await refreshSession();
      final refreshed = _accessToken;
      if (refreshed == null) rethrow;
      return send(refreshed);
    }
  }

  String? decodeError(Object error) {
    if (error is NotSignedIn) return 'Wymagane jest zalogowanie do Chwytaka.';
    if (error is SessionExpired) {
      return 'Sesja wygasła. Zaloguj się ponownie.';
    }
    if (error is DioException) {
      final status = error.response?.statusCode;
      final data = error.response?.data;
      if (data is Map && data['detail'] is String) {
        return data['detail'] as String;
      }
      if (status == 401) {
        return 'Backend odrzucił token Google (401). Upewnij się, że GOOGLE_CLIENT_ID na backendzie '
            'jest identyczny z GOOGLE_SERVER_CLIENT_ID w aplikacji.';
      }
      if (status == 403) return 'Konto nie ma uprawnień do tej operacji (403).';
      if (status == 404) {
        return 'Nie znaleziono endpointu lub zasobu (404). Sprawdź wersję backendu.';
      }
      if (status == 409) {
        return 'Dane na serwerze zmieniły się od czasu ostatniej synchronizacji.';
      }
      if (status == 422) {
        return 'Backend odrzucił dane żądania (422). Sprawdź zgodność wersji API.';
      }
      if (status != null && status >= 500) {
        return 'Backend zgłosił błąd serwera ($status). Sprawdź logi backendu.';
      }
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout) {
        return 'Brak połączenia z backendem. Sprawdź API_BASE_URL i dostępność serwera.';
      }
      if (error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return 'Backend nie odpowiedział w wymaganym czasie.';
      }
    }
    if (error is FormatException) return error.message;
    if (error is StateError) return error.message;
    return null;
  }

  Map<String, dynamic> asJson(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.map((key, value) => MapEntry('$key', value));
    throw const FormatException('Backend zwrócił nieprawidłowy format JSON.');
  }
}

/// The app's API client; the composition root provides it.
final mobileApiClientProvider = Provider<MobileApiClient>(
  (ref) => throw UnimplementedError('The app provides the API client'),
);
