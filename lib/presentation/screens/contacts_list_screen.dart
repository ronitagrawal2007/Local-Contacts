import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/contact_list_notifier.dart';
import '../widgets/contact_tile.dart';

/// Contacts list with pull-to-refresh, load-more footer and four body states:
/// initial spinner, loaded list, empty message, and error with Retry.
class ContactsListScreen extends ConsumerStatefulWidget {
  const ContactsListScreen({super.key});

  @override
  ConsumerState<ContactsListScreen> createState() => _ContactsListScreenState();
}

class _ContactsListScreenState extends ConsumerState<ContactsListScreen> {
  @override
  void initState() {
    super.initState();
    // Start loading after the first frame so provider state is not changed
    // while the widget tree is still being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(contactListProvider.notifier).loadInitial();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(contactListProvider);
    final notifier = ref.read(contactListProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Contacts')),
      body: _buildBody(state, notifier),
    );
  }

  Widget _buildBody(ContactsState state, ContactListNotifier notifier) {
    // State 1: first load with no cached contacts to show yet.
    if (state.isLoadingInitial) {
      return const Center(child: CircularProgressIndicator());
    }

    // State 2: error with nothing to display, so offer Retry.
    if (state.contacts.isEmpty && state.errorMessage != null) {
      return _MessageView(
        icon: Icons.error_outline,
        title: 'Could not load contacts',
        message: state.errorMessage!,
        buttonLabel: 'Retry',
        onPressed: notifier.loadInitial,
      );
    }

    // State 3: empty. Offline with an empty cache gets an honest message
    // instead of a spinner that never ends.
    if (state.contacts.isEmpty) {
      return _MessageView(
        icon: state.isOffline ? Icons.cloud_off_outlined : Icons.people_outline,
        title: state.isOffline ? 'No contacts saved yet' : 'No contacts yet',
        message: state.isOffline
            ? 'You are offline. Connect to the internet, then try again.'
            : 'Pull down or tap Refresh to load contacts.',
        buttonLabel: state.isOffline ? 'Try again' : 'Refresh',
        onPressed: notifier.loadInitial,
      );
    }

    // State 4: loaded list with pull-to-refresh and a bottom load-more trigger.
    return Column(
      children: [
        if (state.isOffline)
          const _StatusBanner(
            text: 'You are offline — showing saved contacts.',
            isError: false,
          ),
        if (state.errorMessage != null)
          _StatusBanner(
            text: state.errorMessage!,
            isError: true,
            onRetry: notifier.refresh,
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: notifier.refresh,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                final metrics = notification.metrics;
                // Start loading the next page when close to the bottom.
                if (metrics.pixels >= metrics.maxScrollExtent - 200) {
                  notifier.loadMore();
                }
                return false;
              },
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: state.contacts.length + 1,
                itemBuilder: (context, index) {
                  if (index == state.contacts.length) {
                    if (state.isLoadingMore) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    return const SizedBox(height: 24);
                  }
                  return ContactTile(contact: state.contacts[index]);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Centered message used for the empty and error states.
class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.icon,
    required this.title,
    required this.message,
    required this.buttonLabel,
    required this.onPressed,
  });

  final IconData icon;
  final String title;
  final String message;
  final String buttonLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: onPressed, child: Text(buttonLabel)),
          ],
        ),
      ),
    );
  }
}

/// Thin strip above the list for offline mode or an error.
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.text,
    required this.isError,
    this.onRetry,
  });

  final String text;
  final bool isError;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final background =
        isError ? colors.errorContainer : colors.surfaceContainerHighest;
    final foreground = isError ? colors.onErrorContainer : colors.onSurface;

    return Material(
      color: background,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(child: Text(text, style: TextStyle(color: foreground))),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
