import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import '../database/database_provider.dart';
import 'preference_keys.dart';

/// Small string settings stored on the device, keyed by [PreferenceKeys].
class PreferencesStore {
  PreferencesStore(this._db);

  final AppDatabase _db;

  SimpleSelectStatement<$PreferencesTable, PreferenceRow> _byKey(String key) =>
      _db.select(_db.preferences)..where((row) => row.key.equals(key));

  Future<String?> get(String key) async =>
      (await _byKey(key).getSingleOrNull())?.value;

  /// Emits the current value and every later change, including deletion.
  Stream<String?> watch(String key) =>
      _byKey(key).watchSingleOrNull().map((row) => row?.value);

  Future<void> set(String key, String value) => _db
      .into(_db.preferences)
      .insertOnConflictUpdate(
        PreferencesCompanion.insert(key: key, value: value),
      );

  Future<void> delete(String key) =>
      (_db.delete(_db.preferences)..where((row) => row.key.equals(key))).go();

  /// Removes one account's preferences and drafts; device settings stay.
  /// Runs inside the caller's transaction when there is one.
  Future<void> deleteUserScoped() =>
      (_db.delete(_db.preferences)..where(
            (row) => PreferenceKeys.userScopedPrefixes.fold(
              row.key.isIn(PreferenceKeys.userScoped),
              (matches, prefix) => matches | row.key.like('$prefix%'),
            ),
          ))
          .go();
}

final preferencesStoreProvider = Provider<PreferencesStore>(
  (ref) => PreferencesStore(ref.watch(appDatabaseProvider)),
);

/// The live value of one preference.
final preferenceProvider = StreamProvider.family<String?, String>(
  (ref, key) => ref.watch(preferencesStoreProvider).watch(key),
);
