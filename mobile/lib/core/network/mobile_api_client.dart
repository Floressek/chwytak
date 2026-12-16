import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config/app_config.dart';

/// Authenticated HTTP client for the mobile API. Only the rotating refresh
/// token is persisted; the short-lived access token remains in memory.
class MobileApiClient {
  MobileApiClient({Dio? dio, FlutterSecureStorage? secureStorage})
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
      _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _refreshStorageKey = 'chwytak.refresh_token';
  final Dio _dio;
  final FlutterSecureStorage _secureStorage;
  String? _accessToken;
  String? _refreshToken;
  bool _refreshing = false;

  bool get isAuthenticated => _accessToken != null;

  Future<void> initialize() async {
    _refreshToken = await _secureStorage.read(key: _refreshStorageKey);
    if (_refreshToken != null) {
      try {
        await refreshSession();
      } catch (_) {
        await clearSession();
      }
    }
  }

  Future<void> exchangeGoogleToken(String idToken) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/auth/google',
      data: {'id_token': idToken},
    );
    await _acceptTokenResponse(response.data!);
  }

  Future<void> refreshSession() async {
    final token = _refreshToken;
    if (token == null || token.isEmpty) {
      throw StateError('Brak tokenu odświeżania.');
    }
    if (_refreshing) return;
    _refreshing = true;
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refresh_token': token},
      );
      await _acceptTokenResponse(response.data!);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> signOut() async {
    final token = _refreshToken;
    if (token != null) {
      try {
        await _dio.post<void>('/auth/logout', data: {'refresh_token': token});
      } finally {
        await clearSession();
      }
    } else {
      await clearSession();
    }
  }

  Future<void> clearSession() async {
    _accessToken = null;
    _refreshToken = null;
    await _secureStorage.delete(key: _refreshStorageKey);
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
    _accessToken = access;
    _refreshToken = refresh;
    await _secureStorage.write(key: _refreshStorageKey, value: refresh);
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

  Future<Response<T>> _request<T>(
    Future<Response<T>> Function(String token) send,
  ) async {
    final token = _accessToken;
    if (token == null) {
      throw StateError('Wymagane jest zalogowanie do Chwytaka.');
    }
    try {
      return await send(token);
    } on DioException catch (error) {
      if (error.response?.statusCode != 401 || _refreshToken == null) rethrow;
      try {
        await refreshSession();
      } catch (_) {
        await clearSession();
        rethrow;
      }
      final refreshedToken = _accessToken;
      if (refreshedToken == null) rethrow;
      return send(refreshedToken);
    }
  }

  String? decodeError(Object error) {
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
