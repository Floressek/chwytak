import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../core/config/app_config.dart';
import '../../../core/errors/user_message.dart';
import '../../../core/network/mobile_api_client.dart';
import '../domain/account_profile.dart';
import '../domain/auth_gateway.dart';

class GoogleAuthGateway implements AuthGateway {
  GoogleAuthGateway(this._api, {GoogleSignIn? googleSignIn})
    : _googleSignIn = googleSignIn ?? GoogleSignIn.instance;

  final MobileApiClient _api;
  final GoogleSignIn _googleSignIn;
  bool _initialized = false;

  @override
  bool get isSignedIn => _api.isAuthenticated;

  @override
  String? get accountId => _api.accountId;

  @override
  Stream<bool> get sessionChanges => _api.sessionChanges;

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
  Future<AccountProfile> signInWithGoogle() async {
    if (AppConfig.googleServerClientId.isEmpty) {
      throw const SignInFailure(SignInFailureKind.notConfigured);
    }
    await initialize();
    if (!_googleSignIn.supportsAuthenticate()) {
      throw const SignInFailure(SignInFailureKind.unsupportedPlatform);
    }
    final GoogleSignInAccount account;
    final String idToken;
    try {
      account = await _googleSignIn.authenticate();
      final token = account.authentication.idToken;
      // Google returns no ID token without a valid Web client ID.
      if (token == null || token.isEmpty) {
        throw const SignInFailure(SignInFailureKind.misconfigured);
      }
      idToken = token;
    } on GoogleSignInException catch (error) {
      // The code helps diagnose the OAuth setup; it holds no account data.
      debugPrint('Google sign-in failed: ${error.code.name}');
      throw SignInFailure(switch (error.code) {
        GoogleSignInExceptionCode.canceled => SignInFailureKind.cancelled,
        GoogleSignInExceptionCode.clientConfigurationError ||
        GoogleSignInExceptionCode.providerConfigurationError =>
          SignInFailureKind.misconfigured,
        GoogleSignInExceptionCode.uiUnavailable =>
          SignInFailureKind.unavailable,
        _ => SignInFailureKind.unknown,
      });
    }
    try {
      await _api.exchangeGoogleToken(idToken);
    } on DioException catch (error) {
      // The backend checks the token's audience against its client ID.
      if (error.response?.statusCode == 401) {
        throw const SignInFailure(SignInFailureKind.misconfigured);
      }
      rethrow;
    }
    return AccountProfile(
      email: account.email,
      displayName: account.displayName,
      photoUrl: account.photoUrl,
    );
  }

  @override
  Future<bool> signOut() async {
    final revoked = await _api.signOut();
    try {
      await initialize();
      await _googleSignIn.signOut();
    } catch (_) {
      // The API session is already gone; the Google account picker state
      // only affects which account is suggested next time.
    }
    return revoked;
  }
}
