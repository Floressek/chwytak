import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/storage/preference_keys.dart';
import '../../../core/storage/preferences_store.dart';

/// The theme chosen on this device; the system theme until one is chosen.
final themeModeProvider = Provider<ThemeMode>((ref) {
  final saved = ref.watch(preferenceProvider(PreferenceKeys.themeMode)).value;
  return ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system;
});

final themeControllerProvider = Provider<ThemeController>(
  (ref) => ThemeController(ref.watch(preferencesStoreProvider)),
);

class ThemeController {
  const ThemeController(this._preferences);

  final PreferencesStore _preferences;

  Future<void> select(ThemeMode mode) =>
      _preferences.set(PreferenceKeys.themeMode, mode.name);
}
