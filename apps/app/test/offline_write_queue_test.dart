import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@bistro.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

InMemoryKitchenHeroTransport _createTransport() {
  return InMemoryKitchenHeroTransport.healthy(
    readiness: ReadinessStatus(
      status: HealthStatuses.ok,
      service: 'kitchen_hero_api',
      timestampUtc: DateTime.utc(2026, 12, 25, 14),
      bistroName: 'The Restaurant',
      bistroTimezone: 'America/Winnipeg',
      postgres: const DependencyHealth(healthy: true),
      objectStorage: const DependencyHealth(healthy: true),
    ),
  )..registerStaffMember(_adminStaff, password: 'admin-password');
}

Future<({ChecklistRunDetail run, String cookToken})> _seedCookAndChecklistRun(
  InMemoryKitchenHeroTransport transport,
) async {
  final admin = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'admin@bistro.local',
      password: 'admin-password',
    ),
  );
  await transport.createStaffMember(
    accessToken: admin.accessToken,
    request: const CreateStaffMemberRequest(
      displayName: 'Alex Cook',
      email: 'alex.cook@bistro.local',
      roles: <StaffRole>[StaffRole.cook],
      password: 'cook-password',
      pin: '1357',
    ),
  );
  final cook = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'alex.cook@bistro.local',
      password: 'cook-password',
    ),
  );
  final template = await transport.createChecklistTemplate(
    accessToken: admin.accessToken,
    request: const CreateChecklistTemplateRequest(
      title: 'Opening Prep',
      assignedRoles: <StaffRole>[StaffRole.cook],
      scheduleType: ChecklistScheduleType.adHoc,
      items: <ChecklistTemplateItemInput>[
        ChecklistTemplateItemInput(
          label: 'Sanitize prep counter',
          itemType: ChecklistItemType.checkbox,
        ),
        ChecklistTemplateItemInput(
          label: 'Verify fryer oil level',
          itemType: ChecklistItemType.checkbox,
        ),
      ],
    ),
  );
  final run = await transport.startAdHocChecklistRun(
    token: cook.accessToken,
    request: StartAdHocChecklistRunRequest(templateId: template.id),
  );
  return (run: run, cookToken: cook.accessToken);
}

Future<void> _signInCook(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('login_email_field')),
    'alex.cook@bistro.local',
  );
  await tester.enterText(
    find.byKey(const Key('login_password_field')),
    'cook-password',
  );
  await tester.tap(find.byKey(const Key('login_submit_button')));
  await tester.pumpAndSettle();
}

Future<void> _openRunCard(WidgetTester tester, String runId) async {
  final card = find.byKey(Key('checklist_run_card_$runId'));
  expect(card, findsOneWidget);
  await tester.ensureVisible(card);
  await tester.tap(card);
  await tester.pumpAndSettle();
}

void main() {
  group('Sprint 4 Ticket 05: Offline Write-Queue & Conflict/PIN Recovery', () {
    testWidgets(
      'queues operational checklist update offline, persists across app '
      'restart, and auto-replays with Idempotency-Key on reconnect',
      (tester) async {
        final transport = _createTransport();
        final seeded = await _seedCookAndChecklistRun(transport);
        final item1 = seeded.run.items[0];
        final sessionStorage = InMemorySessionStorage();
        final offlineStore = InMemoryOfflineQueueStore();

        final harness1 = AppTestHarness(
          transport: transport,
          sessionStorage: sessionStorage,
          offlineQueueStore: offlineStore,
        );
        await harness1.pumpApp(tester);
        await tester.pumpAndSettle();
        await _signInCook(tester);
        await _openRunCard(tester, seeded.run.run.id);

        // Simulate Wi-Fi drop for operational mutations.
        transport.operationalMutationInterceptor = (_) => const ApiException(
              statusCode: 0,
              error: ApiError(
                code: ApiErrorCodes.networkError,
                message: 'No network connection.',
              ),
            );

        // Check item 1 while offline -> optimistic UI + queued indicator.
        await tester.tap(find.byKey(Key('item_check_button_${item1.id}')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('offline_sync_status_button')),
          findsOneWidget,
        );
        expect(find.text('Queued (1 pending sync)'), findsOneWidget);

        final persisted = await offlineStore.readEntries();
        expect(persisted, hasLength(1));
        final queuedKey = persisted.single['idempotencyKey']! as String;
        expect(queuedKey, isNotEmpty);

        // Simulate full app restart while still offline (realtime connect
        // fails).
        transport.failRealtimeConnect = true;
        final harness2 = AppTestHarness(
          transport: transport,
          sessionStorage: sessionStorage,
          offlineQueueStore: offlineStore,
        );
        await harness2.pumpApp(tester);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));

        // Persisted queued item survives app restart.
        expect(
          find.byKey(const Key('offline_sync_status_button')),
          findsOneWidget,
        );
        expect(find.text('Queued (1 pending sync)'), findsOneWidget);

        // Restore connectivity and let WebSocket reconnect trigger auto-replay.
        transport
          ..operationalMutationInterceptor = null
          ..failRealtimeConnect = false
          ..recordedIdempotencyKeys.clear();

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        // Queue drained automatically with the exact persisted Idempotency-Key.
        expect(
          find.byKey(const Key('offline_sync_status_button')),
          findsNothing,
        );
        expect(transport.recordedIdempotencyKeys, contains(queuedKey));
        expect(await offlineStore.readEntries(), isEmpty);

        // Server state reflects the replayed mutation.
        final serverRun = await transport.fetchChecklistRun(
          token: seeded.cookToken,
          runId: seeded.run.run.id,
        );
        expect(
          serverRun.items.firstWhere((i) => i.id == item1.id).state,
          ChecklistRunItemState.checked,
        );
      },
    );

    testWidgets(
      'quarantines permanent 4xx conflict individually without blocking '
      'unrelated queued writes and supports Retry and Discard',
      (tester) async {
        final transport = _createTransport();
        final seeded = await _seedCookAndChecklistRun(transport);
        final item1 = seeded.run.items[0];
        final item2 = seeded.run.items[1];
        final offlineStore = InMemoryOfflineQueueStore();

        final harness = AppTestHarness(
          transport: transport,
          offlineQueueStore: offlineStore,
        );
        await harness.pumpApp(
          tester,
          viewportSize: const Size(900, 900),
        );
        await tester.pumpAndSettle();
        await _signInCook(tester);
        await _openRunCard(tester, seeded.run.run.id);

        // Go offline and queue TWO checklist item updates.
        transport.operationalMutationInterceptor = (_) => const ApiException(
              statusCode: 0,
              error: ApiError(
                code: ApiErrorCodes.networkError,
                message: 'Wi-Fi dropped.',
              ),
            );

        await tester.tap(find.byKey(Key('item_check_button_${item1.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('item_check_button_${item2.id}')));
        await tester.pumpAndSettle();

        expect(find.text('Queued (2 pending sync)'), findsOneWidget);
        final queuedEntries = await offlineStore.readEntries();
        expect(queuedEntries, hasLength(2));
        final firstKey = queuedEntries[0]['idempotencyKey']! as String;

        // Reconnect: first mutation fails with permanent 409 Conflict, while
        // second mutation succeeds!
        transport.operationalMutationInterceptor = (key) {
          if (key == firstKey) {
            return const ApiException(
              statusCode: 409,
              error: ApiError(
                code: ApiErrorCodes.checklistRunLocked,
                message: 'Item 1 cannot be modified because run is locked.',
              ),
            );
          }
          return null;
        };

        // Trigger WebSocket drop + reconnect to initiate automatic drain.
        for (final socket in transport.activeRealtimeSockets) {
          socket.simulateDrop();
        }
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        // Item 2 synced cleanly while Item 1 is quarantined as a conflict.
        final serverRun = await transport.fetchChecklistRun(
          token: seeded.cookToken,
          runId: seeded.run.run.id,
        );
        expect(
          serverRun.items.firstWhere((i) => i.id == item2.id).state,
          ChecklistRunItemState.checked,
        );
        expect(
          serverRun.items.firstWhere((i) => i.id == item1.id).state,
          ChecklistRunItemState.pending,
        );

        expect(find.text('Sync Conflicts (1)'), findsOneWidget);

        // Open Sync Queue & Conflicts drawer and verify error details + glove
        // friendly targets.
        await tester.tap(find.byKey(const Key('offline_sync_status_button')));
        await tester.pumpAndSettle();

        final drawer = find.byKey(const Key('offline_sync_queue_drawer'));
        expect(drawer, findsOneWidget);
        expect(
          find.text('Item 1 cannot be modified because run is locked.'),
          findsOneWidget,
        );
        expectGloveFriendlyTargets(tester, drawer);

        // Clear conflict condition and tap Retry -> item 1 now syncs!
        transport.operationalMutationInterceptor = null;
        await tester.tap(find.byKey(Key('offline_retry_$firstKey')));
        await tester.pumpAndSettle();

        expect(
          find.text('All queued operational mutations are synced.'),
          findsOneWidget,
        );
        expect(await offlineStore.readEntries(), isEmpty);

        final updatedRun = await transport.fetchChecklistRun(
          token: seeded.cookToken,
          runId: seeded.run.run.id,
        );
        expect(
          updatedRun.items.firstWhere((i) => i.id == item1.id).state,
          ChecklistRunItemState.checked,
        );

        // Close drawer, enqueue a second permanent 422 conflict, and verify
        // Discard removes it cleanly.
        await tester.tap(
          find.byKey(const Key('offline_sync_drawer_close_button')),
        );
        await tester.pumpAndSettle();

        transport.operationalMutationInterceptor = (_) => const ApiException(
              statusCode: 0,
              error: ApiError(
                code: ApiErrorCodes.networkError,
                message: 'Offline again.',
              ),
            );
        await tester.tap(find.byKey(Key('item_uncheck_button_${item1.id}')));
        await tester.pumpAndSettle();

        final secondBatch = await offlineStore.readEntries();
        expect(secondBatch, hasLength(1));
        final discardKey = secondBatch.single['idempotencyKey']! as String;

        transport.operationalMutationInterceptor = (_) => const ApiException(
              statusCode: 422,
              error: ApiError(
                code: ApiErrorCodes.validationError,
                message: 'Permanent validation rejection.',
              ),
            );
        for (final socket in transport.activeRealtimeSockets) {
          socket.simulateDrop();
        }
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        expect(find.text('Sync Conflicts (1)'), findsOneWidget);
        await tester.tap(find.byKey(const Key('offline_sync_status_button')));
        await tester.pumpAndSettle();
        expect(find.text('Permanent validation rejection.'), findsOneWidget);

        await tester.tap(find.byKey(Key('offline_discard_$discardKey')));
        await tester.pumpAndSettle();

        expect(
          find.text('All queued operational mutations are synced.'),
          findsOneWidget,
        );
        expect(await offlineStore.readEntries(), isEmpty);
      },
    );

    testWidgets(
      'pauses Station mutations on 401 expired acting PIN and resumes after '
      'PIN re-verification in Sync Queue drawer',
      (tester) async {
        final transport = _createTransport();
        final admin = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'admin@bistro.local',
            password: 'admin-password',
          ),
        );
        final cook = await transport.createStaffMember(
          accessToken: admin.accessToken,
          request: const CreateStaffMemberRequest(
            displayName: 'Alex Cook',
            email: 'alex.cook@bistro.local',
            roles: <StaffRole>[StaffRole.cook],
            password: 'cook-password',
            pin: '1357',
          ),
        );
        final station = await transport.createStation(
          accessToken: admin.accessToken,
          request: const CreateStationRequest(
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          ),
        );
        final pairing = await transport.generateStationPairingCode(
          accessToken: admin.accessToken,
          stationId: station.id,
        );
        final template = await transport.createChecklistTemplate(
          accessToken: admin.accessToken,
          request: const CreateChecklistTemplateRequest(
            title: 'Station Opening',
            assignedRoles: <StaffRole>[StaffRole.cook],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Check prep cooler',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ),
        );
        final run = await transport.startAdHocChecklistRun(
          token: admin.accessToken,
          request: StartAdHocChecklistRunRequest(templateId: template.id),
        );
        final item = run.items.single;

        final offlineStore = InMemoryOfflineQueueStore();
        final harness = AppTestHarness(
          transport: transport,
          offlineQueueStore: offlineStore,
        );
        await harness.pumpApp(
          tester,
          viewportSize: const Size(1024, 900),
        );
        await tester.pumpAndSettle();

        // Pair the Station tablet.
        await tester.tap(find.byKey(const Key('open_station_pairing_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('station_pairing_code_field')),
          pairing.pairingCode,
        );
        await tester.tap(find.byKey(const Key('station_pair_submit_button')));
        await tester.pumpAndSettle();

        // Select Alex Cook and enter 4-digit PIN 1357.
        await tester.tap(find.byKey(Key('station_staff_avatar_${cook.id}')));
        await tester.pumpAndSettle();
        for (final digit in const <String>['1', '3', '5', '7']) {
          await tester.tap(find.byKey(Key('pin_key_$digit')));
          await tester.pump();
        }
        await tester.pumpAndSettle();

        // Open the Checklist Run and check the item while offline.
        await _openRunCard(tester, run.run.id);

        transport.operationalMutationInterceptor = (_) => const ApiException(
              statusCode: 0,
              error: ApiError(
                code: ApiErrorCodes.networkError,
                message: 'Cooler Wi-Fi blip.',
              ),
            );

        await tester.tap(find.byKey(Key('item_check_button_${item.id}')));
        await tester.pumpAndSettle();

        expect(find.text('Queued (1 pending sync)'), findsOneWidget);

        // Simulate acting PIN token expiring offline (401 on reconnect).
        var simulateExpiredPin = true;
        transport.operationalMutationInterceptor = (_) {
          if (simulateExpiredPin) {
            return const ApiException(
              statusCode: 401,
              error: ApiError(
                code: ApiErrorCodes.tokenExpired,
                message: 'Acting PIN session expired.',
              ),
            );
          }
          return null;
        };

        for (final socket in transport.activeRealtimeSockets) {
          socket.simulateDrop();
        }
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        // Queue pauses under "Needs PIN re-verification (1)".
        expect(find.text('Needs PIN re-verification (1)'), findsOneWidget);

        // Open drawer, tap "Re-enter PIN", enter 1357 -> resumes and syncs!
        await tester.tap(find.byKey(const Key('offline_sync_status_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(Key('offline_pin_group_${cook.id}')), findsOneWidget);
        simulateExpiredPin = false;

        await tester.tap(find.byKey(Key('offline_reverify_pin_${cook.id}')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('offline_pin_reverification_dialog')),
          findsOneWidget,
        );
        for (final digit in const <String>['1', '3', '5', '7']) {
          await tester.tap(find.byKey(Key('pin_key_$digit')));
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(
          find.text('All queued operational mutations are synced.'),
          findsOneWidget,
        );
        expect(await offlineStore.readEntries(), isEmpty);

        final syncedRun = await transport.fetchChecklistRun(
          token: admin.accessToken,
          runId: run.run.id,
        );
        expect(syncedRun.items.single.state, ChecklistRunItemState.checked);
      },
    );
  });
}
