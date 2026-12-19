import 'board.dart';

/// Boards cached on the device: bundled ones plus versions from the API.
abstract interface class BoardRepository {
  /// Emits the cached boards now and after every change.
  Stream<List<BoardDefinition>> watchAll();

  /// Adds bundled boards missing from the cache; a downloaded version is
  /// never replaced by the bundled draft, even offline.
  Future<void> seedBuiltIns();

  /// Downloads published boards and stores each one that maps. Returns the
  /// errors of items or pages that failed; the rest is kept.
  Future<List<Object>> refreshFromApi();
}

extension BoardLookup on Iterable<BoardDefinition> {
  BoardDefinition? byId(String id) {
    for (final board in this) {
      if (board.id == id) return board;
    }
    return null;
  }
}
