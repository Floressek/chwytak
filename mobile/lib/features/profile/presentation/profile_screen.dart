import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/app_config.dart';
import '../../../core/sync/sync_operation.dart';
import '../../../core/sync/sync_providers.dart';
import '../../auth/application/auth_controller.dart';
import '../../history/application/history_providers.dart';
import '../../sync/application/sync_controller.dart';
import '../../workouts/application/workouts_providers.dart';
import '../application/backend_health.dart';
import '../application/theme_controller.dart';

enum _SignOutChoice { syncFirst, discard }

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
    final result = await ref.read(backendHealthServiceProvider).check();
    if (!mounted) return;
    setState(() {
      _checkingBackend = false;
      _healthResult = result;
    });
  }

  Future<void> _startGoogleLogin() async {
    try {
      await ref.read(authControllerProvider.notifier).signIn();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Zalogowano. Katalog i treningi zostały odświeżone.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        final signedIn = ref.read(authControllerProvider);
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Signing out removes this account's data from the device, so unsent
  /// changes are offered for upload first.
  Future<void> _signOut() async {
    final auth = ref.read(authControllerProvider.notifier);
    final unsynced = await auth.unsyncedChanges();
    if (!mounted) return;
    if (unsynced > 0) {
      final choice = await showDialog<_SignOutChoice>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Niewysłane zmiany'),
          content: Text(
            'Na tym urządzeniu są zmiany, które nie dotarły na serwer '
            '($unsynced). Wylogowanie usuwa dane konta z urządzenia, więc '
            'te zmiany przepadną.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Anuluj'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _SignOutChoice.discard),
              child: const Text('Wyloguj mimo to'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _SignOutChoice.syncFirst),
              child: const Text('Synchronizuj i wyloguj'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == _SignOutChoice.syncFirst) {
        setState(() => _syncing = true);
        try {
          await ref.read(syncControllerProvider.notifier).synchronize();
        } catch (_) {
          // What is still unsent is checked below.
        } finally {
          if (mounted) setState(() => _syncing = false);
        }
        final left = await auth.unsyncedChanges();
        if (left > 0) {
          _showMessage(
            'Nie udało się wysłać wszystkich zmian ($left). '
            'Wylogowanie zostało przerwane.',
          );
          return;
        }
      }
    }
    try {
      final revoked = await auth.signOut();
      _showMessage(
        revoked
            ? 'Wylogowano. Dane konta usunięto z tego urządzenia.'
            : 'Wylogowano bez połączenia z serwerem. Dane konta usunięto '
                  'z tego urządzenia.',
      );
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
      await ref.read(syncControllerProvider.notifier).synchronize();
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
      final controller = ref.read(workoutsControllerProvider);
      final conflicts = await controller.conflicts();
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
              'Plan „${conflict.planName}” został zmieniony również na serwerze.\n\n'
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
        await controller.resolveConflict(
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

  Future<void> _handleFailedOperations() async {
    final retry = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Zmiany odrzucone przez serwer'),
        content: const Text(
          'Serwer odrzucił te zmiany. Możesz spróbować wysłać je ponownie '
          'albo zachować je tylko na tym urządzeniu.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Później'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Zachowaj lokalnie'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Wyślij ponownie'),
          ),
        ],
      ),
    );
    if (retry == null) return;
    final sync = ref.read(syncControllerProvider.notifier);
    try {
      await (retry ? sync.retryFailed() : sync.discardFailed());
    } catch (error) {
      _showMessage('Nie udało się wysłać zmian: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(authControllerProvider);
    final refreshing = ref.watch(syncControllerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final status = ref.watch(syncStatusProvider).value ?? const SyncStatus();
    final privatePlans = (ref.watch(workoutsProvider).value ?? const [])
        .where((workout) => !workout.isSystem)
        .length;
    final historyCount = (ref.watch(historyProvider).value ?? const []).length;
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
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          signedIn ? 'Konto Google' : 'Tryb lokalny',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          signedIn ? 'Zalogowano do Chwytaka' : 'Plany i historia są na tym urządzeniu. Zaloguj się, by je synchronizować.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    signedIn
                        ? Icons.cloud_done_rounded
                        : Icons.offline_bolt_rounded,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (!signedIn)
            FilledButton.icon(
              onPressed: _startGoogleLogin,
              icon: const Icon(Icons.login_rounded),
              label: const Text('Zaloguj przez Google'),
            )
          else ...[
            FilledButton.icon(
              onPressed: _syncing || refreshing ? null : _synchronize,
              icon: const Icon(Icons.sync_rounded),
              label: Text(
                _syncing || refreshing
                    ? 'Synchronizowanie…'
                    : 'Synchronizuj teraz',
              ),
            ),
            TextButton(onPressed: _signOut, child: const Text('Wyloguj się')),
          ],
          const SizedBox(height: 24),
          Text('Wygląd', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final mode in ThemeMode.values)
                ChoiceChip(
                  label: Text(switch (mode) {
                    ThemeMode.system => 'System',
                    ThemeMode.light => 'Jasny',
                    ThemeMode.dark => 'Ciemny',
                  }),
                  selected: themeMode == mode,
                  showCheckmark: false,
                  onSelected: (_) =>
                      ref.read(themeControllerProvider).select(mode),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Card(
            child: ExpansionTile(
              title: const Text('Diagnostyka połączenia'),
              leading: const Icon(Icons.wifi_tethering_rounded),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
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
                      _checkingBackend ? 'Sprawdzanie…' : 'Sprawdź połączenie',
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
                            ? Theme.of(context).colorScheme.primary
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
              ],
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
                  trailing: Text('$privatePlans'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: const Text('Historia wykonań'),
                  trailing: Text('$historyCount'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: const Text('Oczekujące operacje'),
                  trailing: Text('${status.pending}'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.warning_amber_rounded),
                  title: const Text('Konflikty synchronizacji'),
                  trailing: Text('${status.conflicts}'),
                  onTap: status.conflicts == 0 || _resolvingConflicts
                      ? null
                      : _resolveConflicts,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.block_rounded),
                  title: const Text('Odrzucone przez serwer'),
                  trailing: Text('${status.failed}'),
                  onTap: status.failed == 0 ? null : _handleFailedOperations,
                ),
              ],
            ),
          ),
          if (status.conflicts > 0) ...[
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
              label: const Text('Rozwiąż konflikty planów'),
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
