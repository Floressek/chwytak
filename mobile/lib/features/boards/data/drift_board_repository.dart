import 'dart:convert';

import '../../../core/database/app_database.dart';
import '../../../core/network/mobile_api_client.dart';
import '../domain/board.dart';
import '../domain/board_catalog.dart';
import '../domain/board_repository.dart';
import 'board_api_mapper.dart';
import 'boards_dao.dart';

class DriftBoardRepository implements BoardRepository {
  DriftBoardRepository(this._db, this._api) : _dao = BoardsDao(_db);

  final AppDatabase _db;
  final MobileApiClient _api;
  final BoardsDao _dao;

  @override
  Stream<List<BoardDefinition>> watchAll() =>
      _dao.watchAll().map((rows) => rows.map(_decode).toList());

  @override
  Future<void> seedBuiltIns() => _db.transaction(() async {
    for (final board in initialBoards) {
      await _dao.insertIfAbsent(_encode(board));
    }
    // Only the bundled board families are supported in this version.
    await _dao.deleteExcept(initialBoards.map((board) => board.id));
  });

  @override
  Future<List<Object>> refreshFromApi() async {
    final List<Map<String, dynamic>> items;
    try {
      items = await _api.getAll('/hangboards');
    } catch (error) {
      return [error];
    }
    final errors = <Object>[];
    for (final item in items) {
      try {
        final board = BoardApiMapper.fromApi(item, localBoards: initialBoards);
        if (board != null) await _dao.upsert(_encode(board));
      } catch (error) {
        errors.add(error);
      }
    }
    return errors;
  }

  static BoardDefinition _decode(BoardRow row) =>
      BoardDefinition.fromJson(jsonDecode(row.payload) as Map<String, dynamic>);

  static BoardsCompanion _encode(BoardDefinition board) =>
      BoardsCompanion.insert(
        id: board.id,
        serverVersion: board.serverVersion,
        payload: jsonEncode(board.toJson()),
        updatedAt: nowMicros(),
      );
}
