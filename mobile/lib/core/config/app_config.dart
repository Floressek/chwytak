class AppConfig {
  const AppConfig._();

  /// Root backend URL, without the /api/v1 suffix.
  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );
  static const bool demoMode = bool.fromEnvironment(
    'DEMO_MODE',
    defaultValue: false,
  );

  /// Web OAuth client ID; its audience must match backend GOOGLE_CLIENT_ID.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );

  /// iOS OAuth client ID. Android normally uses the server client ID above.
  static const String googleIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );

  static String get apiV1BaseUrl =>
      '${apiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/api/v1';
}
