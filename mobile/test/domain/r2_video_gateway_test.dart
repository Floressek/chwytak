import 'package:chwytak/features/media/data/r2_video_gateway.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts an HTTPS signed Cloudflare R2 URL', () {
    final uri = parseSignedR2Url(
      'https://account.r2.cloudflarestorage.com/bucket/video.mp4?X-Amz-Signature=abc',
    );
    expect(uri.scheme, 'https');
    expect(uri.host, 'account.r2.cloudflarestorage.com');
    expect(uri.queryParameters['X-Amz-Signature'], 'abc');
  });

  test('accepts an HTTPS custom domain supplied by the backend', () {
    expect(
      parseSignedR2Url('https://media.example.org/private/workout.mp4').host,
      'media.example.org',
    );
  });

  test('rejects insecure, malformed and user-info URLs', () {
    for (final value in [
      'http://account.r2.cloudflarestorage.com/video.mp4',
      'not-a-url',
      'https://user:password@example.org/video.mp4',
      'https://example.org/video.mp4#fragment',
    ]) {
      expect(() => parseSignedR2Url(value), throwsFormatException);
    }
  });
}
