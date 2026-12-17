import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/data_providers.dart';
import '../../domain/use_cases/contact_use_cases.dart';

/// Creates a local-first contact and queues a sync op.
final createContactProvider = Provider<CreateContact>((ref) {
  return CreateContact(ref.watch(contactRepositoryProvider));
});

/// Saves an edited contact locally and queues a sync op.
final updateContactProvider = Provider<UpdateContact>((ref) {
  return UpdateContact(ref.watch(contactRepositoryProvider));
});
