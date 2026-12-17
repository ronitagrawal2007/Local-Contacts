import 'entities/contact.dart';

/// The data contract the rest of the app depends on.
/// Domain only knows this interface, never the Hive/HTTP implementation.
abstract class ContactRepository {
  /// Fetches one page from the API, caches it, and returns that page.
  Future<List<Contact>> fetchPage({int limit = 10, int skip = 0});

  /// Reads every saved contact from local storage, in saved order.
  List<Contact> getCachedContacts();

  /// Reads one saved contact by id, or null when it does not exist.
  Contact? getContactById(int id);

  /// Writes a contact to local storage.
  Future<void> saveContact(Contact contact);

  /// Removes a contact from local storage.
  Future<void> deleteContact(int id);
}
