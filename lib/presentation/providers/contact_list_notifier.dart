import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_exception.dart';
import '../../data/data_providers.dart';
import '../../domain/entities/contact.dart';
import '../../domain/use_cases/contact_use_cases.dart';

/// Exposes the three use-cases as providers so the notifier only asks for them.
final getContactsPageProvider = Provider<GetContactsPage>((ref) {
  return GetContactsPage(ref.watch(contactRepositoryProvider));
});

final getCachedContactsProvider = Provider<GetCachedContacts>((ref) {
  return GetCachedContacts(ref.watch(contactRepositoryProvider));
});

/// Immutable snapshot of everything the contacts list screen needs to draw.
class ContactsState {
  const ContactsState({
    this.contacts = const <Contact>[],
    this.isLoadingInitial = true,
    this.isLoadingMore = false,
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
      hasMore: hasMore ?? this.hasMore,
      isOffline: isOffline ?? this.isOffline,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      query: query ?? this.query,
    );
  }
}

/// Owns the first load, pagination and error/offline state of the list.
class ContactListNotifier extends Notifier<ContactsState> {
  /// Rows requested per page; matches ApiConfig.pageSize.
  static const int pageSize = 10;

  late GetContactsPage _getContactsPage;
  late GetCachedContacts _getCachedContacts;

  // Number of API rows already fetched for the current list.
  int _skip = 0;

  @override
  ContactsState build() {
    _getContactsPage = ref.watch(getContactsPageProvider);
    _getCachedContacts = ref.watch(getCachedContactsProvider);
    return const ContactsState();
  }

  /// First load: show cache when present, then fetch page 1 from the API.
  Future<void> loadInitial() async {
    _skip = 0;
    final cached = _getCachedContacts.execute();

    state = state.copyWith(
      contacts: cached,
      // Full-screen spinner only when there is nothing cached to show.
      isLoadingInitial: cached.isEmpty,
      isLoadingMore: false,
      hasMore: false,
      isOffline: false,
      clearError: true,
    );

    try {
      final page = await _getContactsPage.execute(limit: pageSize, skip: 0);
      _skip = page.length;
      state = state.copyWith(
        contacts: page,
        isLoadingInitial: false,
        isLoadingMore: false,
        hasMore: page.length == pageSize,
        isOffline: false,
        clearError: true,
      );
    } on ApiException catch (error) {
      _handleFirstPageError(error, cached);
    }
  }

  /// Pull-to-refresh: fetch page 1 again and replace the visible list.
  Future<void> refresh() async {
    final currentContacts = state.contacts;
    _skip = 0;
    state = state.copyWith(clearError: true);

    try {
      final page = await _getContactsPage.execute(limit: pageSize, skip: 0);
      _skip = page.length;
      state = state.copyWith(
        contacts: page,
        isLoadingInitial: false,
        isLoadingMore: false,
        hasMore: page.length == pageSize,
        isOffline: false,
        clearError: true,
      );
    } on ApiException catch (error) {
      _handleFirstPageError(error, currentContacts);
    }
  }

  /// Loads the next page when the user scrolls near the bottom.
  Future<void> loadMore() async {
    if (state.isLoadingInitial ||
        state.isLoadingMore ||
        !state.hasMore ||
        state.isOffline) {
      return;
    }

    state = state.copyWith(isLoadingMore: true, clearError: true);

    try {
      final page = await _getContactsPage.execute(limit: pageSize, skip: _skip);
      _skip += page.length;
      state = state.copyWith(
        contacts: [...state.contacts, ...page],
        isLoadingMore: false,
        hasMore: page.length == pageSize,
      );
    } on ApiException catch (error) {
      final isConnectionProblem = error.kind == ApiExceptionKind.network ||
          error.kind == ApiExceptionKind.timeout;
      state = state.copyWith(
        isLoadingMore: false,
        isOffline: isConnectionProblem,
        errorMessage: isConnectionProblem ? null : error.message,
        clearError: isConnectionProblem,
      );
    }
  }

  /// Keeps fallback contacts visible and turns the error into offline or an
  /// error message, so the spinner always stops.
  void _handleFirstPageError(ApiException error, List<Contact> fallback) {
    final isConnectionProblem = error.kind == ApiExceptionKind.network ||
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
final contactListProvider = NotifierProvider<ContactListNotifier, ContactsState>(
  ContactListNotifier.new,
);
