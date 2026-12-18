import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_contacts/data/data_providers.dart';
import 'package:local_contacts/domain/entities/contact.dart';
import 'package:local_contacts/presentation/screens/contact_form_screen.dart';

import '../support/fake_contact_repository.dart';

Contact contact(
  int id, {
  String name = 'Emily Johnson',
  String email = 'emily@example.com',
  String phone = '5551234567',
  String avatar = '',
}) {
  return Contact(
    id: id,
    name: name,
    email: email,
    phone: phone,
    avatar: avatar,
  );
}

void main() {
  Future<void> pumpForm(
    WidgetTester tester,
    FakeContactRepository repo, {
    String initialLocation = '/contact/new',
  }) async {
    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('Home')),
        ),
        GoRoute(
          path: '/contact/new',
          builder: (context, state) => const ContactFormScreen(),
        ),
        GoRoute(
          path: '/contact/:id/edit',
          builder: (context, state) => ContactFormScreen(
            contactId: int.tryParse(state.pathParameters['id'] ?? '') ?? 0,
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [contactRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
  }

  Finder fieldAt(int index) => find.byType(TextFormField).at(index);

  String fieldText(WidgetTester tester, int index) {
    final editable = find.byType(EditableText).at(index);
    return tester.widget<EditableText>(editable).controller.text;
  }

  Future<void> fillValidForm(WidgetTester tester) async {
    await tester.enterText(fieldAt(0), 'Parth Agrawal');
    await tester.enterText(fieldAt(1), 'parth@example.com');
    await tester.enterText(fieldAt(2), '+91 98765 43210');
  }

  testWidgets('empty submit shows all required errors and creates nothing', (
    tester,
  ) async {
    final repo = FakeContactRepository();
    await pumpForm(tester, repo);

    await tester.tap(find.text('Save'));
    await tester.pump();

    expect(find.text('Name is required.'), findsOneWidget);
    expect(find.text('Email is required.'), findsOneWidget);
    expect(find.text('Phone is required.'), findsOneWidget);
    expect(repo.createCalls, 0);
    expect(find.text('New contact'), findsOneWidget);
  });

  testWidgets('invalid email and phone show inline errors', (tester) async {
    final repo = FakeContactRepository();
    await pumpForm(tester, repo);

    await tester.enterText(fieldAt(0), 'Parth');
    await tester.enterText(fieldAt(1), 'parth-at-example.com');
    await tester.enterText(fieldAt(2), '123');
    await tester.tap(find.text('Save'));
    await tester.pump();

    expect(find.text('Name is required.'), findsNothing);
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Phone must have 7 to 15 digits.'), findsOneWidget);
    expect(repo.createCalls, 0);

    await tester.enterText(fieldAt(2), 'call me');
    await tester.tap(find.text('Save'));
    await tester.pump();

    expect(
      find.text('Phone can contain only digits, spaces and a leading +.'),
      findsOneWidget,
    );
    expect(repo.createCalls, 0);
  });

  testWidgets('valid save calls createContact once and returns home', (
    tester,
  ) async {
    final repo = FakeContactRepository();
    await pumpForm(tester, repo);
    await fillValidForm(tester);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repo.createCalls, 1);
    expect(repo.updateCalls, 0);
    final draft = repo.createdDrafts.single;
    expect(draft.id, 0);
    expect(draft.name, 'Parth Agrawal');
    expect(draft.email, 'parth@example.com');
    expect(draft.phone, '+91 98765 43210');
    expect(draft.avatar, '');
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('New contact'), findsNothing);
  });

  testWidgets('rapid double tap on Save creates only once', (tester) async {
    final repo = FakeContactRepository();
    final gate = Completer<Contact>();
    repo.createHandler = (draft) => gate.future;
    await pumpForm(tester, repo);
    await fillValidForm(tester);

    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pump();

    expect(repo.createCalls, 1);
    expect(find.text('Saving...'), findsOneWidget);
    expect(find.text('New contact'), findsOneWidget);

    gate.complete(
      contact(
        -1001,
        name: 'Parth Agrawal',
        email: 'parth@example.com',
        phone: '+91 98765 43210',
      ),
    );
    await tester.pumpAndSettle();

    expect(repo.createCalls, 1);
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('edit mode pre-fills fields and updates once', (tester) async {
    final repo = FakeContactRepository(
      initialContacts: [
        contact(
          1,
          name: 'Emily Johnson',
          email: 'emily@example.com',
          phone: '5551234567',
          avatar: 'https://example.com/emily.png',
        ),
      ],
    );
    await pumpForm(tester, repo, initialLocation: '/contact/1/edit');

    expect(find.text('Edit contact'), findsOneWidget);
    expect(fieldText(tester, 0), 'Emily Johnson');
    expect(fieldText(tester, 1), 'emily@example.com');
    expect(fieldText(tester, 2), '5551234567');

    await tester.enterText(fieldAt(0), 'Emily Stone');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(repo.updateCalls, 1);
    expect(repo.createCalls, 0);
    final updated = repo.updatedContacts.single;
    expect(updated.id, 1);
    expect(updated.name, 'Emily Stone');
    expect(updated.email, 'emily@example.com');
    expect(updated.phone, '5551234567');
    expect(updated.avatar, 'https://example.com/emily.png');
    expect(repo.getContactById(1)!.syncStatus, SyncStatus.pending);
    expect(find.text('Home'), findsOneWidget);
  });
}
