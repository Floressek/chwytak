import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app/chwytak_app.dart';
import 'app/composition.dart';
import 'core/database/app_database.dart';
import 'core/network/mobile_api_client.dart';
import 'features/auth/application/auth_controller.dart';
import 'features/auth/data/google_auth_gateway.dart';
import 'features/sync/application/sync_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pl_PL');

  final api = MobileApiClient();
  final auth = GoogleAuthGateway(api);
  final signedIn = await auth.restoreSession();
  final container = ProviderContainer(
    overrides: appOverrides(database: AppDatabase(), api: api, auth: auth),
  );
  await warmUp(container);
  if (signedIn) {
    await container.read(authControllerProvider.notifier).bindRestoredSession();
    // Startup must not wait for the network; partial failures are retried
    // by the next synchronization.
    unawaited(
      container
          .read(syncControllerProvider.notifier)
          .synchronize()
          .catchError((Object _) {}),
    );
  }

  runApp(
    UncontrolledProviderScope(container: container, child: const ChwytakApp()),
  );
}
