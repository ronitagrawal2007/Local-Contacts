import '../../core/api_config.dart';
import '../../core/api_exception.dart';
import '../../domain/contact_repository.dart';
import '../../domain/entities/contact.dart';
import '../api_service.dart';
import '../local/hive_contacts_store.dart';
import '../local/hive_sync_queue.dart';

/// Real repository: network for fresh pages, Hive for everything else.
class ContactRepositoryImpl implements ContactRepository {
  ContactRepositoryImpl({
    required ApiService api,
    required HiveContactsStore store,
    required HiveSyncQueue queue,
  }) : _api = api,
       _store = store,
       _queue = queue;

  final ApiService _api;
  final HiveContactsStore _store;
  final HiveSyncQueue _queue;

  // Makes opIds unique even when two ops are queued in the same microsecond.
  int _opSequence = 0;

  // Reads come from Hive only because the local database is the single source
  // of truth: the UI works offline and a restart shows saved data instantly.
  // Fresh API pages are written to Hive before they are returned.
  @override
  Future<List<Contact>> fetchPage({
    int limit = ApiConfig.pageSize,
    int skip = 0,
  }) async {
    final users = await _api.fetchUsers(limit: limit, skip: skip);
    final contacts = <Contact>[];

    for (final user in users) {
      final remote = _contactFromApi(user);
      final local = _store.readById(remote.id);
      if (local != null && local.syncStatus != SyncStatus.synced) {
        // Pending/failed local edits win over the server's older copy.
        contacts.add(local);
      } else {
        await _store.put(remote);
        contacts.add(remote);
      }
    }

    if (skip == 0) {
      // New local contacts have negative ids and never appear in a server page.
      for (final local in _store.readAll()) {
        final notInPage = !contacts.any((contact) => contact.id == local.id);
        if (local.id < 0 &&
            local.syncStatus != SyncStatus.synced &&
            notInPage) {
          contacts.add(local);
        }
      }
    }
    return contacts;
  }

  @override
  Future<ContactSearchResult> searchContacts(String query) async {
    final trimmed = query.trim();

    try {
      final users = await _api.searchUsers(query: trimmed);
      final contacts = <Contact>[];

      for (final user in users) {
        final remote = _contactFromApi(user);
        final local = _store.readById(remote.id);
        if (local != null && local.syncStatus != SyncStatus.synced) {
          contacts.add(local);
        } else {
          await _store.put(remote);
          contacts.add(remote);
        }
      }

      // Local changes are not on the server yet, so match them from Hive too.
      final needle = trimmed.toLowerCase();
      for (final local in _store.readAll()) {
        final matches =
            local.name.toLowerCase().contains(needle) ||
            local.email.toLowerCase().contains(needle);
        final alreadyAdded = contacts.any((c) => c.id == local.id);
        if (local.syncStatus != SyncStatus.synced && matches && !alreadyAdded) {
          contacts.add(local);
        }
      }
      return ContactSearchResult(contacts: contacts, isOffline: false);
    } on ApiException catch (error) {
      final isConnectionProblem =
          error.kind == ApiExceptionKind.network ||
          error.kind == ApiExceptionKind.timeout;
      if (!isConnectionProblem) rethrow;

      // Offline: search what is already saved in Hive instead.
      final needle = trimmed.toLowerCase();
      final matches = _store.readAll().where((contact) {
        return contact.name.toLowerCase().contains(needle) ||
            contact.email.toLowerCase().contains(needle);
      }).toList();
      return ContactSearchResult(contacts: matches, isOffline: true);
    }
  }

  @override
  Future<Contact?> refreshContact(int id) async {
    final local = _store.readById(id);
    if (local != null && local.syncStatus != SyncStatus.synced) {
      // Do not even call the server for a local edit waiting to sync.
      return local;
    }

    try {
      final json = await _api.fetchContact(id);
      final remote = _contactFromApi(json);

      // The row may have been edited or deleted while the request was running.
      final current = _store.readById(id);
      if (current != null && current.syncStatus != SyncStatus.synced) {
        return current;
      }
      if (local != null && current == null) return null;

      await _store.put(remote);
      return remote;
    } on ApiException {
      // Keep the cached row untouched when the refresh cannot complete.
      return null;
    }
  }

  @override
  List<Contact> getCachedContacts() => _store.readAll();

  @override
  Contact? getContactById(int id) => _store.readById(id);

  @override
  Future<Contact> createContact(Contact draft) async {
    final now = DateTime.now();

    // Local-first ids are negative and permanent: a later successful create
    // sync only flips syncStatus to synced. The negative id is NEVER replaced
    // by the server's id, so queued ops and local rows keep the same key.
    var id = -now.microsecondsSinceEpoch;
    while (_store.readById(id) != null) {
      id--;
    }
    final saved = draft.copyWith(id: id, syncStatus: SyncStatus.pending);

    await _store.put(saved);
    await _queue.enqueue(
      SyncOp(
        opId: _nextOpId(),
        type: SyncOpType.create,
        contactId: saved.id,
        payload: saved.toJson(),
        createdAt: now.millisecondsSinceEpoch,
      ),
    );
    return saved;
  }

  @override
  Future<Contact> updateContact(Contact contact) async {
    final pending = contact.copyWith(syncStatus: SyncStatus.pending);
    await _store.put(pending);
    await _queue.enqueue(
      SyncOp(
        opId: _nextOpId(),
        type: SyncOpType.update,
        contactId: pending.id,
        payload: pending.toJson(),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    return pending;
  }

  @override
  Future<void> deleteContact(int id) async {
    await _store.delete(id);
    await _queue.enqueue(
      SyncOp(
        opId: _nextOpId(),
        type: SyncOpType.delete,
        contactId: id,
        payload: null,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  List<SyncOp> getPendingOps() => _queue.all();

  @override
  Future<void> markOpDone(String opId) => _queue.remove(opId);

  @override
  Future<void> markOpFailed(String opId) async {
    for (final op in _queue.all()) {
      if (op.opId == opId) {
        await _queue.update(
          op.copyWith(status: 'failed', retries: op.retries + 1),
        );
        return;
      }
    }
  }

  /// Unique queue id: timestamp plus a per-repository counter.
  String _nextOpId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${++_opSequence}';

  /// Maps DummyJSON fields (id, firstName, lastName, email, phone, image)
  /// to our Contact. Missing text fields become empty strings.
  Contact _contactFromApi(Map<String, dynamic> json) {
    final rawId = json['id'];
    final id = rawId is num ? rawId.toInt() : null;
    if (id == null || id <= 0) {
      throw const ApiException(
        kind: ApiExceptionKind.parse,
        message: 'User row had no valid id.',
      );
    }

    final firstName = (json['firstName'] as String?)?.trim() ?? '';
    final lastName = (json['lastName'] as String?)?.trim() ?? '';
    final fullName = [
      firstName,
      lastName,
    ].where((part) => part.isNotEmpty).join(' ');

    return Contact(
      id: id,
      name: fullName,
      email: (json['email'] as String?) ?? '',
      phone: (json['phone'] as String?) ?? '',
      avatar: (json['image'] as String?) ?? '',
      // Fresh API data already matches the server.
      syncStatus: SyncStatus.synced,
    );
  }
}
