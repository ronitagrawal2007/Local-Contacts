import '../contact_repository.dart';
import '../entities/contact.dart';
import '../entities/sync_op.dart';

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

/// Creates a contact locally (negative id, pending) and queues a create op.
class CreateContact {
  const CreateContact(this._repository);

  final ContactRepository _repository;

  Future<Contact> execute(Contact draft) => _repository.createContact(draft);
}

/// Saves an edited contact locally as pending and queues an update op.
class UpdateContact {
  const UpdateContact(this._repository);

  final ContactRepository _repository;

  Future<Contact> execute(Contact contact) =>
      _repository.updateContact(contact);
}

/// Deletes a contact locally and queues a delete op.
class DeleteContact {
  const DeleteContact(this._repository);

  final ContactRepository _repository;

  Future<void> execute(int id) => _repository.deleteContact(id);
}

/// Reads all queued sync operations in FIFO order.
class GetPendingOps {
  const GetPendingOps(this._repository);

  final ContactRepository _repository;

  List<SyncOp> execute() => _repository.getPendingOps();
}

/// Puts failed operations back to pending so the next flush tries them again.
class ResetFailedOps {
  const ResetFailedOps(this._repository);

  final ContactRepository _repository;

  Future<void> execute() => _repository.resetFailedOps();
}

/// Removes a finished operation from the queue.
class MarkOpDone {
  const MarkOpDone(this._repository);

  final ContactRepository _repository;

  Future<void> execute(String opId) => _repository.markOpDone(opId);
}

/// Marks an operation failed and bumps its retry count.
class MarkOpFailed {
  const MarkOpFailed(this._repository);

  final ContactRepository _repository;

  Future<void> execute(String opId) => _repository.markOpFailed(opId);
}
