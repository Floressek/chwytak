import 'package:google_sign_in/google_sign_in.dart';

import '../../core/config/app_config.dart';
import '../../core/network/mobile_api_client.dart';

abstract interface class AuthGateway {
  bool get isSignedIn;
  Future<void> initialize();
  Future<bool> restoreSession();
  Future<void> signInWithGoogle();
  Future<void> signOut();
}

class GoogleAuthGateway implements AuthGateway {
  GoogleAuthGateway(this._api, {GoogleSignIn? googleSignIn})
    : _googleSignIn = googleSignIn ?? GoogleSignIn.instance;

  final MobileApiClient _api;
  final GoogleSignIn _googleSignIn;
  bool _initialized = false;

  @override
  bool get isSignedIn => _api.isAuthenticated;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    await _googleSignIn.initialize(
      clientId: AppConfig.googleIosClientId.isEmpty
          ? null
          : AppConfig.googleIosClientId,
      serverClientId: AppConfig.googleServerClientId.isEmpty
          ? null
          : AppConfig.googleServerClientId,
    );
    _initialized = true;
  }

  @override
  Future<bool> restoreSession() async {
    await _api.initialize();
    return _api.isAuthenticated;
  }

  @override
  Future<void> signInWithGoogle() async {
    if (AppConfig.googleServerClientId.isEmpty) {
      throw StateError(
        'Brak GOOGLE_SERVER_CLIENT_ID. Ustaw Web OAuth Client ID z Google Cloud '
        'i użyj tej samej wartości w konfiguracji backendu jako GOOGLE_CLIENT_ID.',
      );
    }
    await initialize();
    if (!_googleSignIn.supportsAuthenticate()) {
      throw StateError(
        'Ta platforma nie obsługuje logowania Google przez przycisk aplikacji.',
      );
    }

    try {
      final account = await _googleSignIn.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw StateError(
          'Google nie zwrócił ID tokenu. Sprawdź Web OAuth Client ID oraz konfigurację SHA-1 aplikacji Android.',
        );
      }
      try {
        await _api.exchangeGoogleToken(idToken);
      } catch (error) {
        throw StateError(
          _api.decodeError(error) ??
              'Backend nie zaakceptował logowania Google: $error',
        );
      }
    } on GoogleSignInException catch (error) {
      final details = error.description;
      switch (error.code) {
        case GoogleSignInExceptionCode.canceled:
          throw StateError(
            'Logowanie Google zostało anulowane lub przerwane. Jeśli problem występuje po wybraniu konta, sprawdź Web Client ID, nazwę pakietu i SHA-1 certyfikatu Android.',
          );
        case GoogleSignInExceptionCode.clientConfigurationError:
          throw StateError(
            'Nieprawidłowa konfiguracja Google OAuth. Sprawdź Client ID, nazwę pakietu i SHA-1.',
          );
        case GoogleSignInExceptionCode.providerConfigurationError:
          throw StateError(
            'Google Sign-In nie jest poprawnie skonfigurowany dla tej aplikacji. Sprawdź OAuth Client Android i Web.',
          );
        case GoogleSignInExceptionCode.uiUnavailable:
          throw StateError(
            'Nie można otworzyć okna logowania Google na tym urządzeniu.',
          );
        default:
          throw StateError(
            'Logowanie Google nie powiodło się${details == null || details.isEmpty ? '' : ': $details'}',
          );
      }
    }
  }

  @override
  Future<void> signOut() async {
    await initialize();
    try {
      await _api.signOut();
    } finally {
      await _googleSignIn.signOut();
    }
  }
}
