import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'data/data_providers.dart';
import 'data/local/hive_contacts_store.dart';
import 'presentation/screens/contacts_list_screen.dart';

Future<void> main() async {
  // Required before using plugins such as Hive's path_provider.
  WidgetsFlutterBinding.ensureInitialized();

  // Hive needs its application documents folder before any box is opened.
  await Hive.initFlutter();

  // Stage 1 opens both boxes; later stages add their providers on top.
  await Hive.openBox<dynamic>('sync_box');
  final store = await HiveContactsStore.open();

  runApp(
    ProviderScope(
      overrides: [
        contactsStoreProvider.overrideWithValue(store),
      ],
      child: const LocalContactsApp(),
    ),
  );
}

/// Root widget: Material 3 light theme with a teal seed colour.
class LocalContactsApp extends StatelessWidget {
  const LocalContactsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local Contacts',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.teal,
        brightness: Brightness.light,
      ),
      home: const ContactsListScreen(),
    );
  }
}
