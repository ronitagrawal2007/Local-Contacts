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
      // Device-created contacts have negative ids and never appear on the
      // server, so keep every one visible even after its create sync succeeds.
      for (final local in _store.readAll()) {
        final notInPage = !contacts.any((contact) => contact.id == local.id);
        if (local.id < 0 && notInPage) {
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
      // Negative ids are local-only forever, so include them at any status.
      final needle = trimmed.toLowerCase();
      for (final local in _store.readAll()) {
        final matches =
            local.name.toLowerCase().contains(needle) ||
            local.email.toLowerCase().contains(needle);
        final alreadyAdded = contacts.any((c) => c.id == local.id);
        if ((local.id < 0 || local.syncStatus != SyncStatus.synced) &&
            matches &&
            !alreadyAdded) {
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
    // Device-created ids do not exist on the server; never GET a negative id.
    if (id < 0) return local;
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

    // A never-synced contact still has its create op waiting. Editing it only
    // replaces that create's payload; an update for a negative id cannot work.
    for (final op in _queue.all()) {
      if (op.contactId == pending.id && op.type == SyncOpType.create) {
        await _queue.update(
          SyncOp(
            opId: op.opId,
            type: SyncOpType.create,
            contactId: pending.id,
            payload: pending.toJson(),
            createdAt: op.createdAt,
            retries: 0,
            status: 'pending',
          ),
        );
        return pending;
      }
    }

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
    final existingOps = _queue.all().where((op) => op.contactId == id).toList();
    final hadCreate = existingOps.any((op) => op.type == SyncOpType.create);

    await _store.delete(id);

    // A delete replaces every earlier create/update for this contact.
    for (final op in existingOps) {
      await _queue.remove(op.opId);
    }

    // A never-synced local row only existed on this device: its create and
    // delete cancel out, so there is nothing to send to the server.
    if (id < 0 && hadCreate) return;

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
  Future<void> resetFailedOps() async {
    for (final op in _queue.all()) {
      if (op.status != 'failed') continue;

      await _queue.update(op.copyWith(status: 'pending', retries: 0));

      // Put the badge back to pending while the retry is running.
      final contact = _store.readById(op.contactId);
      if (contact != null && contact.syncStatus == SyncStatus.failed) {
        await _store.put(contact.copyWith(syncStatus: SyncStatus.pending));
      }
    }
  }

  @override
  Future<void> markOpDone(String opId) => _queue.remove(opId);

  @override
  Future<void> markOpFailed(String opId) async {
    for (final op in _queue.all()) {
      if (op.opId != opId) continue;

      final retries = op.retries + 1;
      final isFailed = retries >= SyncOp.maxRetries;

      await _queue.update(
        op.copyWith(status: isFailed ? 'failed' : 'pending', retries: retries),
      );

      // The contact itself only turns failed once the queue gives up.
      if (isFailed) {
        final contact = _store.readById(op.contactId);
        if (contact != null) {
          await _store.put(contact.copyWith(syncStatus: SyncStatus.failed));
        }
      }
      return;
    }
  }

  @override
  Future<void> setContactSyncStatus(int id, SyncStatus status) async {
    final contact = _store.readById(id);
    if (contact == null) return;
    await _store.put(contact.copyWith(syncStatus: status));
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
