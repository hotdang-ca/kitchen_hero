import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: "Shelly's Indigenous Bistro",
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 17, 14),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@shellysbistro.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _cookAndPackagerStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Sam Cook',
  email: 'sam@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
  isActive: true,
);

const StaffMemberProfile _alexPackager = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Alex Packager',
  email: 'alex@shellysbistro.local',
  roles: <StaffRole>[StaffRole.packager],
  isActive: true,
);

Future<InMemorySessionStorage> _createLoggedInStorage(
  InMemoryKitchenHeroTransport transport, {
  required String email,
  required String password,
}) async {
  final session = await transport.loginIndividual(
    IndividualLoginRequest(email: email, password: password),
  );
  final storage = InMemorySessionStorage();
  await storage.writeSession(session);
  return storage;
}

Future<InMemorySessionStorage> _createPairedStationStorage(
  InMemoryKitchenHeroTransport transport, {
  required String name,
  required StationDefaultView defaultView,
}) async {
  final adminSession = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'admin@shellysbistro.local',
      password: 'admin-password',
    ),
  );
  final station = await transport.createStation(
    accessToken: adminSession.accessToken,
    request: CreateStationRequest(name: name, defaultView: defaultView),
  );
  final code = await transport.generateStationPairingCode(
    accessToken: adminSession.accessToken,
    stationId: station.id,
  );
  final stationSession = await transport.pairStation(
    PairStationRequest(pairingCode: code.pairingCode),
  );
  final storage = InMemorySessionStorage();
  await storage.writeStationSession(stationSession);
  return storage;
}

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(Key('pin_key_$digit')));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Kitchen & Packaging 2-Tab Workspaces (Individual & Station) '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'individual Kitchen and Packaging sections display two navigable '
        'sub-tabs with Checklists default on Kitchen and Packaging default '
        'on Packaging',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(
              _cookAndPackagerStaff,
              password: 'sam-password',
            );

          final storage = await _createLoggedInStorage(
            transport,
            email: 'sam@shellysbistro.local',
            password: 'sam-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
          await tester.pumpAndSettle();

          // Kitchen section: Checklists (default) + Catering Queue.
          expect(find.text('Kitchen Workspace'), findsOneWidget);
          expect(
            find.byKey(const Key('kitchen_tab_checklists')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('kitchen_tab_catering_queue')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('kitchen_checklists_board')),
            findsOneWidget,
          );

          // Switch to Catering Queue tab.
          await tester.tap(
            find.byKey(const Key('kitchen_tab_catering_queue')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('kitchen_catering_queue_view')),
            findsOneWidget,
          );
          expect(find.text('Catering Production Queue'), findsOneWidget);

          // Switch to Packaging section -> Packaging (default) + Checklists.
          await tester.tap(find.text('Packaging'));
          await tester.pumpAndSettle();

          expect(find.text('Packaging Workspace'), findsOneWidget);
          expect(
            find.byKey(const Key('packaging_tab_packaging')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('packaging_tab_checklists')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('packaging_board_view')),
            findsOneWidget,
          );
          expect(find.text('Packaging Board'), findsOneWidget);

          // Switch to Checklists tab inside Packaging.
          await tester.tap(
            find.byKey(const Key('packaging_tab_checklists')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey<String>('packaging_checklists_board')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'paired Kitchen Station displays Checklists and Catering Queue '
        'sub-tabs in neutral and acting modes and prompts avatar + 4-digit '
        'PIN across both sub-tabs',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_cookAndPackagerStaff, pin: '4829');

          final stationStorage = await _createPairedStationStorage(
            transport,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: stationStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // Neutral mode shows Checklists (default) and Catering Queue tabs.
          final checklistsTab =
              find.byKey(const Key('station_kitchen_tab_checklists'));
          final cateringQueueTab =
              find.byKey(const Key('station_kitchen_tab_catering_queue'));
          expect(checklistsTab, findsOneWidget);
          expect(cateringQueueTab, findsOneWidget);
          expect(
            tester.getSize(cateringQueueTab).height,
            greaterThanOrEqualTo(56),
          );
          expect(
            find.text("Today's Checklist Runs (Read-Only Preview)"),
            findsOneWidget,
          );

          // Switch to Catering Queue in neutral mode -> read-only preview.
          await tester.ensureVisible(cateringQueueTab);
          await tester.tap(cateringQueueTab);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('kitchen_catering_queue_view')),
            findsOneWidget,
          );
          expect(find.text('Catering Production Queue'), findsOneWidget);

          // Tapping the neutral-mode action prompts for avatar + 4-digit PIN.
          final pinPromptBtn = find.byKey(
            const Key('kitchen_catering_queue_pin_prompt_button'),
          );
          expect(pinPromptBtn, findsOneWidget);
          expect(tester.getSize(pinPromptBtn).height, greaterThanOrEqualTo(56));
          await tester.ensureVisible(pinPromptBtn);
          await tester.tap(pinPromptBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('station_pin_prompt_dialog')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(
              Key('station_prompt_avatar_${_cookAndPackagerStaff.id}'),
            ),
          );
          await tester.pumpAndSettle();

          await _enterPin(tester, '4829');

          // Now in acting mode on Catering Queue tab, can switch to Checklists.
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);
          expect(
            find.byKey(const Key('kitchen_catering_queue_view')),
            findsOneWidget,
          );

          await tester.tap(checklistsTab);
          await tester.pumpAndSettle();
          expect(find.text('Kitchen Station Workspace'), findsOneWidget);

          // Done / Switch returns cleanly to neutral mode.
          await tester.tap(
            find.byKey(const Key('station_done_switch_button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Sam Cook'), findsNothing);
          expect(
            find.byKey(Key('station_staff_avatar_${_cookAndPackagerStaff.id}')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'paired Packaging Station defaults to Packaging tab, switches to '
        'Checklists, and prompts avatar + 4-digit PIN across both sub-tabs',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_alexPackager, pin: '2468');

          final stationStorage = await _createPairedStationStorage(
            transport,
            name: 'Packaging Counter',
            defaultView: StationDefaultView.packaging,
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: stationStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // Neutral mode defaults to Packaging tab.
          final packagingTab =
              find.byKey(const Key('station_packaging_tab_packaging'));
          final checklistsTab =
              find.byKey(const Key('station_packaging_tab_checklists'));
          expect(packagingTab, findsOneWidget);
          expect(checklistsTab, findsOneWidget);
          expect(
            tester.getSize(packagingTab).height,
            greaterThanOrEqualTo(56),
          );
          expect(
            find.byKey(const Key('packaging_board_view')),
            findsOneWidget,
          );
          expect(find.text('Packaging Board'), findsOneWidget);

          // Switching to Checklists in neutral mode shows read-only preview.
          await tester.ensureVisible(checklistsTab);
          await tester.tap(checklistsTab);
          await tester.pumpAndSettle();
          expect(
            find.text("Today's Checklist Runs (Read-Only Preview)"),
            findsOneWidget,
          );

          // Switch back to Packaging and trigger PIN prompt.
          await tester.ensureVisible(packagingTab);
          await tester.tap(packagingTab);
          await tester.pumpAndSettle();

          final pinPromptBtn = find.byKey(
            const Key('packaging_board_pin_prompt_button'),
          );
          expect(pinPromptBtn, findsOneWidget);
          expect(tester.getSize(pinPromptBtn).height, greaterThanOrEqualTo(56));
          await tester.ensureVisible(pinPromptBtn);
          await tester.tap(pinPromptBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('station_pin_prompt_dialog')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(Key('station_prompt_avatar_${_alexPackager.id}')),
          );
          await tester.pumpAndSettle();

          await _enterPin(tester, '2468');

          // Acting mode preserves Packaging tab as active and allows switching
          // to Checklists.
          expect(find.text('Acting as: Alex Packager'), findsOneWidget);
          expect(
            find.byKey(const Key('packaging_board_view')),
            findsOneWidget,
          );

          await tester.tap(checklistsTab);
          await tester.pumpAndSettle();
          expect(find.text('Packaging Station Workspace'), findsOneWidget);
        },
      );
    },
  );
}
