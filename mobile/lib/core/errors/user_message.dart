import 'package:dio/dio.dart';

import '../network/mobile_api_client.dart';

/// An error that carries a message written for the user.
abstract interface class UserFacingError implements Exception {
  String get message;
}

/// Why signing in with Google failed.
enum SignInFailureKind {
  /// The build has no Google server client ID.
  notConfigured,

  /// This platform cannot show Google's sign-in.
  unsupportedPlatform,

  /// The user closed the account picker, or Google ended it.
  cancelled,

  /// Google or the backend rejected this app's OAuth setup.
  misconfigured,

  /// Google's sign-in window cannot open on this device.
  unavailable,

  /// Anything else Google reported.
  unknown,
}

class SignInFailure implements UserFacingError {
  const SignInFailure(this.kind);

  final SignInFailureKind kind;

  @override
  String get message => switch (kind) {
    SignInFailureKind.notConfigured =>
      'Ta wersja aplikacji nie ma skonfigurowanego logowania Google.',
    SignInFailureKind.unsupportedPlatform =>
      'Ta platforma nie obsługuje logowania Google.',
    SignInFailureKind.cancelled => 'Logowanie Google zostało przerwane.',
    SignInFailureKind.misconfigured =>
      'Logowanie Google jest źle skonfigurowane (Client ID, nazwa pakietu '
          'lub SHA-1 certyfikatu).',
    SignInFailureKind.unavailable =>
      'Nie można otworzyć okna logowania Google na tym urządzeniu.',
    SignInFailureKind.unknown => 'Google nie potwierdził logowania.',
  };

  @override
  String toString() => 'SignInFailure(${kind.name})';
}

/// Some parts of a synchronization failed; what succeeded is stored.
class PartialSyncFailure implements UserFacingError {
  PartialSyncFailure(Map<String, Object> failures)
    : assert(failures.isNotEmpty, 'A partial failure names what failed'),
      failures = Map.unmodifiable(failures);

  /// The first error of each part that failed, by the part's Polish name.
  final Map<String, Object> failures;

  @override
  String get message =>
      'Nie udało się zsynchronizować: ${failures.keys.join(', ')}. '
      '${userMessage(failures.values.first)}';

  @override
  String toString() => 'PartialSyncFailure(${failures.keys.join(', ')})';
}

/// The text the UI shows for [error]. It never includes the error's own text
/// or server responses, which may be English, technical or private.
String userMessage(Object error) => switch (error) {
  UserFacingError(:final message) => message,
  NotSignedIn() => 'Zaloguj się, aby to zrobić.',
  SessionExpired() => 'Sesja wygasła. Zaloguj się ponownie.',
  DioException() => _httpMessage(error),
  _ => 'Wystąpił nieoczekiwany błąd. Spróbuj ponownie.',
};

/// True when signing in again could fix the request.
bool needsSignIn(Object error) =>
    error is NotSignedIn ||
    error is SessionExpired ||
    (error is DioException && error.response?.statusCode == 401);

/// True when the request got no answer, usually because the device is offline.
bool isOffline(Object error) => error is DioException && error.response == null;

String _httpMessage(DioException error) {
  final status = error.response?.statusCode;
  if (status == null) {
    return switch (error.type) {
      DioExceptionType.receiveTimeout || DioExceptionType.sendTimeout =>
        'Serwer nie odpowiedział na czas. Spróbuj ponownie.',
      _ => 'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.',
    };
  }
  return switch (status) {
    401 => 'Sesja wygasła. Zaloguj się ponownie.',
    403 => 'Nie masz uprawnień do tej operacji.',
    404 => 'Nie znaleziono tych danych na serwerze.',
    409 => 'Dane na serwerze zmieniły się w międzyczasie.',
    422 => 'Serwer odrzucił dane. Sprawdź, czy aplikacja jest aktualna.',
    429 => 'Zbyt wiele prób. Odczekaj chwilę i spróbuj ponownie.',
    >= 500 => 'Serwer ma chwilowy problem. Spróbuj ponownie później.',
    _ => 'Serwer nie przyjął żądania ($status).',
  };
}
