import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/video_gateway.dart';

/// Provided by the app's composition root.
final videoGatewayProvider = Provider<VideoGateway>(
  (ref) => throw UnimplementedError('The app provides the video gateway'),
);
