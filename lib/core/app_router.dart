import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../presentation/screens/contact_detail_screen.dart';
import '../presentation/screens/contacts_list_screen.dart';

/// App-wide router: URLs drive every screen and back/forward works.
final GoRouter appRouter = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => const ContactsListScreen(),
    ),
    // Keep "new" before ":id" so /contact/new is never treated as an id.
    GoRoute(
      path: '/contact/new',
      builder: (context, state) => const _PlaceholderScreen(
        title: 'New contact',
        message: 'The new contact form arrives in a later stage.',
      ),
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
      builder: (context, state) => const _PlaceholderScreen(
        title: 'Edit contact',
        message: 'The edit contact form arrives in a later stage.',
      ),
    ),
  ],
);

/// Temporary screen for routes whose forms are built in later stages.
class _PlaceholderScreen extends StatelessWidget {
  const _PlaceholderScreen({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}
