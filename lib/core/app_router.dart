import 'package:go_router/go_router.dart';

import '../presentation/screens/contact_detail_screen.dart';
import '../presentation/screens/contact_form_screen.dart';
import '../presentation/screens/contacts_list_screen.dart';

/// App-wide router: URLs drive every screen and back/forward works.
final GoRouter appRouter = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(path: '/', builder: (context, state) => const ContactsListScreen()),
    // Keep "new" before ":id" so /contact/new is never treated as an id.
    GoRoute(
      path: '/contact/new',
      builder: (context, state) => const ContactFormScreen(),
    ),
    GoRoute(
      path: '/contact/:id',
      builder: (context, state) {
        // Non-numeric ids fall back to 0, which is never a valid contact id.
        final id = int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
        return ContactDetailScreen(contactId: id);
      },
    ),
    GoRoute(
      path: '/contact/:id/edit',
      builder: (context, state) {
        final id = int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
        return ContactFormScreen(contactId: id);
      },
    ),
  ],
);
