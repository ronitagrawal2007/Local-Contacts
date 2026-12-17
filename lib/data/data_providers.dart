import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/contact_repository.dart';
import 'api_service.dart';
import 'local/hive_contacts_store.dart';
import 'local/hive_sync_queue.dart';
import 'repository/contact_repository_impl.dart';
import 'sync/sync_service.dart';

/// The single ApiService used by the app.
final apiServiceProvider = Provider<ApiService>((ref) {
  return ApiService();
});

/// Filled in main() with the store opened after Hive.initFlutter().
/// Throws if some code reads it before the override is installed.
final contactsStoreProvider = Provider<HiveContactsStore>((ref) {
  throw UnimplementedError(
    'contactsStoreProvider must be overridden in main()',
  );
});

/// Filled in main() with the queue over the already-opened sync_box.
final syncQueueProvider = Provider<HiveSyncQueue>((ref) {
  throw UnimplementedError('syncQueueProvider must be overridden in main()');
});

/// Screens and use-cases depend on the ContactRepository interface only.
final contactRepositoryProvider = Provider<ContactRepository>((ref) {
  return ContactRepositoryImpl(
    api: ref.watch(apiServiceProvider),
    store: ref.watch(contactsStoreProvider),
    queue: ref.watch(syncQueueProvider),
  );
});

/// Sends queued changes using the same API and repository as the screens.
final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(
    api: ref.watch(apiServiceProvider),
    repository: ref.watch(contactRepositoryProvider),
  );
});
