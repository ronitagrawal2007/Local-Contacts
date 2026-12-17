import 'entities/contact.dart';

/// Result of a contact search and whether it came from the offline cache.
class ContactSearchResult {
  const ContactSearchResult({
    required this.contacts,
    required this.isOffline,
  });

  /// Contacts that matched the query.
  final List<Contact> contacts;

  /// True when the API was unreachable and cached rows were searched instead.
  final bool isOffline;
}

/// The data contract the rest of the app depends on.
/// Domain only knows this interface, never the Hive/HTTP implementation.
abstract class ContactRepository {
  /// Fetches one page from the API, caches it, and returns that page.
  Future<List<Contact>> fetchPage({int limit = 10, int skip = 0});

  /// Searches the API, falling back to cached Hive matches when offline.
  Future<ContactSearchResult> searchContacts(String query);

  /// Fetches one contact from the API and saves it; null on any API failure.
  Future<Contact?> refreshContact(int id);

  /// Reads every saved contact from local storage, in saved order.
  List<Contact> getCachedContacts();

  /// Reads one saved contact by id, or null when it does not exist.
  Contact? getContactById(int id);

  /// Writes a contact to local storage.
  Future<void> saveContact(Contact contact);

  /// Removes a contact from local storage.
  Future<void> deleteContact(int id);
}
