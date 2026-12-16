import 'package:dio/dio.dart';

import '../config/app_config.dart';

class BackendHealthResult {
  const BackendHealthResult({required this.isHealthy, required this.message});
  final bool isHealthy;
  final String message;
}

/// Only calls the health endpoint that exists in the current FastAPI snapshot.
class BackendHealthService {
  BackendHealthService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: AppConfig.apiBaseUrl,
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 4),
            ),
          );

  final Dio _dio;

  Future<BackendHealthResult> check() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/health');
      final status = response.data?['status'];
      final healthy = response.statusCode == 200 && status == 'ok';
      return BackendHealthResult(
        isHealthy: healthy,
        message: healthy
            ? 'Backend odpowiada, baza danych jest dostępna.'
            : 'Backend zwrócił status: ${status ?? 'nieznany'}.',
      );
    } on DioException catch (error) {
      final detail =
          error.type == DioExceptionType.connectionTimeout ||
              error.type == DioExceptionType.connectionError
          ? 'Nie można połączyć się z backendem.'
          : 'Błąd komunikacji z backendem (${error.response?.statusCode ?? 'brak odpowiedzi'}).';
      return BackendHealthResult(isHealthy: false, message: detail);
    }
  }
}
