/// Kind of change waiting in the sync queue.
enum SyncOpType {
  create,
  update,
  delete;

  /// Reads a saved type name, defaulting to update for unknown values.
  static SyncOpType fromName(String? name) {
    for (final type in SyncOpType.values) {
      if (type.name == name) return type;
    }
    return SyncOpType.update;
  }
}

/// One queued local change that still has to be sent to the server.
class SyncOp {
  /// Failed attempts allowed before the op is marked failed permanently.
  static const int maxRetries = 3;

  const SyncOp({
    required this.opId,
    required this.type,
    required this.contactId,
    required this.payload,
    required this.createdAt,
    this.retries = 0,
    this.status = 'pending',
  });

  /// Builds a SyncOp from the plain Map saved in Hive's sync_box.
  factory SyncOp.fromMap(Map<String, dynamic> map) {
    final rawPayload = map['payload'];
    return SyncOp(
      opId: map['opId'] as String? ?? '',
      type: SyncOpType.fromName(map['type'] as String?),
      contactId: (map['contactId'] as num?)?.toInt() ?? 0,
      payload: rawPayload is Map ? Map<String, dynamic>.from(rawPayload) : null,
      createdAt: (map['createdAt'] as num?)?.toInt() ?? 0,
      retries: (map['retries'] as num?)?.toInt() ?? 0,
      status: map['status'] as String? ?? 'pending',
    );
  }

  /// Unique id for this queued operation.
  final String opId;

  /// Create, update or delete.
  final SyncOpType type;

  /// Id of the contact this operation belongs to.
  final int contactId;

  /// contact.toJson() for create/update; null for delete.
  final Map<String, dynamic>? payload;

  /// When the operation was queued, in milliseconds since epoch.
  final int createdAt;

  /// Number of failed sync attempts so far.
  final int retries;

  /// "pending" or "failed".
  final String status;

  /// Converts the op to a plain Map for Hive (no TypeAdapter needed).
  Map<String, dynamic> toMap() => {
    'opId': opId,
    'type': type.name,
    'contactId': contactId,
    'payload': payload,
    'createdAt': createdAt,
    'retries': retries,
    'status': status,
  };

  /// Returns a copy with a new status and/or retry count.
  SyncOp copyWith({String? status, int? retries}) {
    return SyncOp(
      opId: opId,
      type: type,
      contactId: contactId,
      payload: payload,
      createdAt: createdAt,
      retries: retries ?? this.retries,
      status: status ?? this.status,
    );
  }
}
