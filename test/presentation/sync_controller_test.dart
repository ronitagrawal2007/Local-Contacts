import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:local_contacts/data/api_service.dart';
import 'package:local_contacts/data/data_providers.dart';
import 'package:local_contacts/data/local/hive_contacts_store.dart';
import 'package:local_contacts/data/local/hive_sync_queue.dart';
import 'package:local_contacts/data/repository/contact_repository_impl.dart';
import 'package:local_contacts/data/sync/sync_service.dart';
import 'package:local_contacts/domain/contact_repository.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:local_contacts/presentation/providers/connectivity_provider.dart';
import 'package:local_contacts/presentation/providers/sync_controller.dart';
import 'package:mocktail/mocktail.dart';

class MockApiService extends Mock implements ApiService {}

/// Counts flush calls so coalescing can be asserted directly.
class CountingSyncService extends SyncService {
  // The extra delay argument prevents using super parameters here.
  // ignore: use_super_parameters
  CountingSyncService({
    required ApiService api,
    required ContactRepository repository,
  }) : super(api: api, repository: repository, delay: (_) async {});

  int flushCalls = 0;

  @override
  Future<SyncResult> flush() {
    flushCalls++;
    return super.flush();
  }
}

Contact contact(int id, {String name = 'Test User'}) {
  return Contact(
    id: id,
    name: name,
    email: 'test@example.com',
    phone: '5551234567',
    avatar: '',
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  late Directory tempDir;
  late MockApiService api;
  late ContactRepositoryImpl repo;
  late CountingSyncService service;
  late ProviderContainer container;
  late StreamController<bool> connectivity;
  final openedBoxes = <Box<dynamic>>[];
  var boxCounter = 0;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local_contacts_sync_ctl_');
    Hive.init(tempDir.path);
    final contactsBox = await Hive.openBox<dynamic>('contacts_${boxCounter++}');
    final syncBox = await Hive.openBox<dynamic>('sync_${boxCounter++}');
    openedBoxes.addAll([contactsBox, syncBox]);

    api = MockApiService();
    when(() => api.createUser(any())).thenAnswer((_) async => {'id': 209});
    repo = ContactRepositoryImpl(
      api: api,
      store: HiveContactsStore(contactsBox),
      queue: HiveSyncQueue(syncBox),
    );
    service = CountingSyncService(api: api, repository: repo);
  });

  tearDown(() async {
    container.dispose();
    await connectivity.close();
    for (final box in openedBoxes) {
      await box.deleteFromDisk();
    }
    openedBoxes.clear();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> waitForRevision(int target) async {
    for (var i = 0; i < 200; i++) {
      if (container.read(syncControllerProvider).revision >= target) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('sync revision $target was not reached');
  }

  Future<void> waitUntil(bool Function() condition) async {
    for (var i = 0; i < 200; i++) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('condition was not met');
  }

  Future<void> start({required bool online}) async {
    connectivity = StreamController<bool>();
    container = ProviderContainer(
      overrides: [
        contactRepositoryProvider.overrideWithValue(repo),
        syncServiceProvider.overrideWithValue(service),
        connectivityProvider.overrideWith((ref) => connectivity.stream),
      ],
    );
    connectivity.add(online);
    await container.read(connectivityProvider.future);
    container.read(syncControllerProvider);

    // An online start flushes the empty queue once. Wait for that revision so
    // the test only measures the flush caused by scheduleFlush.
    if (online) {
      await waitForRevision(1);
    }
  }

  test('online save schedules one flush that syncs the create', () async {
    await start(online: true);
    final created = await repo.createContact(contact(0, name: 'Online New'));
    final baseline = service.flushCalls;

    expect(repo.getPendingOps(), hasLength(1));
    expect(repo.getContactById(created.id)!.syncStatus, SyncStatus.pending);

    container.read(syncControllerProvider.notifier).scheduleFlush();
    await waitUntil(
      () =>
          repo.getPendingOps().isEmpty &&
          repo.getContactById(created.id)!.syncStatus == SyncStatus.synced,
    );

    expect(service.flushCalls, baseline + 1);
    verify(() => api.createUser(any())).called(1);
  });

  test('offline save stays pending and never calls the API', () async {
    await start(online: false);
    final created = await repo.createContact(contact(0, name: 'Offline New'));
    final baseline = service.flushCalls;

    container.read(syncControllerProvider.notifier).scheduleFlush();
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(repo.getPendingOps().single.status, 'pending');
    expect(repo.getContactById(created.id)!.syncStatus, SyncStatus.pending);
    expect(service.flushCalls, baseline);
    verifyNever(() => api.createUser(any()));
  });

  test('double scheduleFlush coalesces into one flush', () async {
    await start(online: true);
    final created = await repo.createContact(contact(0, name: 'One Flush'));
    final baseline = service.flushCalls;
    final controller = container.read(syncControllerProvider.notifier);

    controller.scheduleFlush();
    controller.scheduleFlush();
    await waitUntil(
      () =>
          repo.getPendingOps().isEmpty &&
          repo.getContactById(created.id)!.syncStatus == SyncStatus.synced,
    );

    expect(service.flushCalls, baseline + 1);
    expect(repo.getContactById(created.id)!.syncStatus, SyncStatus.synced);
    verify(() => api.createUser(any())).called(1);
  });

  test(
    'mutation during an active flush schedules one follow-up flush',
    () async {
      await start(online: true);
      final gate = Completer<void>();
      final firstCallStarted = Completer<void>();
      var createCalls = 0;
      when(() => api.createUser(any())).thenAnswer((_) async {
        createCalls++;
        if (createCalls == 1) {
          firstCallStarted.complete();
          await gate.future;
        }
        return {'id': 209};
      });

      final first = await repo.createContact(contact(0, name: 'First'));
      final baseline = service.flushCalls;
      final controller = container.read(syncControllerProvider.notifier);

      controller.scheduleFlush();
      await firstCallStarted.future;
      expect(container.read(syncControllerProvider).isSyncing, isTrue);

      final second = await repo.createContact(contact(0, name: 'Second'));
      controller.scheduleFlush();
      controller.scheduleFlush();

      gate.complete();
      await waitUntil(
        () =>
            repo.getPendingOps().isEmpty &&
            repo.getContactById(first.id)!.syncStatus == SyncStatus.synced &&
            repo.getContactById(second.id)!.syncStatus == SyncStatus.synced &&
            !container.read(syncControllerProvider).isSyncing,
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(repo.getContactById(first.id)!.syncStatus, SyncStatus.synced);
      expect(repo.getContactById(second.id)!.syncStatus, SyncStatus.synced);
      expect(service.flushCalls, baseline + 2);
      verify(() => api.createUser(any())).called(2);
    },
  );
}
