import 'package:hive/hive.dart';

import '../../domain/entities/sync_op.dart';

// Re-export SyncOp/SyncOpType so callers can import only this queue file.
export '../../domain/entities/sync_op.dart';

/// FIFO queue of local changes stored as plain Maps in the `sync_box`.
class HiveSyncQueue {
  HiveSyncQueue(this._box);

  final Box<dynamic> _box;

  /// Appends one operation at the end of the queue.
  Future<void> enqueue(SyncOp op) async {
    // Box.add uses increasing integer keys, so Hive keeps insertion order.
    await _box.add(op.toMap());
  }

  /// Every queued operation, oldest first.
  List<SyncOp> all() {
    return _box.values
        .map((raw) => SyncOp.fromMap(Map<String, dynamic>.from(raw as Map)))
        .toList();
  }

  /// Removes one operation by its opId; missing ids are ignored.
  Future<void> remove(String opId) async {
    final key = _keyFor(opId);
    if (key != null) await _box.delete(key);
  }

  /// Replaces an existing operation (matched by opId) in place.
  Future<void> update(SyncOp op) async {
    final key = _keyFor(op.opId);
    if (key != null) await _box.put(key, op.toMap());
  }

  /// Finds Hive's internal key for an opId.
  dynamic _keyFor(String opId) {
    for (final key in _box.keys) {
      final raw = _box.get(key);
      if (raw is Map && raw['opId'] == opId) return key;
    }
    return null;
  }
}
