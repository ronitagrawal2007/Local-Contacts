import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:local_contacts/core/api_exception.dart';
import 'package:local_contacts/data/api_service.dart';
import 'package:local_contacts/data/local/hive_contacts_store.dart';
import 'package:local_contacts/data/local/hive_sync_queue.dart';
import 'package:local_contacts/data/repository/contact_repository_impl.dart';
import 'package:local_contacts/data/sync/sync_service.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:mocktail/mocktail.dart';

class MockApiService extends Mock implements ApiService {}

Contact contact(
  int id, {
  String name = 'Test User',
  String email = 'test@example.com',
  String phone = '5551234567',
  SyncStatus status = SyncStatus.synced,
}) {
  return Contact(
    id: id,
    name: name,
    email: email,
    phone: phone,
    avatar: '',
    syncStatus: status,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  late Directory tempDir;
  late MockApiService api;
  late HiveContactsStore store;
  late ContactRepositoryImpl repo;
  late SyncService service;
  late List<Duration> delays;
  late List<String> calls;
  final openedBoxes = <Box<dynamic>>[];
  var boxCounter = 0;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local_contacts_sync_');
    Hive.init(tempDir.path);
    final contactsBox = await Hive.openBox<dynamic>('contacts_${boxCounter++}');
    final syncBox = await Hive.openBox<dynamic>('sync_${boxCounter++}');
    openedBoxes.addAll([contactsBox, syncBox]);

    api = MockApiService();
    store = HiveContactsStore(contactsBox);
    repo = ContactRepositoryImpl(
      api: api,
      store: store,
      queue: HiveSyncQueue(syncBox),
    );
    delays = [];
    calls = [];
    service = SyncService(
      api: api,
      repository: repo,
      delay: (duration) async => delays.add(duration),
    );
  });

  tearDown(() async {
    // deleteFromDisk closes the box and then removes its file.
    for (final box in openedBoxes) {
      await box.deleteFromDisk();
    }
    openedBoxes.clear();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  void stubSuccessfulApi() {
    when(() => api.createUser(any())).thenAnswer((invocation) async {
      final payload =
          invocation.positionalArguments.first as Map<String, dynamic>;
      calls.add('create:${payload['name']}');
      return {'id': 209};
    });
    when(() => api.updateUser(any(), any())).thenAnswer((invocation) async {
      final id = invocation.positionalArguments[0] as int;
      final payload = invocation.positionalArguments[1] as Map<String, dynamic>;
      calls.add('update:$id:${payload['name']}');
      return {'id': id};
    });
    when(() => api.deleteUser(any())).thenAnswer((invocation) async {
      final id = invocation.positionalArguments[0] as int;
      calls.add('delete:$id');
      return {'isDeleted': true};
    });
  }

  test('flush sends create, update and delete ops in FIFO order', () async {
    stubSuccessfulApi();
    final created = await repo.createContact(contact(0, name: 'New Local'));
    await store.put(contact(1, name: 'Server One'));
    await repo.updateContact(contact(1, name: 'Edited One'));
    await store.put(contact(5, name: 'To Delete'));
    await repo.deleteContact(5);

    final result = await service.flush();

    expect(calls, ['create:New Local', 'update:1:Edited One', 'delete:5']);
    expect(result.succeeded, 3);
    expect(result.failed, 0);
    expect(delays, isEmpty);
    expect(repo.getPendingOps(), isEmpty);
    expect(store.readById(created.id)!.syncStatus, SyncStatus.synced);
    expect(store.readById(1)!.syncStatus, SyncStatus.synced);
    expect(store.readById(5), isNull);
  });

  test(
    'flush retries with backoff, fails, then succeeds after reset',
    () async {
      var fail = true;
      when(() => api.createUser(any())).thenAnswer((_) async {
        if (fail) {
          throw const ApiException(
            kind: ApiExceptionKind.network,
            message: 'No internet connection.',
          );
        }
        return {'id': 209};
      });
      final created = await repo.createContact(contact(0, name: 'Retry Me'));

      final first = await service.flush();

      expect(delays, [const Duration(seconds: 2), const Duration(seconds: 4)]);
      expect(first.succeeded, 0);
      expect(first.failed, 1);
      verify(() => api.createUser(any())).called(3);
      var op = repo.getPendingOps().single;
      expect(op.status, 'failed');
      expect(op.retries, 3);
      expect(store.readById(created.id)!.syncStatus, SyncStatus.failed);

      await repo.resetFailedOps();
      op = repo.getPendingOps().single;
      expect(op.status, 'pending');
      expect(op.retries, 0);
      expect(store.readById(created.id)!.syncStatus, SyncStatus.pending);

      fail = false;
      delays.clear();
      final second = await service.flush();

      expect(delays, isEmpty);
      expect(second.succeeded, 1);
      expect(second.failed, 0);
      expect(repo.getPendingOps(), isEmpty);
      expect(store.readById(created.id)!.syncStatus, SyncStatus.synced);
      expect(store.readById(created.id)!.id, created.id);
      // Verification consumes the three failed attempts, so this is the retry.
      verify(() => api.createUser(any())).called(1);
    },
  );

  test('flush skips an op that was already failed until it is reset', () async {
    when(() => api.createUser(any())).thenAnswer((_) async => {'id': 209});
    final created = await repo.createContact(
      contact(0, name: 'Already Failed'),
    );
    final opId = repo.getPendingOps().single.opId;
    for (var i = 0; i < SyncOp.maxRetries; i++) {
      await repo.markOpFailed(opId);
    }

    final skipped = await service.flush();

    expect(skipped.succeeded, 0);
    expect(skipped.failed, 0);
    verifyNever(() => api.createUser(any()));
    expect(delays, isEmpty);
    expect(repo.getPendingOps().single.status, 'failed');
    expect(store.readById(created.id)!.syncStatus, SyncStatus.failed);

    await repo.resetFailedOps();
    final retried = await service.flush();

    expect(retried.succeeded, 1);
    expect(retried.failed, 0);
    verify(() => api.createUser(any())).called(1);
    expect(repo.getPendingOps(), isEmpty);
    expect(store.readById(created.id)!.syncStatus, SyncStatus.synced);
  });

  test('negative-id update and delete ops resolve without API calls', () async {
    stubSuccessfulApi();
    final created = await repo.createContact(contact(0, name: 'Local Only'));
    final createResult = await service.flush();

    expect(createResult.succeeded, 1);
    expect(createResult.failed, 0);
    expect(calls, ['create:Local Only']);
    expect(created.id, lessThan(0));
    expect(store.readById(created.id)!.syncStatus, SyncStatus.synced);
    calls.clear();

    await repo.updateContact(created.copyWith(name: 'Local Edited'));
    expect(repo.getPendingOps().single.type, SyncOpType.update);
    final updateResult = await service.flush();

    expect(calls, isEmpty);
    expect(updateResult.succeeded, 1);
    expect(updateResult.failed, 0);
    expect(delays, isEmpty);
    expect(repo.getPendingOps(), isEmpty);
    expect(store.readById(created.id)!.name, 'Local Edited');
    expect(store.readById(created.id)!.syncStatus, SyncStatus.synced);

    await repo.deleteContact(created.id);
    final deleteOp = repo.getPendingOps().single;
    expect(deleteOp.type, SyncOpType.delete);
    expect(deleteOp.contactId, created.id);
    final deleteResult = await service.flush();

    expect(calls, isEmpty);
    expect(deleteResult.succeeded, 1);
    expect(deleteResult.failed, 0);
    expect(repo.getPendingOps(), isEmpty);
    expect(store.readById(created.id), isNull);
    verifyNever(() => api.updateUser(any(), any()));
    verifyNever(() => api.deleteUser(any()));
  });

  test('backoffFor doubles each retry and caps at 30 seconds', () {
    expect(SyncService.backoffFor(1), const Duration(seconds: 2));
    expect(SyncService.backoffFor(2), const Duration(seconds: 4));
    expect(SyncService.backoffFor(3), const Duration(seconds: 8));
    expect(SyncService.backoffFor(6), const Duration(seconds: 30));
  });

  test('a second flush during an active flush sends nothing twice', () async {
    final gate = Completer<void>();
    var createCalls = 0;
    when(() => api.createUser(any())).thenAnswer((_) async {
      createCalls++;
      await gate.future;
      return {'id': 209};
    });
    final created = await repo.createContact(contact(0, name: 'One Shot'));

    final firstFlush = service.flush();
    final overlapping = await service.flush();

    expect(overlapping.succeeded, 0);
    expect(overlapping.failed, 0);
    expect(createCalls, 1);

    gate.complete();
    final firstResult = await firstFlush;

    expect(firstResult.succeeded, 1);
    expect(firstResult.failed, 0);
    expect(createCalls, 1);
    expect(repo.getPendingOps(), isEmpty);
    expect(store.readById(created.id)!.syncStatus, SyncStatus.synced);
  });
}
