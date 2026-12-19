import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';

part 'boards_dao.g.dart';

/// Queries of the board cache; the repository maps rows to domain boards.
@DriftAccessor(tables: [Boards])
class BoardsDao extends DatabaseAccessor<AppDatabase> with _$BoardsDaoMixin {
  BoardsDao(super.attachedDatabase);

  Stream<List<BoardRow>> watchAll() =>
      (select(boards)..orderBy([(row) => OrderingTerm.asc(row.id)])).watch();

  Future<void> upsert(BoardsCompanion row) =>
      into(boards).insertOnConflictUpdate(row);

  Future<void> insertIfAbsent(BoardsCompanion row) =>
      into(boards).insert(row, mode: InsertMode.insertOrIgnore);

  Future<void> deleteExcept(Iterable<String> ids) =>
      (delete(boards)..where((row) => row.id.isNotIn(ids))).go();
}
