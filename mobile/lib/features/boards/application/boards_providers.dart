import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../domain/board.dart';
import '../domain/board_repository.dart';

/// Provided by the app's composition root.
final boardRepositoryProvider = Provider<BoardRepository>(
  (ref) => throw UnimplementedError('The app provides the board repository'),
);

final boardsProvider = StreamProvider<List<BoardDefinition>>(
  (ref) => ref.watch(boardRepositoryProvider).watchAll(),
);

/// The chosen board, or the first one while nothing valid is chosen; empty
/// only when no board is cached.
final selectedBoardIdProvider = Provider<String>((ref) {
  final boards = ref.watch(boardsProvider).value ?? const [];
  final saved = ref
      .watch(preferenceProvider(PreferenceKeys.selectedBoardId))
      .value;
  if (saved != null && boards.byId(saved) != null) return saved;
  return boards.isEmpty ? '' : boards.first.id;
});

final boardsControllerProvider = Provider<BoardsController>(
  (ref) => BoardsController(ref.watch(preferencesStoreProvider)),
);

class BoardsController {
  const BoardsController(this._preferences);

  final PreferencesStore _preferences;

  /// Remembers the board on this device; it stays after signing out.
  Future<void> select(String boardId) =>
      _preferences.set(PreferenceKeys.selectedBoardId, boardId);
}
