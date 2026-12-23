import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: 'The Restaurant',
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 9, 18),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@restaurant.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _managerStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Jordan Manager',
  email: 'manager@restaurant.local',
  roles: <StaffRole>[StaffRole.manager],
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

Future<StationSummary> _seedActiveStation(
  InMemoryKitchenHeroTransport transport, {
  required String name,
  StationDefaultView defaultView = StationDefaultView.kitchen,
  int idleTimeoutSeconds = 60,
}) async {
  final adminSession = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'admin@restaurant.local',
      password: 'admin-password',
    ),
  );
  final station = await transport.createStation(
    accessToken: adminSession.accessToken,
    request: CreateStationRequest(
      name: name,
      defaultView: defaultView,
      idleTimeoutSeconds: idleTimeoutSeconds,
    ),
  );
  final code = await transport.generateStationPairingCode(
    accessToken: adminSession.accessToken,
    stationId: station.id,
  );
  final paired = await transport.pairStation(
    PairStationRequest(pairingCode: code.pairingCode),
  );
  return paired.station;
}

void main() {
  group(
    'Manager/Admin 10-Tab Workspace & Stations RBAC '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Admin navigates across Dashboard, Orders, Catalog, Checklists, '
        'Templates, Staff, Stations, Trips, Fleet, and History tabs on Web, '
        'Tablet, and Mobile, jumps from Dashboard quick links, and sees full '
        'Station management actions in the Stations tab',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final kitchenStation = await _seedActiveStation(
            transport,
            name: 'Main Kitchen',
          );

          final adminStorage = await _createLoggedInStorage(
            transport,
            email: 'admin@restaurant.local',
            password: 'admin-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: adminStorage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          expect(find.text('Manager/Admin Workspace'), findsOneWidget);
          expect(find.byType(TabBar), findsOneWidget);
          expect(
            find.byKey(const Key('manager_admin_tab_dashboard')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_orders')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_catalog')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_checklists')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_templates')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_staff')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_stations')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_trips')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_fleet')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('manager_admin_tab_history')),
            findsOneWidget,
          );

          // Starts on Dashboard tab (index 0).
          expect(find.text('Operations Dashboard'), findsOneWidget);

          // Verify Dashboard quick-jump callback navigates to Orders tab.
          await tester.tap(find.byKey(const Key('dashboard_jump_orders')));
          await tester.pumpAndSettle();
          expect(find.text('Catering Orders'), findsOneWidget);

          // Return to Dashboard and verify quick-jump to History tab.
          final dashboardTab =
              find.byKey(const Key('manager_admin_tab_dashboard'));
          await tester.ensureVisible(dashboardTab);
          await tester.pumpAndSettle();
          await tester.tap(dashboardTab);
          await tester.pumpAndSettle();
          expect(find.text('Operations Dashboard'), findsOneWidget);

          await tester.tap(find.byKey(const Key('dashboard_jump_history')));
          await tester.pumpAndSettle();
          expect(find.text('Operations History'), findsOneWidget);

          // Navigate to Orders tab directly.
          final ordersTab = find.byKey(const Key('manager_admin_tab_orders'));
          await tester.ensureVisible(ordersTab);
          await tester.pumpAndSettle();
          await tester.tap(ordersTab);
          await tester.pumpAndSettle();
          expect(find.text('Catering Orders'), findsOneWidget);

          // Navigate to Catalog tab.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_catalog')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Menu Items & Pack Rules'), findsOneWidget);

          // Navigate to Checklists tab.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_checklists')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Checklist Runs'), findsOneWidget);

          // Navigate to Templates tab.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_templates')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Checklist Templates'), findsOneWidget);

          // Navigate to Staff tab.
          await tester.tap(find.byKey(const Key('manager_admin_tab_staff')));
          await tester.pumpAndSettle();
          expect(find.text('Staff Members'), findsOneWidget);

          // Navigate to Stations tab and verify full Admin controls.
          await tester.tap(find.byKey(const Key('manager_admin_tab_stations')));
          await tester.pumpAndSettle();
          expect(find.text('Station Provisioning'), findsOneWidget);
          expect(find.byKey(const Key('station_name_field')), findsOneWidget);
          expect(
            find.byKey(const Key('create_station_button')),
            findsOneWidget,
          );
          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(
            find.byKey(Key('generate_pairing_code_${kitchenStation.id}')),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('revoke_station_${kitchenStation.id}')),
            findsOneWidget,
          );

          // Navigate to Trips tab.
          final tripsTab = find.byKey(const Key('manager_admin_tab_trips'));
          await tester.ensureVisible(tripsTab);
          await tester.pumpAndSettle();
          await tester.tap(tripsTab);
          await tester.pumpAndSettle();
          expect(find.text('Vehicle Trips'), findsOneWidget);

          // Navigate to Fleet tab.
          final fleetTab = find.byKey(const Key('manager_admin_tab_fleet'));
          await tester.ensureVisible(fleetTab);
          await tester.pumpAndSettle();
          await tester.tap(fleetTab);
          await tester.pumpAndSettle();
          expect(find.text('Fleet & Condition Reports'), findsOneWidget);

          // Navigate to History tab.
          final historyTab = find.byKey(const Key('manager_admin_tab_history'));
          await tester.ensureVisible(historyTab);
          await tester.pumpAndSettle();
          await tester.tap(historyTab);
          await tester.pumpAndSettle();
          expect(find.text('Operations History'), findsOneWidget);

          // Renders cleanly on Tablet (800x1024) and Mobile (390x844) without
          // layout overflow.
          await harness.pumpApp(tester, viewportSize: const Size(800, 1024));
          await tester.pumpAndSettle();
          expect(find.byType(TabBar), findsOneWidget);

          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();
          expect(find.byType(TabBar), findsOneWidget);
        },
      );

      testWidgets(
        'Manager navigates all ten Manager/Admin sub-tabs and sees a clean '
        'read-only Stations list with create, pairing-code, and revoke '
        'controls hidden',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final kitchenStation = await _seedActiveStation(
            transport,
            name: 'Main Kitchen',
          );
          final packagingStation = await _seedActiveStation(
            transport,
            name: 'Packaging Counter',
            defaultView: StationDefaultView.packaging,
            idleTimeoutSeconds: 90,
          );

          final managerStorage = await _createLoggedInStorage(
            transport,
            email: 'manager@restaurant.local',
            password: 'manager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          expect(find.text('Manager/Admin Workspace'), findsOneWidget);
          expect(find.text('Operations Dashboard'), findsOneWidget);

          // Navigate to Orders tab.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_orders')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Catering Orders'), findsOneWidget);

          // Navigate through Catalog, Checklists, Templates, and Staff tabs.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_catalog')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Menu Items & Pack Rules'), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('manager_admin_tab_checklists')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Checklist Runs'), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('manager_admin_tab_templates')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Checklist Templates'), findsOneWidget);

          await tester.tap(find.byKey(const Key('manager_admin_tab_staff')));
          await tester.pumpAndSettle();
          expect(find.text('Staff Members'), findsOneWidget);

          // Navigate to Stations tab -> Manager sees Stations list read-only.
          await tester.tap(find.byKey(const Key('manager_admin_tab_stations')));
          await tester.pumpAndSettle();

          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(find.text('Packaging Counter'), findsOneWidget);
          expect(find.textContaining('90s'), findsOneWidget);
          expect(
            find.byKey(const Key('refresh_stations_button')),
            findsOneWidget,
          );

          // Admin-only mutation controls are hidden for Manager.
          expect(find.byKey(const Key('station_name_field')), findsNothing);
          expect(
            find.byKey(const Key('station_idle_timeout_field')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('create_station_button')),
            findsNothing,
          );
          expect(
            find.byKey(Key('generate_pairing_code_${kitchenStation.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('revoke_station_${kitchenStation.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('generate_pairing_code_${packagingStation.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('revoke_station_${packagingStation.id}')),
            findsNothing,
          );

          // Refresh works cleanly for Manager without error.
          await tester.tap(find.byKey(const Key('refresh_stations_button')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('station_provisioning_error')),
            findsNothing,
          );
          expect(find.text('Main Kitchen'), findsOneWidget);

          // Navigate to Trips, Fleet, and History tabs as Manager.
          final tripsTab = find.byKey(const Key('manager_admin_tab_trips'));
          await tester.ensureVisible(tripsTab);
          await tester.pumpAndSettle();
          await tester.tap(tripsTab);
          await tester.pumpAndSettle();
          expect(find.text('Vehicle Trips'), findsOneWidget);

          final fleetTab = find.byKey(const Key('manager_admin_tab_fleet'));
          await tester.ensureVisible(fleetTab);
          await tester.pumpAndSettle();
          await tester.tap(fleetTab);
          await tester.pumpAndSettle();
          expect(find.text('Fleet & Condition Reports'), findsOneWidget);

          final historyTab = find.byKey(const Key('manager_admin_tab_history'));
          await tester.ensureVisible(historyTab);
          await tester.pumpAndSettle();
          await tester.tap(historyTab);
          await tester.pumpAndSettle();
          expect(find.text('Operations History'), findsOneWidget);
        },
      );
    },
  );
}
