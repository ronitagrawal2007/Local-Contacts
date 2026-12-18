import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_contacts/core/api_exception.dart';
import 'package:local_contacts/data/api_service.dart';
import 'package:local_contacts/data/local/hive_contacts_store.dart';
import 'package:local_contacts/data/local/hive_sync_queue.dart';
import 'package:local_contacts/data/repository/contact_repository_impl.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:mocktail/mocktail.dart';

class MockApiService extends Mock implements ApiService {}

Contact contact(
  int id, {
  String name = 'Test User',
  String email = 'test@example.com',
  String phone = '5551234567',
  String avatar = '',
  SyncStatus status = SyncStatus.synced,
}) {
  return Contact(
    id: id,
    name: name,
    email: email,
    phone: phone,
    avatar: avatar,
    syncStatus: status,
  );
}

Map<String, dynamic> userJson(
  int id, {
  String firstName = 'Test',
  String lastName = 'User',
  String email = 'test@example.com',
  String phone = '5551234567',
  String image = '',
}) {
  return {
    'id': id,
    'firstName': firstName,
    'lastName': lastName,
    'email': email,
    'phone': phone,
    'image': image,
  };
}

Matcher throwsApiException(ApiExceptionKind kind) {
  return throwsA(
    isA<ApiException>().having((error) => error.kind, 'kind', kind),
  );
}

void main() {
  late Directory tempDir;
  late MockApiService api;
  final openedBoxes = <Box<dynamic>>[];
  var boxCounter = 0;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('local_contacts_repo_');
    Hive.init(tempDir.path);
    api = MockApiService();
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

  Future<HiveContactsStore> openStore() async {
    final box = await Hive.openBox<dynamic>('contacts_${boxCounter++}');
    openedBoxes.add(box);
    return HiveContactsStore(box);
  }

  Future<HiveSyncQueue> openQueue() async {
    final box = await Hive.openBox<dynamic>('sync_${boxCounter++}');
    openedBoxes.add(box);
    return HiveSyncQueue(box);
  }

  Future<
    ({ContactRepositoryImpl repo, HiveContactsStore store, HiveSyncQueue queue})
  >
  createRepository() async {
    final store = await openStore();
    final queue = await openQueue();
    return (
      repo: ContactRepositoryImpl(api: api, store: store, queue: queue),
      store: store,
      queue: queue,
    );
  }

  group('fetchPage', () {
    test('maps API fields, fills missing ones and caches rows', () async {
      final h = await createRepository();
      when(() => api.fetchUsers(limit: 10, skip: 0)).thenAnswer(
        (_) async => [
          userJson(
            1,
            firstName: ' Ada ',
            lastName: ' Lovelace ',
            email: 'ada@example.com',
            phone: '1234567',
            image: 'https://example.com/ada.png',
          ),
          userJson(2, firstName: 'Solo', lastName: ''),
          {'id': 3},
        ],
      );

      final result = await h.repo.fetchPage(limit: 10, skip: 0);

      expect(result, [
        contact(
          1,
          name: 'Ada Lovelace',
          email: 'ada@example.com',
          phone: '1234567',
          avatar: 'https://example.com/ada.png',
        ),
        contact(2, name: 'Solo'),
        contact(3, name: '', email: '', phone: ''),
      ]);
      expect(h.store.readAll(), result);
      expect(h.store.readById(1), result[0]);
      verify(() => api.fetchUsers(limit: 10, skip: 0)).called(1);
    });

    test('throws a parse error for a missing or invalid id', () async {
      final h = await createRepository();
      var rows = <Map<String, dynamic>>[];
      when(
        () => api.fetchUsers(limit: 10, skip: 0),
      ).thenAnswer((_) async => rows);

      for (final row in [
        <String, dynamic>{'firstName': 'No id'},
        <String, dynamic>{'id': 'oops'},
        <String, dynamic>{'id': 0},
      ]) {
        rows = [row];
        await expectLater(
          h.repo.fetchPage(limit: 10, skip: 0),
          throwsApiException(ApiExceptionKind.parse),
        );
      }

      expect(h.store.readAll(), isEmpty);
    });

    test('turns a non-2xx API response into a server error', () async {
      final store = await openStore();
      final queue = await openQueue();
      final realApi = ApiService(
        client: MockClient((request) async => http.Response('Nope', 500)),
      );
      final repo = ContactRepositoryImpl(
        api: realApi,
        store: store,
        queue: queue,
      );

      await expectLater(
        repo.fetchPage(limit: 10, skip: 0),
        throwsA(
          isA<ApiException>()
              .having((error) => error.kind, 'kind', ApiExceptionKind.server)
              .having((error) => error.statusCode, 'statusCode', 500),
        ),
      );
      expect(store.readAll(), isEmpty);
    });

    test('appends every negative-id local row on page 1', () async {
      final h = await createRepository();
      final pendingLocal = contact(
        -1,
        name: 'Pending Local',
        status: SyncStatus.pending,
      );
      final failedLocal = contact(
        -2,
        name: 'Failed Local',
        status: SyncStatus.failed,
      );
      final syncedLocal = contact(-3, name: 'Synced Local');
      await h.store.put(pendingLocal);
      await h.store.put(failedLocal);
      await h.store.put(syncedLocal);
      when(() => api.fetchUsers(limit: 10, skip: 0)).thenAnswer(
        (_) async => [userJson(1, firstName: 'Server', lastName: 'One')],
      );

      final result = await h.repo.fetchPage(limit: 10, skip: 0);

      expect(result.map((c) => c.id), [1, -1, -2, -3]);
      expect(result[0], contact(1, name: 'Server One'));
      expect(result[1], pendingLocal);
      expect(result[2], failedLocal);
      expect(result[3], syncedLocal);
      expect(h.store.readById(1), result[0]);
    });

    test('never appends negative-id rows on later pages', () async {
      final h = await createRepository();
      await h.store.put(contact(-1, name: 'Local', status: SyncStatus.pending));
      when(() => api.fetchUsers(limit: 10, skip: 10)).thenAnswer(
        (_) async => [userJson(11, firstName: 'Page', lastName: 'Two')],
      );

      final result = await h.repo.fetchPage(limit: 10, skip: 10);

      expect(result.map((c) => c.id), [11]);
      expect(h.store.readAll().map((c) => c.id), [-1, 11]);
      verify(() => api.fetchUsers(limit: 10, skip: 10)).called(1);
    });

    test('keeps pending and failed local rows over the server copy', () async {
      final h = await createRepository();
      final pendingLocal = contact(
        1,
        name: 'Local Pending',
        status: SyncStatus.pending,
      );
      final failedLocal = contact(
        2,
        name: 'Local Failed',
        status: SyncStatus.failed,
      );
      await h.store.put(pendingLocal);
      await h.store.put(failedLocal);
      await h.store.put(contact(3, name: 'Old Synced'));
      when(() => api.fetchUsers(limit: 10, skip: 0)).thenAnswer(
        (_) async => [
          userJson(1, firstName: 'Server', lastName: 'One'),
          userJson(2, firstName: 'Server', lastName: 'Two'),
          userJson(3, firstName: 'Fresh', lastName: 'Three'),
        ],
      );

      final result = await h.repo.fetchPage(limit: 10, skip: 0);
      final freshSynced = contact(3, name: 'Fresh Three');

      expect(result, [pendingLocal, failedLocal, freshSynced]);
      expect(h.store.readById(1), pendingLocal);
      expect(h.store.readById(2), failedLocal);
      expect(h.store.readById(3), freshSynced);
    });

    test('propagates network failure and leaves the cache untouched', () async {
      final h = await createRepository();
      final saved = contact(5, name: 'Cached');
      await h.store.put(saved);
      when(() => api.fetchUsers(limit: 10, skip: 0)).thenThrow(
        const ApiException(
          kind: ApiExceptionKind.network,
          message: 'No internet connection.',
        ),
      );

      await expectLater(
        h.repo.fetchPage(limit: 10, skip: 0),
        throwsApiException(ApiExceptionKind.network),
      );
      expect(h.store.readAll(), [saved]);
    });
  });

  group('searchContacts', () {
    test(
      'maps server matches and keeps local changes without duplicates',
      () async {
        final h = await createRepository();
        final localPending = contact(
          2,
          name: 'Ada Pending',
          phone: '111',
          status: SyncStatus.pending,
        );
        final syncedOnly = contact(3, name: 'Ada Cached Synced');
        final localNegative = contact(
          -7,
          name: 'Ada Local',
          status: SyncStatus.pending,
        );
        final syncedNegative = contact(-8, name: 'Ada Synced Local');
        await h.store.put(localPending);
        await h.store.put(syncedOnly);
        await h.store.put(localNegative);
        await h.store.put(syncedNegative);
        when(() => api.searchUsers(query: 'ada')).thenAnswer(
          (_) async => [
            userJson(
              1,
              firstName: 'Ada',
              lastName: 'Server',
              email: 'ada.server@example.com',
            ),
            userJson(2, firstName: 'Ada', lastName: 'Old Server'),
          ],
        );

        final result = await h.repo.searchContacts('  ada  ');

        expect(result.isOffline, isFalse);
        expect(result.contacts.map((c) => c.id), [1, 2, -7, -8]);
        expect(
          result.contacts[0],
          contact(1, name: 'Ada Server', email: 'ada.server@example.com'),
        );
        expect(result.contacts[1], localPending);
        expect(result.contacts[2], localNegative);
        expect(result.contacts[3], syncedNegative);
        expect(h.store.readById(1), result.contacts[0]);
        expect(h.store.readById(2), localPending);
        expect(h.store.readById(3), syncedOnly);
      },
    );

    test('falls back to cached matches when offline', () async {
      final h = await createRepository();
      await h.store.put(
        contact(1, name: 'Ada Lovelace', email: 'ada@example.com'),
      );
      await h.store.put(contact(2, name: 'Bob', email: 'bob@example.com'));
      await h.store.put(
        contact(4, name: 'Grace Hopper', email: 'ada.fan@example.com'),
      );
      await h.store.put(
        contact(-3, name: 'ADA Local', status: SyncStatus.pending),
      );

      when(() => api.searchUsers(query: 'ada')).thenThrow(
        const ApiException(
          kind: ApiExceptionKind.network,
          message: 'No internet connection.',
        ),
      );
      final networkResult = await h.repo.searchContacts('  ada ');

      expect(networkResult.isOffline, isTrue);
      expect(networkResult.contacts, hasLength(3));
      expect(networkResult.contacts.map((c) => c.id).toSet(), {1, 4, -3});

      when(() => api.searchUsers(query: 'ada')).thenThrow(
        const ApiException(
          kind: ApiExceptionKind.timeout,
          message: 'Request timed out.',
        ),
      );
      final timeoutResult = await h.repo.searchContacts('ada');

      expect(timeoutResult.isOffline, isTrue);
      expect(timeoutResult.contacts, hasLength(3));
      expect(timeoutResult.contacts.map((c) => c.id).toSet(), {1, 4, -3});
    });

    test(
      'rethrows server and parse errors instead of using the cache',
      () async {
        final h = await createRepository();
        await h.store.put(contact(1, name: 'Ada Lovelace'));

        for (final kind in [ApiExceptionKind.server, ApiExceptionKind.parse]) {
          when(
            () => api.searchUsers(query: 'ada'),
          ).thenThrow(ApiException(kind: kind, message: 'Search failed.'));

          await expectLater(
            h.repo.searchContacts('ada'),
            throwsApiException(kind),
          );
        }
      },
    );
  });

  group('refreshContact', () {
    test('returns a negative-id row without calling the API', () async {
      final h = await createRepository();
      final local = contact(-5, name: 'Local Only', status: SyncStatus.pending);
      await h.store.put(local);

      expect(await h.repo.refreshContact(-5), local);
      expect(await h.repo.refreshContact(-6), isNull);
      verifyZeroInteractions(api);
    });

    test('returns a pending local row without calling the API', () async {
      final h = await createRepository();
      final pending = contact(
        3,
        name: 'Edited Locally',
        status: SyncStatus.pending,
      );
      await h.store.put(pending);

      expect(await h.repo.refreshContact(3), pending);
      verifyZeroInteractions(api);
    });

    test('fetches a synced row and updates the cache on success', () async {
      final h = await createRepository();
      await h.store.put(contact(5, name: 'Old Name'));
      when(() => api.fetchContact(5)).thenAnswer(
        (_) async => userJson(
          5,
          firstName: 'Fresh',
          lastName: 'Name',
          email: 'fresh@example.com',
        ),
      );

      final refreshed = await h.repo.refreshContact(5);

      expect(
        refreshed,
        contact(5, name: 'Fresh Name', email: 'fresh@example.com'),
      );
      expect(h.store.readById(5), refreshed);
      verify(() => api.fetchContact(5)).called(1);
    });

    test('returns null and keeps the cache when the API fails', () async {
      final h = await createRepository();
      final cached = contact(5, name: 'Cached');
      await h.store.put(cached);
      when(() => api.fetchContact(5)).thenThrow(
        const ApiException(
          kind: ApiExceptionKind.server,
          message: 'Server replied with 500.',
          statusCode: 500,
        ),
      );

      expect(await h.repo.refreshContact(5), isNull);
      expect(h.store.readById(5), cached);
      verify(() => api.fetchContact(5)).called(1);
    });
  });

  group('createContact', () {
    test('saves unique negative pending rows and queues create ops', () async {
      final h = await createRepository();
      final first = await h.repo.createContact(
        contact(0, name: 'First', email: 'first@example.com', phone: '1234567'),
      );
      final second = await h.repo.createContact(contact(0, name: 'Second'));

      expect(first.id, lessThan(0));
      expect(second.id, lessThan(0));
      expect(second.id, isNot(first.id));
      expect(first.syncStatus, SyncStatus.pending);
      expect(first.name, 'First');
      expect(h.store.readById(first.id), first);
      expect(h.repo.getContactById(first.id), first);
      expect(h.repo.getCachedContacts(), [first, second]);

      final ops = h.repo.getPendingOps();
      expect(ops, hasLength(2));
      expect(ops[0].type, SyncOpType.create);
      expect(ops[0].contactId, first.id);
      expect(ops[0].payload, first.toJson());
      expect(ops[0].status, 'pending');
      expect(ops[0].retries, 0);
      expect(ops[0].opId, isNotEmpty);
      expect(ops[1].type, SyncOpType.create);
      expect(ops[1].contactId, second.id);
      expect(ops[1].opId, isNot(ops[0].opId));
    });
  });

  group('updateContact', () {
    test(
      'rewrites a queued create payload instead of adding an update',
      () async {
        final h = await createRepository();
        final created = await h.repo.createContact(
          contact(0, name: 'Before', email: 'before@example.com'),
        );
        final opBefore = h.repo.getPendingOps().single;

        final updated = await h.repo.updateContact(
          created.copyWith(name: 'After', email: 'after@example.com'),
        );

        expect(updated.syncStatus, SyncStatus.pending);
        expect(updated.name, 'After');
        expect(h.store.readById(created.id), updated);
        final ops = h.repo.getPendingOps();
        expect(ops, hasLength(1));
        expect(ops.single.type, SyncOpType.create);
        expect(ops.single.opId, opBefore.opId);
        expect(ops.single.payload, updated.toJson());
        expect(ops.single.retries, 0);
        expect(ops.single.status, 'pending');
      },
    );

    test('queues an update op for a synced row', () async {
      final h = await createRepository();
      final synced = contact(7, name: 'Server Row');
      await h.store.put(synced);

      final updated = await h.repo.updateContact(
        synced.copyWith(name: 'Local Edit', phone: '999'),
      );

      expect(updated.syncStatus, SyncStatus.pending);
      expect(h.store.readById(7), updated);
      final ops = h.repo.getPendingOps();
      expect(ops, hasLength(1));
      expect(ops.single.type, SyncOpType.update);
      expect(ops.single.contactId, 7);
      expect(ops.single.payload, updated.toJson());
      expect(ops.single.createdAt, greaterThan(0));
    });
  });

  group('deleteContact', () {
    test('cancels a never-synced negative row and queues nothing', () async {
      final h = await createRepository();
      final created = await h.repo.createContact(contact(0, name: 'Temporary'));
      await h.repo.updateContact(created.copyWith(name: 'Temporary Edited'));

      await h.repo.deleteContact(created.id);

      expect(h.store.readById(created.id), isNull);
      expect(h.repo.getPendingOps(), isEmpty);
    });

    test(
      'replaces earlier ops with one delete for a synced positive row',
      () async {
        final h = await createRepository();
        final synced = contact(5, name: 'Server Row');
        await h.store.put(synced);
        await h.repo.updateContact(synced.copyWith(name: 'Edit 1'));
        await h.repo.updateContact(synced.copyWith(name: 'Edit 2'));
        expect(h.repo.getPendingOps(), hasLength(2));

        await h.repo.deleteContact(5);

        expect(h.store.readById(5), isNull);
        final ops = h.repo.getPendingOps();
        expect(ops, hasLength(1));
        expect(ops.single.type, SyncOpType.delete);
        expect(ops.single.contactId, 5);
        expect(ops.single.payload, isNull);
      },
    );

    test('queues a delete for a synced negative row', () async {
      final h = await createRepository();
      await h.store.put(contact(-9, name: 'Local Synced'));

      await h.repo.deleteContact(-9);

      expect(h.store.readById(-9), isNull);
      final ops = h.repo.getPendingOps();
      expect(ops, hasLength(1));
      expect(ops.single.type, SyncOpType.delete);
      expect(ops.single.contactId, -9);
      expect(ops.single.payload, isNull);
    });
  });

  group('queue and badge updates', () {
    test('markOpFailed fails only on the third attempt', () async {
      final h = await createRepository();
      final created = await h.repo.createContact(contact(0, name: 'Retry Me'));
      final opId = h.repo.getPendingOps().single.opId;

      for (final attempt in [1, 2]) {
        await h.repo.markOpFailed(opId);
        final op = h.repo.getPendingOps().single;
        expect(op.retries, attempt);
        expect(op.status, 'pending');
        expect(h.store.readById(created.id)!.syncStatus, SyncStatus.pending);
      }

      await h.repo.markOpFailed(opId);
      final op = h.repo.getPendingOps().single;
      expect(op.retries, 3);
      expect(op.status, 'failed');
      expect(h.store.readById(created.id)!.syncStatus, SyncStatus.failed);
    });

    test('resetFailedOps resets only failed ops and their contacts', () async {
      final h = await createRepository();
      final failed = await h.repo.createContact(contact(0, name: 'Failed One'));
      final pending = await h.repo.createContact(
        contact(0, name: 'Pending One'),
      );
      final failedOpId = h.repo.getPendingOps().first.opId;
      for (var i = 0; i < SyncOp.maxRetries; i++) {
        await h.repo.markOpFailed(failedOpId);
      }
      expect(h.store.readById(failed.id)!.syncStatus, SyncStatus.failed);

      await h.repo.resetFailedOps();

      final ops = h.repo.getPendingOps();
      expect(ops, hasLength(2));
      expect(ops[0].opId, failedOpId);
      expect(ops[0].status, 'pending');
      expect(ops[0].retries, 0);
      expect(ops[1].contactId, pending.id);
      expect(ops[1].status, 'pending');
      expect(ops[1].retries, 0);
      expect(h.store.readById(failed.id)!.syncStatus, SyncStatus.pending);
      expect(h.store.readById(pending.id)!.syncStatus, SyncStatus.pending);
    });

    test('markOpDone removes the op and ignores missing ids', () async {
      final h = await createRepository();
      final created = await h.repo.createContact(contact(0, name: 'Done'));
      final opId = h.repo.getPendingOps().single.opId;

      await h.repo.markOpDone('missing-op');
      expect(h.repo.getPendingOps(), hasLength(1));

      await h.repo.markOpDone(opId);
      expect(h.repo.getPendingOps(), isEmpty);
      expect(h.store.readById(created.id), isNotNull);
    });

    test(
      'setContactSyncStatus changes only the badge of an existing row',
      () async {
        final h = await createRepository();
        final saved = contact(4, name: 'Badge Row', status: SyncStatus.pending);
        await h.store.put(saved);

        await h.repo.setContactSyncStatus(4, SyncStatus.failed);

        expect(
          h.store.readById(4),
          saved.copyWith(syncStatus: SyncStatus.failed),
        );
        await h.repo.setContactSyncStatus(999, SyncStatus.synced);
        expect(h.store.readById(999), isNull);
        expect(h.store.readAll(), hasLength(1));
      },
    );
  });
}
