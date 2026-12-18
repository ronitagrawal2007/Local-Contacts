# Local Contacts

Local Contacts is an offline-first Contacts Manager built with Flutter 3.41.9 stable and Dart 3.11.5. It reads users from the public DummyJSON API, caches them in a local Hive database, and keeps working without a connection. Create, edit and delete are applied locally first, queued in a FIFO sync queue, and sent to the API when connectivity returns.

## Setup and run

### Prerequisites

- Flutter 3.41.9 stable with Dart 3.11.5 (`flutter --version`).
- Android SDK with accepted licenses plus a connected Android device or emulator for release APK builds; Chrome is an alternative target for `flutter run`.
- `adb` from Android platform-tools if you want to install the APK from the command line.
- No API key is needed; DummyJSON is public.

Run all commands from the repository root.

### Get dependencies and start the app

```bash
flutter pub get
flutter run
```

`flutter run` uses the connected device, emulator or Chrome target that Flutter selects. `flutter doctor` can confirm the toolchain before running.

### Tests and coverage

```bash
flutter test
flutter test --coverage
```

Coverage is written to `coverage/lcov.info`, which is git-ignored.

### Build and install the release APK

```bash
flutter build apk --release
```

The APK is written to:

```text
build/app/outputs/flutter-apk/app-release.apk
```

Install it on a connected phone with:

```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

Alternatively, copy `build/app/outputs/flutter-apk/app-release.apk` to the phone and open it there. The phone may ask you to allow installing from unknown sources. The APK and the `build/` directory are git-ignored and are not committed.

## Architecture

The app is layered as presentation -> domain -> data. The domain layer defines the contracts; the data layer implements them. Widgets do not call the network or Hive directly.

```text
presentation:  screens / widgets
                     |
                     v
               providers / notifiers
                     |
                     v
domain:        use-cases  --->  ContactRepository (interface)
                                      ^
                                      |
data:                       ContactRepositoryImpl
                            /        |          \
                    ApiService   HiveContacts  HiveSyncQueue
                                      Store       (sync_box)
                                      ^
                                      |
                                 SyncService
```

```text
lib/
  main.dart
  core/
    api_config.dart
    api_exception.dart
    app_router.dart
    validators.dart
  domain/
    contact_repository.dart
    entities/
      contact.dart
      sync_op.dart
    use_cases/
      contact_use_cases.dart
  data/
    api_service.dart
    data_providers.dart
    local/
      hive_contacts_store.dart
      hive_sync_queue.dart
    repository/
      contact_repository_impl.dart
    sync/
      sync_service.dart
  presentation/
    providers/
      connectivity_provider.dart
      contact_detail_providers.dart
      contact_form_providers.dart
      contact_list_notifier.dart
      sync_controller.dart
    screens/
      contacts_list_screen.dart
      contact_detail_screen.dart
      contact_form_screen.dart
    widgets/
      contact_tile.dart
      sync_badge.dart
test/
  support/fake_contact_repository.dart
  data/repository/contact_repository_test.dart
  data/sync/sync_service_test.dart
  presentation/contacts_list_screen_test.dart
  presentation/contact_form_screen_test.dart
  presentation/sync_controller_test.dart
```

- **Presentation** contains screens, widgets and Riverpod providers/notifiers. Screens watch state and call notifier methods; they do not construct repositories or reach global data objects.
- **Domain** contains the immutable `Contact` and `SyncOp` entities, the `ContactRepository` interface, and one small use-case class per screen action.
- **Data** contains `ApiService` (HTTP), `HiveContactsStore` and `HiveSyncQueue` (local storage), `ContactRepositoryImpl` (implements the domain interface), and `SyncService` (queue processing).
- **Dependency injection** uses Riverpod providers. `main.dart` opens the Hive boxes and overrides `contactsStoreProvider` and `syncQueueProvider`; `data_providers.dart` builds the single API service, repository and sync service. There are no service locators or data globals read from widgets.
- **Routing** uses go_router with four routes: `/` (list), `/contact/new` (create), `/contact/:id` (detail), and `/contact/:id/edit` (edit). `/contact/new` is declared before `/contact/:id` so `new` is never parsed as an id.

## Choices and reasoning

- **Riverpod for state management:** providers give testable dependency injection and let screens watch immutable state without holding data-layer objects. Widget tests override the repository with a fake in one place.
- **Hive as the real local database:** Hive stores contacts as plain maps, needs no SQL setup, and requires no code generation. It works on device and is fast enough for synchronous reads on the UI thread.
- **`http` with timeouts and a typed `ApiException`:** one small HTTP dependency, a 10-second timeout on every request, and four error kinds (`network`, `timeout`, `server`, `parse`) let the UI distinguish "offline" from "server failed".
- **go_router:** URLs drive the screens and back/forward navigation works, including deep links to a contact or its edit form.
- **Hand-written immutable entities with `toJson`/`fromJson`:** no `build_runner` or generated adapters; equality, copying and Hive serialization stay explicit and easy to review.

## Offline-first and sync

- **Hive is the single source of truth.** The UI reads cached contacts from Hive. The first list page and search results come from the API, but fresh server rows are written to Hive before they are returned. A restart shows saved rows immediately.
- **Negative ids are permanent local ids.** A contact created on the device gets a negative id derived from the local clock. A successful create sync only flips its badge to synced; the id is never replaced by the server id.
- **The sync queue lives in `sync_box`.** Every create, update and delete is stored as a `SyncOp` with a payload, retry count and status. Operations are sent in FIFO order.
- **Badges show sync state.** `Synced` is a green check, `Pending` is an amber label, and `Failed` is a red label on the contact row and detail screen.
- **Automatic flush.** `SyncController` flushes once at startup if the device is already online, and again whenever connectivity changes from offline to online. A second flush cannot overlap an active one.
- **Online mutations flush automatically.** A mutation made while online schedules a debounced (~300 ms) flush so badges flip to Synced without waiting for a reconnect.
- **Retry with backoff.** Each operation is attempted up to three times. `backoffFor(retries)` is `2^retries` seconds capped at 30 seconds: 2, 4, 8, ... 30. In one flush run the waits are 2 seconds after the first failure and 4 seconds after the second; the third failure marks the operation failed. Later flushes skip failed operations until the user retries.
- **Failure banner.** When any operation is failed, the list shows `1 change couldn't be synced` or `N changes couldn't be synced` with a **Retry** button. Retry resets failed operations to pending and flushes immediately.
- **Startup flush does not cancel the first page.** A finished flush bumps a revision that makes visible rows refresh their badges from Hive through `refreshBadgesFromCache()`. That method does not cancel an in-flight request or change loading flags, so the startup flush cannot abort the first page load.

## Conflict and ordering case

The assignment's case is: a contact is created offline, then edited or deleted before the create sync runs.

- **Create then edit before sync:** the queued create operation is rewritten with the edited payload. No separate update operation is added, and the create keeps its original queue id and creation time. When the flush runs, the server receives the latest values.
- **Create then delete before sync:** the Hive row is deleted and every queued operation for that contact is removed. Nothing is sent to the server because the contact never existed there.
- **Edit then delete after sync:** deleting a synced contact removes its Hive row, drops earlier queued update operations for it, and leaves a single delete operation.

**DummyJSON assumption.** DummyJSON simulates writes: create, update and delete responses are returned but never persisted. The id returned by a simulated create does not exist, and `PUT`/`DELETE` on a simulated or negative id returns 404. Local Contacts therefore treats a device-created contact as local-only forever:

- Its follow-up update and delete operations are queued normally and show the Pending badge.
- During flush those operations resolve locally with zero API calls, because a negative-id non-create operation is a no-op.
- Page 1 and online search always include negative-id rows, at any sync status.
- Detail refresh never sends a GET for a negative id; it returns the cached row.

## Edge cases

| Case | Behaviour |
| --- | --- |
| First launch offline with an empty cache | The spinner stops and the list shows "No contacts saved yet" with an offline explanation and a Try again button. No endless loading. |
| Connection drops mid-pagination | The footer spinner stops. A network/timeout error shows the offline banner; a server/parse error shows a retry banner. Already loaded rows stay visible. |
| Connection drops mid-sync | The current operation retries with backoff. After three failures it is marked Failed and the list shows the failed-change banner with Retry. Returning online does not silently retry failed operations; the user presses Retry. |
| Rapid typing / stale search responses | Search waits 350 ms after typing stops. Each query gets a request id, and a response from an older query is discarded. Clearing the box reloads page 1 immediately. |
| Create-edit-delete before sync | Handled by the conflict rules above: rewrite the create payload, or cancel local create/delete pairs. |
| Double-tap Save | The form ignores the second tap while saving, disables the button, and shows "Saving...". Only one contact is created. |
| Long names / unusual characters | Names accept any non-empty text up to 60 characters. The list truncates long names, emails and phones with an ellipsis; the detail name wraps up to three lines. The 320x480 test uses long names, emails and phone numbers. |
| Small screens / text scaling | A widget test renders the list at 320x480 with 1.5x text scale and checks for overflow exceptions. |
| Missing or empty fields | Blank name, email or phone is shown as an em dash instead of an empty gap. |
| Broken avatar image | The avatar falls back to the contact's initials; an empty avatar URL also shows initials. |

## Testing

Run all tests with:

```bash
flutter test
```

There are 48 tests:

- **24 repository unit tests** (`test/data/repository/contact_repository_test.dart`): real Hive boxes in a unique temporary directory per test, a mocktail-mocked `ApiService`, and no real network calls. They cover page mapping and caching, parse/server/network errors, local-row merging, search fallback, refresh rules, create/update/delete queue behaviour, retry marking and badge updates.
- **6 sync-service unit tests** (`test/data/sync/sync_service_test.dart`): FIFO sends, backoff/failure/reset, skipping already-failed operations, local-only negative-id update/delete, `backoffFor`, and re-entrancy.
- **4 sync-controller tests** (`test/presentation/sync_controller_test.dart`): an online save schedules one flush and syncs the create, an offline save stays pending without an API call, duplicate schedules coalesce into one flush, and a mutation during an active flush schedules one coalesced follow-up flush.
- **9 list widget tests** (`test/presentation/contacts_list_screen_test.dart`): loading, empty, error/retry, offline banner, failed-change banner, search debounce, stale responses, and small-screen/text-scale layout.
- **5 form widget tests** (`test/presentation/contact_form_screen_test.dart`): validation, create, double-tap, edit prefill and update. Widget tests use an in-memory `FakeContactRepository`, with no Hive, disk or network I/O.

Approximate line coverage from `flutter test --coverage` on the final code:

| Area | Line coverage |
| --- | --- |
| `lib/data` (all) | 80.9% |
| `lib/data/sync` | 97.8% |
| `lib/data/repository` | 98.5% |
| `lib/data/local` | 90.9% |
| `lib/domain` | 87.5% |
| `lib/presentation` | 75.3% |
| `lib/` overall | 78.6% |

These numbers are approximate and may move by a line or two.

## Completed, skipped and known issues

**Completed**

- Contact list with pagination and pull-to-refresh.
- Online search with offline cached fallback.
- Contact detail screen with refresh, edit and delete confirmation.
- Validated create and edit form.
- Offline-first Hive store and FIFO sync queue.
- Retry with exponential backoff, failure banner and manual Retry.
- Connectivity awareness with automatic flush at startup and when coming online.
- go_router navigation.
- 48 tests passing.
- Release APK built successfully.

**Skipped optional bonuses**

- Persistent dark theme.
- CI workflow.
- Keyset/sort pagination.
- Golden tests.

**Known limitations**

- DummyJSON writes are simulated and never persist server-side. This is intentional for the assignment.
- Contacts created on the device are local-only forever because their negative ids do not exist on DummyJSON.
- The app uses a single global contact store; there is no multi-user or per-account separation.

**Verification note:** `flutter analyze` reports no issues, all 48 tests pass, and `flutter build apk --release` produced `build/app/outputs/flutter-apk/app-release.apk`. On a connected Xiaomi Android 16 phone, the release APK installed, launched, and loaded real DummyJSON contacts with `Synced` badges and no crash logs. The create-contact -> `Synced` flow was manually confirmed on the same Xiaomi Android 16 phone with the release APK, showing the row move from `Pending` to `Synced` within a couple of seconds; automated input injection (`INJECT_EVENTS`) remains blocked on that device, so the manual check was used instead.

## Assumptions

- DummyJSON user fields map to `Contact` as follows: `id` -> `id`, `firstName` + `lastName` -> `name` (trimmed and joined), `email` -> `email`, `phone` -> `phone`, `image` -> `avatar`.
- The page size is 10.
- Missing text fields become empty strings.
- Pending and failed local rows always win over server copies of the same id.
- Local timestamps are used for negative contact ids and queue operation ids; a per-repository counter keeps operation ids unique within the same microsecond.


## GitHub Link

https://github.com/ronitagrawal2007/Local-Contacts

## App Link

https://github.com/ronitagrawal2007/Local-Contacts/releases/tag/v1.0.0

## Image

<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/bd8801e1-a8c6-4840-9795-fa493ff124d5" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/ce8d01c5-2bc5-40d6-9dc7-0e5d7d8c8fbe" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/126d080b-8153-4bda-9f29-1e522b9c6b35" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/56023b47-4a5b-44f5-a22b-2657dcf03091" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/e0eb0847-5681-4693-92fe-5ccd94cba827" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/100f68ba-1b31-4846-b3ed-f49bd31e65d1" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/1d336553-4b5a-4f63-82e8-aeffb28fd10e" />
<img width="575" height="1280" alt="image" src="https://github.com/user-attachments/assets/f087c11c-593e-4095-95db-f529ced26b88" />   


## Video



https://github.com/user-attachments/assets/3087e251-3555-4aa3-a1b9-b281d7260678


