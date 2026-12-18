import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_contacts/core/api_exception.dart';
import 'package:local_contacts/data/api_service.dart';
import 'package:local_contacts/data/data_providers.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:local_contacts/domain/entities/sync_op.dart';
import 'package:local_contacts/presentation/providers/connectivity_provider.dart';
import 'package:local_contacts/presentation/screens/contacts_list_screen.dart';
import 'package:mocktail/mocktail.dart';

import '../support/fake_contact_repository.dart';

class MockApiService extends Mock implements ApiService {}

Contact contact(
  int id, {
  String? name,
  String? email,
  String? phone,
  SyncStatus status = SyncStatus.synced,
}) {
  return Contact(
    id: id,
    name: name ?? 'Contact $id',
    email: email ?? 'contact$id@example.com',
    phone: phone ?? '555000$id',
    avatar: '',
    syncStatus: status,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  Future<void> pumpList(
    WidgetTester tester,
    FakeContactRepository repo, {
    bool online = true,
    ApiService? api,
    double? textScale,
    Size surfaceSize = const Size(800, 600),
  }) async {
    await tester.binding.setSurfaceSize(surfaceSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const ContactsListScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          contactRepositoryProvider.overrideWithValue(repo),
          connectivityProvider.overrideWith(
            (ref) => Stream<bool>.value(online),
          ),
          apiServiceProvider.overrideWithValue(api ?? MockApiService()),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: textScale == null
              ? null
              : (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!,
                ),
        ),
      ),
    );
  }

  // A few bounded pumps let microtasks and provider rebuilds finish without
  // waiting on an animation that may never settle (such as a held spinner).
  Future<void> pumpFrames(WidgetTester tester, [int count = 4]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump();
    }
  }

  testWidgets('shows a spinner first, then rows with fields and a badge', (
    tester,
  ) async {
    final repo = FakeContactRepository();
    final gate = Completer<void>();
    repo.fetchGate = gate;
    repo.pageResult = [
      contact(
        1,
        name: 'Ada Lovelace',
        email: 'ada@example.com',
        phone: '5551234567',
      ),
    ];

    await pumpList(tester, repo);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Ada Lovelace'), findsNothing);

    gate.complete();
    await pumpFrames(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('ada@example.com'), findsOneWidget);
    expect(find.text('5551234567'), findsOneWidget);
    expect(find.byTooltip('Synced'), findsOneWidget);
  });

  testWidgets('shows the empty state when there are no contacts', (
    tester,
  ) async {
    await pumpList(tester, FakeContactRepository());
    await pumpFrames(tester);

    expect(find.text('No contacts yet'), findsOneWidget);
    expect(
      find.text('Pull down or tap Refresh to load contacts.'),
      findsOneWidget,
    );
    expect(find.text('Refresh'), findsOneWidget);
  });

  testWidgets('shows an error state and Retry reloads the list', (
    tester,
  ) async {
    final repo = FakeContactRepository()
      ..fetchError = const ApiException(
        kind: ApiExceptionKind.server,
        message: 'Server replied with 500.',
        statusCode: 500,
      );

    await pumpList(tester, repo);
    await pumpFrames(tester);

    expect(find.text('Could not load contacts'), findsOneWidget);
    expect(find.text('Server replied with 500.'), findsOneWidget);

    repo.fetchError = null;
    repo.pageResult = [contact(2, name: 'Recovered Row')];
    await tester.tap(find.text('Retry'));
    await pumpFrames(tester);

    expect(find.text('Could not load contacts'), findsNothing);
    expect(find.text('Recovered Row'), findsOneWidget);
    expect(repo.requestedSkips, [0, 0]);
  });

  testWidgets('shows the offline banner with cached contacts', (tester) async {
    final repo =
        FakeContactRepository(
            initialContacts: [contact(3, name: 'Offline Cached')],
          )
          ..fetchError = const ApiException(
            kind: ApiExceptionKind.network,
            message: 'No internet connection.',
          );

    await pumpList(tester, repo, online: false);
    await pumpFrames(tester);

    expect(
      find.text('You are offline — showing saved contacts.'),
      findsOneWidget,
    );
    expect(find.text('Offline Cached'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('shows the single failed-change banner, retries and hides it', (
    tester,
  ) async {
    final api = MockApiService();
    when(() => api.updateUser(any(), any())).thenAnswer((_) async => {'id': 1});
    final repo = FakeContactRepository(
      initialContacts: [contact(1, name: 'Grace', status: SyncStatus.pending)],
    );
    repo.ops.add(
      SyncOp(
        opId: 'op-1',
        type: SyncOpType.update,
        contactId: 1,
        payload: const {'id': 1, 'name': 'Grace'},
        createdAt: 0,
        retries: 3,
        status: 'failed',
      ),
    );

    await pumpList(tester, repo, api: api);
    await pumpFrames(tester);

    expect(find.text("1 change couldn't be synced"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await pumpFrames(tester, 6);

    expect(find.text("1 change couldn't be synced"), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(repo.ops, isEmpty);
    expect(repo.getContactById(1)!.syncStatus, SyncStatus.synced);
    expect(find.byTooltip('Synced'), findsOneWidget);
    verify(() => api.updateUser(any(), any())).called(1);
  });

  testWidgets('uses the plural failed-change banner for two failed ops', (
    tester,
  ) async {
    final repo = FakeContactRepository(
      initialContacts: [
        contact(1, name: 'One'),
        contact(2, name: 'Two'),
      ],
    );
    repo.ops.addAll([
      SyncOp(
        opId: 'op-1',
        type: SyncOpType.update,
        contactId: 1,
        payload: const {'id': 1},
        createdAt: 0,
        retries: 3,
        status: 'failed',
      ),
      SyncOp(
        opId: 'op-2',
        type: SyncOpType.delete,
        contactId: 2,
        payload: null,
        createdAt: 0,
        retries: 3,
        status: 'failed',
      ),
    ]);

    await pumpList(tester, repo);
    await pumpFrames(tester);

    expect(find.text("2 changes couldn't be synced"), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('search waits for the debounce and cancels the earlier timer', (
    tester,
  ) async {
    final repo = FakeContactRepository(
      initialContacts: [
        contact(1, name: 'Anna'),
        contact(2, name: 'Bob'),
      ],
    );
    await pumpList(tester, repo);
    await pumpFrames(tester);

    expect(find.text('Anna'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ann');
    await tester.pump(const Duration(milliseconds: 200));
    expect(repo.searchQueries, isEmpty);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'bob');
    await tester.pump(const Duration(milliseconds: 349));
    expect(repo.searchQueries, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(repo.searchQueries, ['bob']);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Anna'), findsNothing);
  });

  testWidgets('drops a stale search result when the query changes', (
    tester,
  ) async {
    final repo = FakeContactRepository(
      initialContacts: [
        contact(1, name: 'Anna'),
        contact(2, name: 'Bob'),
      ],
    );
    final slowAnna = Completer<void>();
    repo.searchGates['ann'] = slowAnna;

    await pumpList(tester, repo);
    await pumpFrames(tester);

    await tester.enterText(find.byType(TextField), 'ann');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(repo.searchQueries, ['ann']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'bob');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(repo.searchQueries, ['ann', 'bob']);
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Anna'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    slowAnna.complete();
    await pumpFrames(tester);

    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Anna'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('long rows and all badges fit 320x480 at 1.5 text scale', (
    tester,
  ) async {
    final repo = FakeContactRepository(
      initialContacts: [
        contact(
          1,
          name: 'Alexandria Montgomery-Wellington the Third',
          email: 'alexandria.montgomery-wellington@example.com',
          phone: '+1 555 123 4567',
        ),
        contact(
          2,
          name: 'Bartholomew Maximilian Featherstonehaugh',
          email: 'bartholomew.featherstonehaugh@example.com',
          phone: '+44 20 7946 0958',
          status: SyncStatus.pending,
        ),
        contact(
          3,
          name: 'Cassandra Evangeline von Hohenstein',
          email: 'cassandra.von.hohenstein@example.com',
          phone: '+49 30 1234567',
          status: SyncStatus.failed,
        ),
      ],
    );

    await pumpList(
      tester,
      repo,
      textScale: 1.5,
      surfaceSize: const Size(320, 480),
    );
    await pumpFrames(tester);

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Synced'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    expect(
      find.text('Alexandria Montgomery-Wellington the Third'),
      findsOneWidget,
    );
  });
}
