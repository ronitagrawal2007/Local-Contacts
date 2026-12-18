import '../../core/api_exception.dart';
import '../../domain/contact_repository.dart';
import '../../domain/entities/contact.dart';
import '../../domain/entities/sync_op.dart';
import '../api_service.dart';

/// Lets tests replace the real backoff wait with an instant recorder.
typedef SyncDelay = Future<void> Function(Duration duration);

/// Counts from one flush run, used by the UI to surface failures.
class SyncResult {
  const SyncResult({required this.succeeded, required this.failed});

  /// Operations sent successfully in this run.
  final int succeeded;

  /// Operations that reached the retry limit in this run.
  final int failed;
}

/// Sends queued local changes to the API in FIFO order with retry backoff.
class SyncService {
  SyncService({
    required ApiService api,
    required ContactRepository repository,
    SyncDelay? delay,
  }) : _api = api,
       _repository = repository,
       _delay = delay ?? ((duration) => Future<void>.delayed(duration));

  final ApiService _api;
  final ContactRepository _repository;
  final SyncDelay _delay;

  // Guards against two flushes reading and sending the same ops together.
  bool _isFlushing = false;

  /// Sends every pending op once, retrying each failure with 2^retries seconds
  /// of backoff until it is done or reaches three failures. Failed ops from an
  /// earlier run are skipped until retryFailed resets them.
  Future<SyncResult> flush() async {
    if (_isFlushing) return const SyncResult(succeeded: 0, failed: 0);
    _isFlushing = true;
    var succeeded = 0;
    var failed = 0;

    try {
      // Snapshot the queue: newer ops wait for the next flush.
      final ops = _repository
          .getPendingOps()
          .where((op) => op.status == 'pending')
          .toList();

      for (final op in ops) {
        var finished = false;
        while (!finished) {
          try {
            await _send(op);
            await _repository.markOpDone(op.opId);

            // A delete has no local row; create/update flip the badge only
            // when no newer queued change is still waiting for this contact.
            if (op.type != SyncOpType.delete) {
              await _markSyncedIfNoMoreOps(op.contactId);
            }
            succeeded++;
            finished = true;
          } on ApiException {
            await _repository.markOpFailed(op.opId);
            final updated = _findOp(op.opId);

            // Stop after the third failure and move on to the next op.
            if (updated == null || updated.retries >= SyncOp.maxRetries) {
              failed++;
              finished = true;
            } else {
              // Wait outside any build method: only this async loop pauses.
              await _delay(backoffFor(updated.retries));
            }
          }
        }
      }
    } finally {
      _isFlushing = false;
    }

    return SyncResult(succeeded: succeeded, failed: failed);
  }

  /// Runs the API call that matches the queued operation.
  Future<void> _send(SyncOp op) {
    // DummyJSON simulated creates never persist (their returned id 404s), so
    // device-created contacts are local-only and their update/delete ops
    // resolve locally on flush.
    if (op.contactId < 0 && op.type != SyncOpType.create) {
      return Future<void>.value();
    }

    switch (op.type) {
      case SyncOpType.create:
        return _api.createUser(op.payload ?? const <String, dynamic>{});
      case SyncOpType.update:
        return _api.updateUser(
          op.contactId,
          op.payload ?? const <String, dynamic>{},
        );
      case SyncOpType.delete:
        return _api.deleteUser(op.contactId);
    }
  }

  /// Reads an op back after markOpFailed so we know its new retry count.
  SyncOp? _findOp(String opId) {
    for (final op in _repository.getPendingOps()) {
      if (op.opId == opId) return op;
    }
    return null;
  }

  /// Marks the contact synced unless another op is still queued for it.
  Future<void> _markSyncedIfNoMoreOps(int contactId) async {
    final stillQueued = _repository.getPendingOps().any(
      (op) => op.contactId == contactId,
    );
    if (!stillQueued) {
      await _repository.setContactSyncStatus(contactId, SyncStatus.synced);
    }
  }

  /// 2^retries seconds, never more than 30 seconds.
  static Duration backoffFor(int retries) {
    final seconds = 1 << retries;
    return Duration(seconds: seconds > 30 ? 30 : seconds);
  }
}
