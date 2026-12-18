import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_exception.dart';
import '../../data/data_providers.dart';
import '../../domain/entities/contact.dart';
import '../../domain/use_cases/contact_use_cases.dart';

/// Exposes the use-cases as providers so the notifier only asks for them.
final getContactsPageProvider = Provider<GetContactsPage>((ref) {
  return GetContactsPage(ref.watch(contactRepositoryProvider));
});

final getCachedContactsProvider = Provider<GetCachedContacts>((ref) {
  return GetCachedContacts(ref.watch(contactRepositoryProvider));
});

final searchContactsProvider = Provider<SearchContacts>((ref) {
  return SearchContacts(ref.watch(contactRepositoryProvider));
});

/// Immutable snapshot of everything the contacts list screen needs to draw.
class ContactsState {
  const ContactsState({
    this.contacts = const <Contact>[],
    this.isLoadingInitial = true,
    this.isLoadingMore = false,
    this.isSearching = false,
    this.hasMore = false,
    this.isOffline = false,
    this.errorMessage,
    this.query = '',
  });

  /// Contacts currently shown in the list, in display order.
  final List<Contact> contacts;

  /// True while the first page is loading (full-screen spinner).
  final bool isLoadingInitial;

  /// True while the next page is loading (footer spinner).
  final bool isLoadingMore;

  /// True while the search debounce or request is running.
  final bool isSearching;

  /// True while the server may still have more pages.
  final bool hasMore;

  /// True when the last call failed because of no internet or a timeout.
  final bool isOffline;

  /// Non-null when the last call failed with a server or parse error.
  final String? errorMessage;

  /// Current search text; empty means the normal paginated list.
  final String query;

  ContactsState copyWith({
    List<Contact>? contacts,
    bool? isLoadingInitial,
    bool? isLoadingMore,
    bool? isSearching,
    bool? hasMore,
    bool? isOffline,
    String? errorMessage,
    bool clearError = false,
    String? query,
  }) {
    return ContactsState(
      contacts: contacts ?? this.contacts,
      isLoadingInitial: isLoadingInitial ?? this.isLoadingInitial,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isSearching: isSearching ?? this.isSearching,
      hasMore: hasMore ?? this.hasMore,
      isOffline: isOffline ?? this.isOffline,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      query: query ?? this.query,
    );
  }
}

/// Owns the first load, pagination, search and error/offline state of the list.
class ContactListNotifier extends Notifier<ContactsState> {
  /// Rows requested per page; matches ApiConfig.pageSize.
  static const int pageSize = 10;

  // Wait until typing pauses for 350 ms before calling the search API.
  static const Duration _searchDebounce = Duration(milliseconds: 350);

  late GetContactsPage _getContactsPage;
  late GetCachedContacts _getCachedContacts;
  late SearchContacts _searchContacts;

  // Number of API rows already fetched for the current list.
  int _skip = 0;

  // Latest operation token; older responses with a smaller id are ignored.
  int _requestId = 0;
  Timer? _debounceTimer;
  bool _disposed = false;

  @override
  ContactsState build() {
    _disposed = false;
    _getContactsPage = ref.watch(getContactsPageProvider);
    _getCachedContacts = ref.watch(getCachedContactsProvider);
    _searchContacts = ref.watch(searchContactsProvider);

    ref.onDispose(() {
      _disposed = true;
      _debounceTimer?.cancel();
    });

    return const ContactsState();
  }

  bool _isCurrent(int requestId) => !_disposed && requestId == _requestId;

  /// First load: show cache when present, then fetch page 1 from the API.
  Future<void> loadInitial() => _loadFirstPage(++_requestId);

  /// Page 1 used by first load and by clearing the search box.
  Future<void> _loadFirstPage(int requestId) async {
    _skip = 0;
    final cached = _getCachedContacts.execute();

    state = state.copyWith(
      contacts: cached,
      // Full-screen spinner only when there is nothing cached to show.
      isLoadingInitial: cached.isEmpty,
      isLoadingMore: false,
      isSearching: false,
      hasMore: false,
      isOffline: false,
      clearError: true,
    );

    try {
      final page = await _getContactsPage.execute(limit: pageSize, skip: 0);
      if (!_isCurrent(requestId)) return;
      // Appended local rows have negative ids and must not count as server
      // rows, otherwise the next skip would jump over real server data.
      final serverCount = page.where((contact) => contact.id > 0).length;
      _skip = serverCount;
      state = state.copyWith(
        contacts: page,
        isLoadingInitial: false,
        isLoadingMore: false,
        hasMore: serverCount == pageSize,
        isOffline: false,
        clearError: true,
      );
    } on ApiException catch (error) {
      if (!_isCurrent(requestId)) return;
      _handleFirstPageError(error, cached);
    }
  }

  /// Pull-to-refresh: fetch page 1 again and replace the visible list.
  Future<void> refresh() async {
    final requestId = ++_requestId;
    final currentContacts = state.contacts;
    _skip = 0;
    state = state.copyWith(clearError: true);

    try {
      final page = await _getContactsPage.execute(limit: pageSize, skip: 0);
      if (!_isCurrent(requestId)) return;
      // Appended local rows have negative ids and must not count as server
      // rows, otherwise the next skip would jump over real server data.
      final serverCount = page.where((contact) => contact.id > 0).length;
      _skip = serverCount;
      state = state.copyWith(
        contacts: page,
        isLoadingInitial: false,
        isLoadingMore: false,
        hasMore: serverCount == pageSize,
        isOffline: false,
        clearError: true,
      );
    } on ApiException catch (error) {
      if (!_isCurrent(requestId)) return;
      _handleFirstPageError(error, currentContacts);
    }
  }

  /// Reloads the visible list from Hive only (no network) after returning
  /// from a detail/form route, so local create/edit/delete shows at once.
  void refreshFromCache() {
    if (_disposed) return;
    _debounceTimer?.cancel();
    // Local rows are the source of truth now; drop any response in flight.
    _requestId++;

    final cached = _getCachedContacts.execute();
    final query = state.query;
    final contacts = query.isEmpty
        ? cached
        : cached.where((contact) {
            final needle = query.toLowerCase();
            return contact.name.toLowerCase().contains(needle) ||
                contact.email.toLowerCase().contains(needle);
          }).toList();

    state = state.copyWith(
      contacts: contacts,
      isLoadingInitial: false,
      isLoadingMore: false,
      isSearching: false,
      clearError: true,
    );
  }

  /// Replaces visible rows with their latest Hive copies after a sync flush.
  /// Unlike refreshFromCache, this leaves in-flight requests and the loading
  /// state alone so a startup flush cannot cancel the first page load.
  void refreshBadgesFromCache() {
    if (_disposed) return;
    final latest = {
      for (final contact in _getCachedContacts.execute()) contact.id: contact,
    };
    state = state.copyWith(
      contacts: [
        for (final contact in state.contacts) latest[contact.id] ?? contact,
      ],
    );
  }

  /// Loads the next page when the user scrolls near the bottom.
  Future<void> loadMore() async {
    if (state.query.isNotEmpty ||
        state.isSearching ||
        state.isLoadingInitial ||
        state.isLoadingMore ||
        !state.hasMore ||
        state.isOffline) {
      return;
    }

    final requestId = ++_requestId;
    state = state.copyWith(isLoadingMore: true, clearError: true);

    try {
      final page = await _getContactsPage.execute(limit: pageSize, skip: _skip);
      if (!_isCurrent(requestId)) return;
      // Only positive ids came from the server; local rows are free extras.
      final serverCount = page.where((contact) => contact.id > 0).length;
      _skip += serverCount;
      // Skip ids already visible (for example after refreshFromCache showed
      // Hive rows that belong to this server page).
      final shownIds = state.contacts.map((contact) => contact.id).toSet();
      final fresh = page
          .where((contact) => !shownIds.contains(contact.id))
          .toList();
      state = state.copyWith(
        contacts: [...state.contacts, ...fresh],
        isLoadingMore: false,
        hasMore: serverCount == pageSize,
      );
    } on ApiException catch (error) {
      if (!_isCurrent(requestId)) return;
      final isConnectionProblem =
          error.kind == ApiExceptionKind.network ||
          error.kind == ApiExceptionKind.timeout;
      state = state.copyWith(
        isLoadingMore: false,
        isOffline: isConnectionProblem,
        errorMessage: isConnectionProblem ? null : error.message,
        clearError: isConnectionProblem,
      );
    }
  }

  /// Called on every search box change; waits 350 ms before searching.
  void onQueryChanged(String query) {
    _debounceTimer?.cancel();
    // Every new query invalidates any search or page load already in flight.
    final requestId = ++_requestId;
    final trimmed = query.trim();

    if (trimmed.isEmpty) {
      // Empty query is not debounced: restore the normal paginated list now.
      state = state.copyWith(
        query: '',
        isSearching: false,
        isLoadingMore: false,
        hasMore: false,
        clearError: true,
      );
      _loadFirstPage(requestId);
      return;
    }

    state = state.copyWith(
      query: trimmed,
      isSearching: true,
      isLoadingMore: false,
      hasMore: false,
      isOffline: false,
      clearError: true,
    );

    _debounceTimer = Timer(_searchDebounce, () {
      _search(trimmed, requestId);
    });
  }

  /// Runs the actual search; stale responses are dropped by requestId.
  Future<void> _search(String query, int requestId) async {
    if (!_isCurrent(requestId)) return;

    try {
      final result = await _searchContacts.execute(query);
      if (!_isCurrent(requestId)) return;

      state = state.copyWith(
        contacts: result.contacts,
        isLoadingInitial: false,
        isLoadingMore: false,
        isSearching: false,
        hasMore: false,
        isOffline: result.isOffline,
        clearError: true,
      );
    } on ApiException catch (error) {
      if (!_isCurrent(requestId)) return;

      state = state.copyWith(
        contacts: const <Contact>[],
        isLoadingInitial: false,
        isLoadingMore: false,
        isSearching: false,
        hasMore: false,
        isOffline: false,
        errorMessage: error.message,
      );
    }
  }

  /// Keeps fallback contacts visible and turns the error into offline or an
  /// error message, so the spinner always stops.
  void _handleFirstPageError(ApiException error, List<Contact> fallback) {
    final isConnectionProblem =
        error.kind == ApiExceptionKind.network ||
        error.kind == ApiExceptionKind.timeout;

    state = state.copyWith(
      contacts: fallback,
      isLoadingInitial: false,
      isLoadingMore: false,
      hasMore: false,
      isOffline: isConnectionProblem,
      errorMessage: isConnectionProblem ? null : error.message,
      clearError: isConnectionProblem,
    );
  }
}

/// The list screen watches this provider; buttons call its notifier methods.
final contactListProvider =
    NotifierProvider<ContactListNotifier, ContactsState>(
      ContactListNotifier.new,
    );
