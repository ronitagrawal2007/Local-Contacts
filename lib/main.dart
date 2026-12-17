import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'core/app_router.dart';
import 'data/data_providers.dart';
import 'data/local/hive_contacts_store.dart';
import 'data/local/hive_sync_queue.dart';
import 'presentation/providers/sync_controller.dart';

Future<void> main() async {
  // Required before using plugins such as Hive's path_provider.
  WidgetsFlutterBinding.ensureInitialized();

  // Hive needs its application documents folder before any box is opened.
  await Hive.initFlutter();

  // Both boxes are opened before the app starts and injected via providers.
  final syncBox = await Hive.openBox<dynamic>('sync_box');
  final queue = HiveSyncQueue(syncBox);
  final store = await HiveContactsStore.open();

  runApp(
    ProviderScope(
      overrides: [
        contactsStoreProvider.overrideWithValue(store),
        syncQueueProvider.overrideWithValue(queue),
      ],
      child: const LocalContactsApp(),
    ),
  );
}

/// Root widget: Material 3 light theme with a teal seed colour.
class LocalContactsApp extends ConsumerWidget {
  const LocalContactsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Starting the controller here keeps sync alive app-wide, even on a deep
    // link that opens the detail screen before the list exists.
    ref.watch(syncControllerProvider);

    return MaterialApp.router(
      title: 'Local Contacts',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.light,
      ),
      routerConfig: appRouter,
    );
  }
}
