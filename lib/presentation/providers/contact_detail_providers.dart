import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_providers.dart';
import '../../domain/use_cases/contact_use_cases.dart';

/// Looks up one contact in Hive for the detail screen.
final getContactByIdProvider = Provider<GetContactById>((ref) {
  return GetContactById(ref.watch(contactRepositoryProvider));
});

/// Refreshes one contact from the API; null means keep the cached data.
final refreshContactProvider = Provider<RefreshContact>((ref) {
  return RefreshContact(ref.watch(contactRepositoryProvider));
});

/// Deletes one contact locally and queues the delete op.
final deleteContactProvider = Provider<DeleteContact>((ref) {
  return DeleteContact(ref.watch(contactRepositoryProvider));
});
