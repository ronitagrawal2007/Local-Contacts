import 'dart:async';

import 'package:local_contacts/domain/contact_repository.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:local_contacts/domain/entities/sync_op.dart';

/// In-memory repository for widget tests: no Hive, no disk, no network.
class FakeContactRepository implements ContactRepository {
  FakeContactRepository({List<Contact> initialContacts = const []})
    : cached = [...initialContacts];

  final List<Contact> cached;
  final List<SyncOp> ops = [];

  // Recorded calls so tests can assert what the UI asked for.
  final List<int> requestedSkips = [];
  final List<String> searchQueries = [];
  final List<Contact> createdDrafts = [];
  final List<Contact> updatedContacts = [];
  int createCalls = 0;
  int updateCalls = 0;
  int deleteCalls = 0;

  // Test controls: gates pause a call, errors make a call fail.
  Completer<void>? fetchGate;
  Object? fetchError;
  List<Contact>? pageResult;
  final Map<String, Completer<void>> searchGates = {};
  Future<Contact> Function(Contact draft)? createHandler;

  @override
  Future<List<Contact>> fetchPage({int limit = 10, int skip = 0}) async {
    requestedSkips.add(skip);
    final gate = fetchGate;
    if (gate != null) await gate.future;
    final error = fetchError;
    if (error != null) throw error;
    return [...(pageResult ?? cached)];
  }

  @override
  Future<ContactSearchResult> searchContacts(String query) async {
    final trimmed = query.trim();
    searchQueries.add(trimmed);
    final gate = searchGates[trimmed];
    if (gate != null) await gate.future;
    final needle = trimmed.toLowerCase();
    final matches = cached
        .where(
          (contact) =>
              contact.name.toLowerCase().contains(needle) ||
              contact.email.toLowerCase().contains(needle),
        )
        .toList();
    return ContactSearchResult(contacts: matches, isOffline: false);
  }

  @override
  Future<Contact?> refreshContact(int id) async => getContactById(id);

  @override
  List<Contact> getCachedContacts() => List<Contact>.of(cached);

  @override
  Contact? getContactById(int id) {
    for (final contact in cached) {
      if (contact.id == id) return contact;
    }
    return null;
  }

  @override
  Future<Contact> createContact(Contact draft) async {
    createCalls++;
    createdDrafts.add(draft);
    final handler = createHandler;
    if (handler != null) return handler(draft);
    final saved = draft.copyWith(
      id: -1000 - createCalls,
      syncStatus: SyncStatus.pending,
    );
    cached.add(saved);
    return saved;
  }

  @override
  Future<Contact> updateContact(Contact contact) async {
    updateCalls++;
    updatedContacts.add(contact);
    final pending = contact.copyWith(syncStatus: SyncStatus.pending);
    final index = cached.indexWhere((c) => c.id == contact.id);
    if (index >= 0) cached[index] = pending;
    return pending;
  }

  @override
  Future<void> deleteContact(int id) async {
    deleteCalls++;
    cached.removeWhere((contact) => contact.id == id);
  }

  @override
  List<SyncOp> getPendingOps() => List<SyncOp>.of(ops);

  @override
  Future<void> resetFailedOps() async {
    for (var i = 0; i < ops.length; i++) {
      if (ops[i].status == 'failed') {
        ops[i] = ops[i].copyWith(status: 'pending', retries: 0);
      }
    }
  }

  @override
  Future<void> markOpDone(String opId) async {
    ops.removeWhere((op) => op.opId == opId);
  }

  @override
  Future<void> markOpFailed(String opId) async {
    for (var i = 0; i < ops.length; i++) {
      if (ops[i].opId != opId) continue;
      final op = ops[i];
      final retries = op.retries + 1;
      final failed = retries >= SyncOp.maxRetries;
      ops[i] = op.copyWith(
        status: failed ? 'failed' : 'pending',
        retries: retries,
      );
      if (failed) await setContactSyncStatus(op.contactId, SyncStatus.failed);
      return;
    }
  }

  @override
  Future<void> setContactSyncStatus(int id, SyncStatus status) async {
    final index = cached.indexWhere((contact) => contact.id == id);
    if (index < 0) return;
    cached[index] = cached[index].copyWith(syncStatus: status);
  }
}
