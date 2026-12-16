import 'package:flutter/foundation.dart';

import '../../core/network/mobile_api_client.dart';

/// Fetches a short-lived URL for an instructional MP4 stored in private R2.
/// The application never stores the signed URL or the video bytes persistently.
abstract interface class VideoGateway {
  Future<Uri> getPlaybackUri(String workoutId, int version);
}

class R2VideoGateway implements VideoGateway {
  const R2VideoGateway(this._api);

  final MobileApiClient _api;

  @override
  Future<Uri> getPlaybackUri(String workoutId, int version) async {
    if (workoutId.trim().isEmpty || version < 1) {
      throw ArgumentError(
        'Wymagany jest identyfikator treningu i dodatnia wersja.',
      );
    }
    final response = await _api.get<Map<String, dynamic>>(
      '/workouts/$workoutId/video',
      queryParameters: {'version': version},
    );
    final value = response.data?['url'] as String?;
    if (value == null || value.isEmpty) {
      throw const FormatException('Backend nie zwrócił URL nagrania.');
    }
    return parseSignedR2Url(value);
  }
}

/// Validates the backend-provided URL before handing it to the native player.
/// A signed R2 URL may use Cloudflare's endpoint or a configured custom domain.
@visibleForTesting
Uri parseSignedR2Url(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const FormatException(
      'Backend zwrócił nieprawidłowy, niezabezpieczony URL nagrania.',
    );
  }
  return uri;
}
