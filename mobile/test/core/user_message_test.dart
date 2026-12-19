import 'package:chwytak/core/errors/user_message.dart';
import 'package:chwytak/core/network/mobile_api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

DioException _http(int status, [Object? body]) {
  final request = RequestOptions(path: '/workouts');
  return DioException(
    requestOptions: request,
    response: Response(requestOptions: request, statusCode: status, data: body),
    type: DioExceptionType.badResponse,
  );
}

DioException _noAnswer(DioExceptionType type) => DioException(
  requestOptions: RequestOptions(path: '/workouts'),
  type: type,
);

void main() {
  test('server responses are described by status, never echoed', () {
    final message = userMessage(_http(422, {'detail': 'Field required'}));

    expect(message, isNot(contains('Field required')));
    expect(message, contains('Serwer odrzucił dane'));
  });

  test('an unknown error never shows its own text', () {
    final message = userMessage(StateError('db path /data/user/0 locked'));

    expect(message, isNot(contains('/data')));
    expect(message, 'Wystąpił nieoczekiwany błąd. Spróbuj ponownie.');
  });

  test('no answer reads as offline, a slow answer as a timeout', () {
    final offline = _noAnswer(DioExceptionType.connectionError);
    final slow = _noAnswer(DioExceptionType.receiveTimeout);

    expect(userMessage(offline), startsWith('Brak połączenia'));
    expect(userMessage(slow), startsWith('Serwer nie odpowiedział'));
    expect(isOffline(offline), isTrue);
    expect(isOffline(_http(500)), isFalse);
  });

  test('session errors ask the user to sign in', () {
    expect(needsSignIn(const NotSignedIn()), isTrue);
    expect(needsSignIn(const SessionExpired()), isTrue);
    expect(needsSignIn(_http(401)), isTrue);
    expect(needsSignIn(_http(403)), isFalse);
    expect(userMessage(const SessionExpired()), contains('Zaloguj się'));
  });

  test('a partial sync names the parts and the first cause', () {
    final failure = PartialSyncFailure({
      'treningi': _noAnswer(DioExceptionType.connectionError),
      'historia': _http(500),
    });

    expect(
      userMessage(failure),
      'Nie udało się zsynchronizować: treningi, historia. '
      'Brak połączenia z serwerem. Sprawdź internet i spróbuj ponownie.',
    );
  });

  test('every sign-in failure has its own message', () {
    final messages = {
      for (final kind in SignInFailureKind.values)
        userMessage(SignInFailure(kind)),
    };

    expect(messages, hasLength(SignInFailureKind.values.length));
  });
}
