import '../contact_repository.dart';
import '../entities/contact.dart';

/// Use-cases sit between UI and the repository so each screen action has one
/// named operation. They also keep widgets/notifiers free of data-layer types.

/// Loads one page of contacts (network first, cached in Hive by the repo).
class GetContactsPage {
  const GetContactsPage(this._repository);

  final ContactRepository _repository;

  Future<List<Contact>> execute({required int limit, required int skip}) {
    return _repository.fetchPage(limit: limit, skip: skip);
  }
}

/// Searches contacts online, falling back to cached matches when offline.
class SearchContacts {
  const SearchContacts(this._repository);

  final ContactRepository _repository;

  Future<ContactSearchResult> execute(String query) {
    return _repository.searchContacts(query);
  }
}

/// Reads every saved contact from Hive.
class GetCachedContacts {
  const GetCachedContacts(this._repository);

  final ContactRepository _repository;

  List<Contact> execute() => _repository.getCachedContacts();
}

/// Reads one saved contact by id, or null when it is missing.
class GetContactById {
  const GetContactById(this._repository);

  final ContactRepository _repository;

  Contact? execute(int id) => _repository.getContactById(id);
}

/// Refreshes one contact from the API; null means keep the cached row.
class RefreshContact {
  const RefreshContact(this._repository);

  final ContactRepository _repository;

  Future<Contact?> execute(int id) => _repository.refreshContact(id);
}
