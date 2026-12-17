/// One contact record used by the whole app.
/// Hive stores this as a plain Map, so no TypeAdapter or codegen is needed.
class Contact {
  const Contact({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.avatar,
    this.syncStatus = SyncStatus.synced,
  });

  /// Builds a Contact from the Map saved in Hive.
  factory Contact.fromJson(Map<String, dynamic> json) {
    return Contact(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: (json['name'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      phone: (json['phone'] as String?) ?? '',
      avatar: (json['avatar'] as String?) ?? '',
      syncStatus: SyncStatus.fromLabel(json['syncStatus'] as String?),
    );
  }

  /// Positive id = came from the server; negative = created on this device.
  final int id;

  /// Full name shown in the list and detail screens.
  final String name;

  /// Email address used for display and search.
  final String email;

  /// Phone number kept as text so leading zeros survive.
  final String phone;

  /// Image URL; empty string when there is no picture.
  final String avatar;

  /// Whether this row matches the server, is waiting to sync, or failed.
  final SyncStatus syncStatus;

  /// Converts the Contact to a plain Map for Hive.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        'avatar': avatar,
        'syncStatus': syncStatus.label,
      };

  /// Returns a copy with only the given fields changed.
  Contact copyWith({
    int? id,
    String? name,
    String? email,
    String? phone,
    String? avatar,
    SyncStatus? syncStatus,
  }) {
    return Contact(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      avatar: avatar ?? this.avatar,
      syncStatus: syncStatus ?? this.syncStatus,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Contact &&
            other.id == id &&
            other.name == name &&
            other.email == email &&
            other.phone == phone &&
            other.avatar == avatar &&
            other.syncStatus == syncStatus;
  }

  @override
  int get hashCode => Object.hash(id, name, email, phone, avatar, syncStatus);
}

/// The three sync states shown by the small status badge.
enum SyncStatus {
  synced('synced'),
  pending('pending'),
  failed('failed');

  const SyncStatus(this.label);

  /// Text saved in Hive and compared in fromLabel.
  final String label;

  /// Reads a saved label; missing or unknown values become synced.
  static SyncStatus fromLabel(String? value) {
    for (final status in SyncStatus.values) {
      if (status.label == value) return status;
    }
    return SyncStatus.synced;
  }
}
