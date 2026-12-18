import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/connectivity_provider.dart';
import '../providers/contact_list_notifier.dart';
import '../providers/sync_controller.dart';
import '../widgets/contact_tile.dart';

/// Contacts list with search, pull-to-refresh and load-more pagination.
class ContactsListScreen extends ConsumerStatefulWidget {
  const ContactsListScreen({super.key});

  @override
  ConsumerState<ContactsListScreen> createState() => _ContactsListScreenState();
}

class _ContactsListScreenState extends ConsumerState<ContactsListScreen> {
  final TextEditingController _searchController = TextEditingController();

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
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Clears both the text field and the notifier query in one place.
  void _clearSearch(ContactListNotifier notifier) {
    _searchController.clear();
    notifier.onQueryChanged('');
  }

  /// Opens detail, then reloads from Hive so edits/deletes show immediately.
  Future<void> _openDetail(int contactId, ContactListNotifier notifier) async {
    await context.push('/contact/$contactId');
    if (!mounted) return;
    notifier.refreshFromCache();
  }

  /// Opens the new-contact form, then reloads from Hive on return.
  Future<void> _openNewContact(ContactListNotifier notifier) async {
    await context.push('/contact/new');
    if (!mounted) return;
    notifier.refreshFromCache();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(contactListProvider);
    final notifier = ref.read(contactListProvider.notifier);
    final sync = ref.watch(syncControllerProvider);
    // Only a known "none" result is offline; while loading we do not guess.
    final isDeviceOffline =
        ref.watch(connectivityProvider).valueOrNull == false;

    // A finished flush changes Hive rows, so refresh visible badges from the
    // cache without cancelling any load that is still in flight.
    ref.listen<int>(syncControllerProvider.select((value) => value.revision), (
      previous,
      next,
    ) {
      if (previous != next) notifier.refreshBadgesFromCache();
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Contacts')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openNewContact(notifier),
        tooltip: 'New contact',
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: notifier.onQueryChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search by name or email',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear),
                        onPressed: () => _clearSearch(notifier),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
            ),
          ),
          // One strip covers both device offline and a failed request.
          if (state.isOffline || isDeviceOffline)
            const _StatusBanner(
              text: 'You are offline — showing saved contacts.',
              isError: false,
            ),
          if (sync.failedCount > 0)
            _StatusBanner(
              text: sync.failedCount == 1
                  ? "1 change couldn't be synced"
                  : "${sync.failedCount} changes couldn't be synced",
              isError: true,
              onRetry: sync.isSyncing
                  ? null
                  : () =>
                        ref.read(syncControllerProvider.notifier).retryFailed(),
            ),
          Expanded(child: _buildBody(state, notifier, isDeviceOffline)),
        ],
      ),
    );
  }

  Widget _buildBody(
    ContactsState state,
    ContactListNotifier notifier,
    bool isDeviceOffline,
  ) {
    final isOffline = state.isOffline || isDeviceOffline;

    // A non-empty query always shows search progress/results, never pagination.
    if (state.query.isNotEmpty) {
      return _buildSearchBody(state, notifier, isOffline);
    }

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
        icon: isOffline ? Icons.cloud_off_outlined : Icons.people_outline,
        title: isOffline ? 'No contacts saved yet' : 'No contacts yet',
        message: isOffline
            ? 'You are offline. Connect to the internet, then try again.'
            : 'Pull down or tap Refresh to load contacts.',
        buttonLabel: isOffline ? 'Try again' : 'Refresh',
        onPressed: notifier.loadInitial,
      );
    }

    // State 4: loaded list with pull-to-refresh and a bottom load-more trigger.
    return Column(
      children: [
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
                  final contact = state.contacts[index];
                  return ContactTile(
                    contact: contact,
                    onTap: () => _openDetail(contact.id, notifier),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Search spinner, error, no-match message, or a plain non-paginated list.
  /// Offline banners are drawn once by build(), above this body.
  Widget _buildSearchBody(
    ContactsState state,
    ContactListNotifier notifier,
    bool isOffline,
  ) {
    if (state.isSearching) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.errorMessage != null) {
      return _MessageView(
        icon: Icons.error_outline,
        title: 'Could not search contacts',
        message: state.errorMessage!,
        buttonLabel: 'Retry',
        onPressed: () => notifier.onQueryChanged(state.query),
      );
    }

    if (state.contacts.isEmpty) {
      return _MessageView(
        icon: Icons.search_off,
        title: 'No contacts match "${state.query}"',
        message: isOffline
            ? 'You are offline. Only saved contacts were searched.'
            : 'Try a different name or email.',
        buttonLabel: 'Clear search',
        onPressed: () => _clearSearch(notifier),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: state.contacts.length,
      itemBuilder: (context, index) {
        final contact = state.contacts[index];
        return ContactTile(
          contact: contact,
          onTap: () => _openDetail(contact.id, notifier),
        );
      },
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
    final background = isError
        ? colors.errorContainer
        : colors.surfaceContainerHighest;
    final foreground = isError ? colors.onErrorContainer : colors.onSurface;

    return Material(
      color: background,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(text, style: TextStyle(color: foreground)),
            ),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
