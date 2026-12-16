import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/config/app_config.dart';
import '../../../core/network/backend_health_service.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});
  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool _checkingBackend = false;
  bool _syncing = false;
  bool _resolvingConflicts = false;
  BackendHealthResult? _healthResult;

  Future<void> _checkBackend() async {
    setState(() => _checkingBackend = true);
    final result = await BackendHealthService().check();
    if (!mounted) return;
    setState(() {
      _checkingBackend = false;
      _healthResult = result;
    });
  }

  Future<void> _startGoogleLogin() async {
    try {
      await ref.read(appControllerProvider.notifier).signInWithGoogle();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Zalogowano. Katalog i treningi zostały odświeżone.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        final signedIn = ref.read(appControllerProvider).isAuthenticated;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              signedIn
                  ? 'Zalogowano, ale nie udało się pobrać wszystkich danych: $error'
                  : 'Logowanie nie powiodło się: $error',
            ),
          ),
        );
      }
    }
  }

  Future<void> _signOut() async {
    try {
      await ref.read(appControllerProvider.notifier).signOut();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Wylogowano. Lokalne plany pozostają na urządzeniu.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się wylogować: $error')),
        );
      }
    }
  }

  Future<void> _synchronize() async {
    setState(() => _syncing = true);
    try {
      await ref.read(appControllerProvider.notifier).refreshFromApi();
      await ref.read(syncCoordinatorProvider).synchronizePendingChanges();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Synchronizacja zakończona.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Synchronizacja nie powiodła się: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _resolveConflicts() async {
    setState(() => _resolvingConflicts = true);
    try {
      final controller = ref.read(appControllerProvider.notifier);
      final conflicts = await controller.getWorkoutConflicts();
      if (!mounted) return;
      if (conflicts.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Brak konfliktów planów do rozstrzygnięcia. Pozostałe wpisy wymagają diagnostyki.',
            ),
          ),
        );
        return;
      }

      for (final conflict in conflicts) {
        if (!mounted) return;
        final keepLocal = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Konflikt wersji treningu'),
            content: Text(
              'Plan „${conflict.workoutName}” został zmieniony również na serwerze.\n\n'
              'Zachowaj lokalną wersję jako kolejną wersję planu albo zastąp lokalne dane aktualną wersją z serwera.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, null),
                child: const Text('PÓŹNIEJ'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('UŻYJ WERSJI Z SERWERA'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('ZACHOWAJ MOJĄ'),
              ),
            ],
          ),
        );
        if (keepLocal == null) break;
        await controller.resolveWorkoutConflict(
          conflict.operationId,
          keepLocal: keepLocal,
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nie udało się rozwiązać konfliktu: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _resolvingConflicts = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appControllerProvider);
    final controller = ref.read(appControllerProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('Profil i ustawienia')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primaryContainer,
                    child: Icon(
                      Icons.person_rounded,
                      size: 29,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.isAuthenticated
                              ? 'Konto Google'
                              : 'Tryb lokalny',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          state.isAuthenticated
                              ? 'Zalogowano do Chwytaka'
                              : 'Plany i historia dostępne lokalnie',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    state.isAuthenticated
                        ? Icons.cloud_done_rounded
                        : Icons.offline_bolt_rounded,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Konto', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          if (!state.isAuthenticated)
            OutlinedButton.icon(
              onPressed: _startGoogleLogin,
              icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
              label: const Text('ZALOGUJ PRZEZ GOOGLE'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
            )
          else
            OutlinedButton.icon(
              onPressed: _signOut,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('WYLOGUJ'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
            ),
          const SizedBox(height: 24),
          Text('Wygląd', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Motyw aplikacji',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.brightness_auto_rounded),
                        label: Text('System'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.light_mode_outlined),
                        label: Text('Jasny'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_outlined),
                        label: Text('Ciemny'),
                      ),
                    ],
                    selected: {state.themeMode},
                    onSelectionChanged: (selection) =>
                        controller.setThemeMode(selection.first),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Połączenie z backendem',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Adres API',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    AppConfig.apiBaseUrl,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _checkingBackend ? null : _checkBackend,
                      icon: _checkingBackend
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.wifi_tethering_rounded),
                      label: Text(
                        _checkingBackend
                            ? 'Sprawdzanie…'
                            : 'SPRAWDŹ POŁĄCZENIE',
                      ),
                    ),
                  ),
                  if (_healthResult != null) ...[
                    const SizedBox(height: 9),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          _healthResult!.isHealthy
                              ? Icons.check_circle_rounded
                              : Icons.error_outline_rounded,
                          color: _healthResult!.isHealthy
                              ? Colors.green
                              : Theme.of(context).colorScheme.error,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _healthResult!.message,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _syncing
                          ? null
                          : state.isAuthenticated
                          ? _synchronize
                          : _startGoogleLogin,
                      icon: _syncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              state.isAuthenticated
                                  ? Icons.sync_rounded
                                  : Icons.login_rounded,
                            ),
                      label: Text(
                        _syncing
                            ? 'Synchronizowanie…'
                            : state.isAuthenticated
                            ? 'SYNCHRONIZUJ TERAZ'
                            : 'ZALOGUJ I SYNCHRONIZUJ',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('Dane lokalne', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.fitness_center_rounded),
                  title: const Text('Moje plany'),
                  trailing: Text(
                    '${state.workouts.where((workout) => !workout.isSystem).length}',
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('Historia wykonań'),
                  trailing: Text('${state.history.length}'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: const Text('Oczekujące operacje'),
                  trailing: Text('${state.pendingSyncCount}'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.warning_amber_rounded),
                  title: const Text('Konflikty synchronizacji'),
                  trailing: Text('${state.conflictSyncCount}'),
                  onTap: state.conflictSyncCount == 0 || _resolvingConflicts
                      ? null
                      : _resolveConflicts,
                ),
              ],
            ),
          ),
          if (state.conflictSyncCount > 0) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _resolvingConflicts ? null : _resolveConflicts,
              icon: _resolvingConflicts
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.rule_rounded),
              label: const Text('ROZWIĄŻ KONFLIKTY PLANÓW'),
            ),
          ],
          const SizedBox(height: 24),
          Center(
            child: Text(
              'Chwytak · wersja 0.1.0',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
