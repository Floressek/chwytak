import 'package:freezed_annotation/freezed_annotation.dart';

part 'board.freezed.dart';
part 'board.g.dart';

enum HoldShape { unknown, edge, pocket, jug, slope, pinch, rail }

/// Polygon vertex, normalized to the board photo (0..1 on both axes).
@freezed
abstract class HoldPoint with _$HoldPoint {
  const factory HoldPoint({required double x, required double y}) = _HoldPoint;

  factory HoldPoint.fromJson(Map<String, dynamic> json) =>
      _$HoldPointFromJson(json);
}

/// A hold area on the board photo; coordinates are normalized to the photo.
@freezed
abstract class HoldDefinition with _$HoldDefinition {
  const factory HoldDefinition({
    required String id,
    required String label,
    required HoldShape shape,
    required double left,
    required double top,
    required double width,
    required double height,

    /// Outline for angled or irregular holds; without it the rectangle is used.
    List<HoldPoint>? polygon,
  }) = _HoldDefinition;

  const HoldDefinition._();

  factory HoldDefinition.fromJson(Map<String, dynamic> json) =>
      _$HoldDefinitionFromJson(json);

  /// Hit test in normalized coordinates, using the polygon when it has a shape.
  bool contains(double x, double y) {
    final points = polygon;
    if (points == null || points.length < 3) {
      return x >= left && x <= left + width && y >= top && y <= top + height;
    }

    var inside = false;
    var previous = points.length - 1;
    for (var current = 0; current < points.length; current++) {
      final a = points[current];
      final b = points[previous];
      final intersects =
          (a.y > y) != (b.y > y) &&
          x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x;
      if (intersects) inside = !inside;
      previous = current;
    }
    return inside;
  }
}

/// A supported hangboard with its holds and photo sources.
@freezed
abstract class BoardDefinition with _$BoardDefinition {
  const factory BoardDefinition({
    required String id,
    required String name,
    required String manufacturer,
    required String description,
    required List<HoldDefinition> holds,

    /// Bundled photo, used offline and when the signed URL has expired.
    String? photoAsset,

    /// Short-lived signed URL of the published photo, from the backend.
    String? photoUrl,
    @Default(1.0) double photoAspectRatio,
    @Default(false) bool isVerified,
    @Default(true) bool isAvailable,
    @Default(1) int serverVersion,
  }) = _BoardDefinition;

  factory BoardDefinition.fromJson(Map<String, dynamic> json) =>
      _$BoardDefinitionFromJson(json);
}
