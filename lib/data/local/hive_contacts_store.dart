import 'package:hive/hive.dart';

import '../../domain/entities/contact.dart';

/// Thin wrapper around the Hive box `contacts_box`.
/// Each contact is stored as a plain Map keyed by id.toString().
class HiveContactsStore {
  HiveContactsStore(this._box);

  static const String boxName = 'contacts_box';

  final Box<dynamic> _box;

  /// Opens the box and returns a ready store.
  static Future<HiveContactsStore> open() async {
    final box = await Hive.openBox<dynamic>(boxName);
    return HiveContactsStore(box);
  }

  /// All saved contacts, in insertion order.
  List<Contact> readAll() {
    return _box.values
        .map((raw) => Contact.fromJson(Map<String, dynamic>.from(raw as Map)))
        .toList();
  }

  /// One contact by id, or null when it is not saved.
  Contact? readById(int id) {
    final raw = _box.get(id.toString());
    if (raw is! Map) return null;
    return Contact.fromJson(Map<String, dynamic>.from(raw));
  }

  /// Adds or replaces a contact with the same id.
  Future<void> put(Contact contact) {
    return _box.put(contact.id.toString(), contact.toJson());
  }

  /// Removes a contact by id; missing ids are ignored.
  Future<void> delete(int id) {
    return _box.delete(id.toString());
  }
}
