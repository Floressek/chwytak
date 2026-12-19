import '../../../core/database/app_database.dart';
import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';
import '../../../core/sync/outbox_dao.dart';
import '../../history/data/executions_dao.dart';
import '../../workouts/data/sessions_dao.dart';
import '../../workouts/data/workout_plans_dao.dart';
import '../domain/auth_gateway.dart';

class DriftLocalAccountData implements LocalAccountData {
  DriftLocalAccountData(this._db);

  final AppDatabase _db;

  @override
  Future<bool> bindTo(String accountId) => _db.transaction(() async {
    final preferences = PreferencesStore(_db);
    final bound = await preferences.get(PreferenceKeys.accountId);
    if (bound == accountId) return false;
    if (bound != null) await clear();
    await preferences.set(PreferenceKeys.accountId, accountId);
    return bound != null;
  });

  @override
  Future<void> clear() => _db.transaction(() async {
    await WorkoutPlansDao(_db).deletePrivate();
    await ExecutionsDao(_db).deleteAll();
    await SessionsDao(_db).deleteAll();
    await OutboxDao(_db).clear();
    await PreferencesStore(_db).deleteUserScoped();
  });
}
