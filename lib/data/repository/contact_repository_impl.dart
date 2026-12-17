import '../../core/api_config.dart';
import '../../core/api_exception.dart';
import '../../domain/contact_repository.dart';
import '../../domain/entities/contact.dart';
import '../api_service.dart';
import '../local/hive_contacts_store.dart';

/// Real repository: network for fresh pages, Hive for everything else.
class ContactRepositoryImpl implements ContactRepository {
  ContactRepositoryImpl({
    required ApiService api,
    required HiveContactsStore store,
  })  : _api = api,
        _store = store;

  final ApiService _api;
  final HiveContactsStore _store;

  // Reads come from Hive only because the local database is the single source
  // of truth: the UI works offline and a restart shows saved data instantly.
  // Fresh API pages are written to Hive before they are returned.
  @override
  Future<List<Contact>> fetchPage({
    int limit = ApiConfig.pageSize,
    int skip = 0,
  }) async {
    final users = await _api.fetchUsers(limit: limit, skip: skip);
    final contacts = users.map(_contactFromApi).toList();

    // Cache every row first so later reads never need the network.
    for (final contact in contacts) {
      await _store.put(contact);
    }
    return contacts;
  }

  @override
  Future<ContactSearchResult> searchContacts(String query) async {
    final trimmed = query.trim();

    try {
      final users = await _api.searchUsers(query: trimmed);
      final contacts = users.map(_contactFromApi).toList();

      // Cache every match so a later offline search can find it.
      for (final contact in contacts) {
        await _store.put(contact);
      }
      return ContactSearchResult(contacts: contacts, isOffline: false);
    } on ApiException catch (error) {
      final isConnectionProblem = error.kind == ApiExceptionKind.network ||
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
    try {
      final json = await _api.fetchContact(id);
      final contact = _contactFromApi(json);
      await _store.put(contact);
      return contact;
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
  Future<void> saveContact(Contact contact) => _store.put(contact);

  @override
  Future<void> deleteContact(int id) => _store.delete(id);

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
    final fullName = [firstName, lastName]
        .where((part) => part.isNotEmpty)
        .join(' ');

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
