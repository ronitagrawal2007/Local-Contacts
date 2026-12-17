import 'entities/contact.dart';
import 'entities/sync_op.dart';

/// Result of a contact search and whether it came from the offline cache.
class ContactSearchResult {
  const ContactSearchResult({required this.contacts, required this.isOffline});

  /// Contacts that matched the query.
  final List<Contact> contacts;

  /// True when the API was unreachable and cached rows were searched instead.
  final bool isOffline;
}

/// The data contract the rest of the app depends on.
/// Domain only knows this interface, never the Hive/HTTP implementation.
abstract class ContactRepository {
  /// Fetches one page from the API, caches it, and returns that page.
  /// Cached pending/failed rows are never overwritten by server data.
  Future<List<Contact>> fetchPage({int limit = 10, int skip = 0});

  /// Searches the API, falling back to cached Hive matches when offline.
  /// Cached pending/failed rows are returned instead of server versions.
  Future<ContactSearchResult> searchContacts(String query);

  /// Fetches one contact from the API and saves it when still synced;
  /// returns the local row for pending/failed contacts, null on API failure.
  Future<Contact?> refreshContact(int id);

  /// Reads every saved contact from local storage, in saved order.
  List<Contact> getCachedContacts();

  /// Reads one saved contact by id, or null when it does not exist.
  Contact? getContactById(int id);

  /// Creates a local-first contact with a new negative id and queues a
  /// create op. Negative ids are never replaced by server ids.
  Future<Contact> createContact(Contact draft);

  /// Saves the edit locally as pending and queues an update op.
  Future<Contact> updateContact(Contact contact);

  /// Removes the contact locally and queues a delete op (payload null).
  Future<void> deleteContact(int id);

  /// All queued sync operations in FIFO order (pending and failed).
  List<SyncOp> getPendingOps();

  /// Puts failed operations back to pending with retries reset to zero.
  Future<void> resetFailedOps();

  /// Marks an operation finished by removing it from the queue.
  Future<void> markOpDone(String opId);

  /// Counts one failed attempt. The op stays pending until the third failure,
  /// then becomes failed and the saved contact is marked failed too.
  Future<void> markOpFailed(String opId);

  /// Changes only the badge of a saved contact; does nothing if it is gone.
  Future<void> setContactSyncStatus(int id, SyncStatus status);
}
