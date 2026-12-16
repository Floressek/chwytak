import '../../workouts/domain/models.dart';

/// Maps the latest published server snapshot onto the two supported local
/// hangboards. Published geometry/classification wins; local labels and bundled
/// photos remain as an offline fallback.
class BoardApiMapper {
  const BoardApiMapper._();

  static BoardDefinition? fromApi(
    Map<String, dynamic> json, {
    required List<BoardDefinition> localBoards,
  }) {
    final id = json['id'] as String?;
    if (id == null) return null;
    BoardDefinition? local;
    for (final item in localBoards) {
      if (item.id == id) {
        local = item;
        break;
      }
    }
    // The mobile MVP deliberately supports Beastmaker 1000 and 2000 only.
    if (local == null) return null;

    final rawHolds = json['holds'];
    if (rawHolds is! List) {
      throw FormatException('Tablica $id nie zawiera listy chwytów.');
    }
    final localById = {for (final hold in local.holds) hold.id: hold};
    final holds = <HoldDefinition>[];
    for (final raw in rawHolds) {
      if (raw is! Map) continue;
      final holdId = raw['id'] as String?;
      if (holdId == null) continue;
      final localHold = localById[holdId];
      final position = raw['position'];
      final geometry = position is Map ? position : raw;
      final x = _number(geometry['x'] ?? geometry['left']);
      final y = _number(geometry['y'] ?? geometry['top']);
      final width = _number(geometry['width']);
      final height = _number(geometry['height']);

      // Use current admin geometry when provided; otherwise retain the bundled
      // target for this known hold. Unknown hold IDs need valid server geometry.
      final hasRemoteGeometry =
          x != null &&
          y != null &&
          width != null &&
          height != null &&
          x >= 0 &&
          y >= 0 &&
          width > 0 &&
          height > 0 &&
          x + width <= 1.000001 &&
          y + height <= 1.000001;
      if (!hasRemoteGeometry && localHold == null) continue;

      final type = (raw['type'] as String? ?? 'UNKNOWN').toUpperCase();
      final shape = switch (type) {
        'EDGE' => HoldShape.edge,
        'POCKET' => HoldShape.pocket,
        'JUG' => HoldShape.jug,
        'SLOPER' || 'SLOPE' => HoldShape.slope,
        'PINCH' => HoldShape.pinch,
        _ => HoldShape.unknown,
      };
      holds.add(
        HoldDefinition(
          id: holdId,
          label: (raw['name'] as String?)?.trim().isNotEmpty == true
              ? (raw['name'] as String).trim()
              : (localHold?.label ?? holdId),
          shape: shape,
          left: hasRemoteGeometry ? x : localHold!.left,
          top: hasRemoteGeometry ? y : localHold!.top,
          width: hasRemoteGeometry ? width : localHold!.width,
          height: hasRemoteGeometry ? height : localHold!.height,
          polygon: hasRemoteGeometry ? null : localHold?.polygon,
        ),
      );
    }
    if (holds.isEmpty) {
      throw FormatException(
        'Opublikowana wersja tablicy $id nie ma poprawnych chwytów.',
      );
    }

    return BoardDefinition(
      id: id,
      name: json['name'] as String? ?? local.name,
      manufacturer: local.manufacturer,
      description: local.description,
      holds: holds,
      photoAsset: local.photoAsset,
      photoUrl: json['image_url'] as String?,
      photoAspectRatio: local.photoAspectRatio,
      serverVersion: json['version'] as int? ?? local.serverVersion,
      isVerified: holds.every((hold) => hold.shape != HoldShape.unknown),
      isAvailable: true,
    );
  }

  static double? _number(Object? value) =>
      value is num ? value.toDouble() : null;
}
