// This is a throwaway command-line check, so printing results is intended.
// ignore_for_file: avoid_print

import 'dart:io';

import 'package:local_contacts/data/local/hive_contacts_store.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:hive/hive.dart';

/// Throwaway Stage 1 check: proves the Hive store survives close/reopen.
/// Run from the project root with: dart run tool\p0_check.dart
Future<void> main() async {
  final tempDir = await Directory.systemTemp.createTemp('local_contacts_p0_');
  var allPassed = true;

  void check(String label, bool passed) {
    print('${passed ? 'PASS' : 'FAIL'}: $label');
    if (!passed) allPassed = false;
  }

  try {
    Hive.init(tempDir.path);
    final store = await HiveContactsStore.open();
    const contact = Contact(
      id: 1,
      name: 'P0 Check',
      email: 'p0@example.com',
      phone: '1234567',
      avatar: '',
    );
    await store.put(contact);
    await Hive.close();

    // Reopen the same folder to prove the data was really written to disk.
    Hive.init(tempDir.path);
    final reopened = await HiveContactsStore.open();
    final loaded = reopened.readById(1);
    check(
      'write then reopen reads the contact',
      loaded != null && loaded.name == 'P0 Check',
    );
    check('readAll returns one row', reopened.readAll().length == 1);

    await reopened.put(
      contact.copyWith(name: 'Updated Name', syncStatus: SyncStatus.pending),
    );
    await Hive.close();

    Hive.init(tempDir.path);
    final afterUpdate = await HiveContactsStore.open();
    final updated = afterUpdate.readById(1);
    check(
      'update persists the new name and status',
      updated?.name == 'Updated Name' &&
          updated?.syncStatus == SyncStatus.pending,
    );

    await afterUpdate.delete(1);
    check(
      'delete removes the row',
      afterUpdate.readById(1) == null && afterUpdate.readAll().isEmpty,
    );
    await Hive.close();
  } catch (error) {
    allPassed = false;
    print('FAIL: unexpected error: $error');
  } finally {
    // Best-effort cleanup; a locked file on Windows must not hide the result.
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  }

  print(allPassed ? 'P0 CHECK: ALL PASS' : 'P0 CHECK: FAILED');
  if (!allPassed) exitCode = 1;
}
