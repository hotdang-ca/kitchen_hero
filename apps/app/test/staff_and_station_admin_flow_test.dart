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
    timestampUtc: DateTime.utc(2026, 12, 9, 14),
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

const StaffMemberProfile _managerStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Jordan Manager',
  email: 'manager@shellysbistro.local',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _inactiveCook = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Former Cook',
  roles: <StaffRole>[StaffRole.cook],
  isActive: false,
);

Future<InMemorySessionStorage> _signedInStorage(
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

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Staff Admin CRUD & Station Edit/Re-pair Flows '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Admin creates PIN-only and email+password Staff Members, handles '
        'duplicate email conflict, edits profile/Roles, resets PIN and '
        'password, hits self-deactivation guard, and deactivates/reactivates '
        'a Staff Member',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_inactiveCook, pin: '9999');

          final adminStorage = await _signedInStorage(
            transport,
            email: 'admin@shellysbistro.local',
            password: 'admin-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: adminStorage,
          );
          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Open Staff tab.
          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_staff')),
          );
          expect(find.text('Staff Members'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(Card),
              matching: find.text('Bistro Admin'),
            ),
            findsOneWidget,
          );
          expect(find.text('Former Cook'), findsOneWidget);
          expect(find.text('Deactivated'), findsOneWidget);

          // 1. Create PIN-only Cook with no email/password.
          await _tapVisible(
            tester,
            find.byKey(const Key('open_create_staff_button')),
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_display_name_field')),
            'Sam Cook',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_role_cook')),
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_pin_field')),
            '4829',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_submit_button')),
          );

          expect(find.text('Sam Cook'), findsOneWidget);
          expect(find.textContaining('PIN Set'), findsWidgets);

          // 2. Create email+password Driver.
          await _tapVisible(
            tester,
            find.byKey(const Key('open_create_staff_button')),
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_display_name_field')),
            'Maya Driver',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_role_driver')),
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_email_field')),
            'maya@shellysbistro.local',
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_password_field')),
            'driver-password-1',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_submit_button')),
          );

          expect(find.text('Maya Driver'), findsOneWidget);
          expect(find.text('maya@shellysbistro.local'), findsOneWidget);

          // 3. Duplicate case-insensitive email shows error inside dialog.
          await _tapVisible(
            tester,
            find.byKey(const Key('open_create_staff_button')),
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_display_name_field')),
            'Duplicate Maya',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_role_driver')),
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_email_field')),
            'MAYA@shellysbistro.local',
          );
          await tester.enterText(
            find.byKey(const Key('create_staff_password_field')),
            'another-password-1',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_submit_button')),
          );

          expect(
            find.byKey(const Key('create_staff_dialog_error')),
            findsOneWidget,
          );
          expect(find.textContaining('already exists'), findsOneWidget);
          await _tapVisible(
            tester,
            find.byKey(const Key('create_staff_cancel_button')),
          );

          // Resolve created staff IDs from transport for targeted card keys.
          final adminSession = await adminStorage.readSession();
          final allStaff = await transport.listStaffMembers(
            accessToken: adminSession!.accessToken,
          );
          final sam = allStaff.firstWhere((m) => m.displayName == 'Sam Cook');
          final maya =
              allStaff.firstWhere((m) => m.displayName == 'Maya Driver');

          // 4. Edit Sam Cook -> display name + add Packager Role.
          await _tapVisible(
            tester,
            find.byKey(Key('edit_staff_${sam.id}')),
          );
          await tester.enterText(
            find.byKey(const Key('edit_staff_display_name_field')),
            'Sam Lead Cook',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('edit_staff_role_packager')),
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('edit_staff_submit_button')),
          );

          expect(find.text('Sam Lead Cook'), findsOneWidget);
          expect(find.textContaining('Cook • Packager'), findsOneWidget);

          // 5. Set 4-digit PIN on Maya Driver matching Sam's PIN ('4829').
          await _tapVisible(
            tester,
            find.byKey(Key('reset_pin_staff_${maya.id}')),
          );
          await tester.enterText(
            find.byKey(const Key('reset_pin_field')),
            '4829',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('reset_pin_submit_button')),
          );
          expect(
            (await transport.listStaffMembers(
              accessToken: adminSession.accessToken,
            ))
                .firstWhere((m) => m.id == maya.id)
                .hasPin,
            isTrue,
          );

          // 6. Reset password on Maya Driver.
          await _tapVisible(
            tester,
            find.byKey(Key('reset_password_staff_${maya.id}')),
          );
          await tester.enterText(
            find.byKey(const Key('reset_password_field')),
            'new-driver-pass-2',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('reset_password_submit_button')),
          );
          final mayaRelogin = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'maya@shellysbistro.local',
              password: 'new-driver-pass-2',
            ),
          );
          expect(mayaRelogin.staffMember.id, maya.id);

          // 7. Self-deactivation surfaces conflict error cleanly.
          await _tapVisible(
            tester,
            find.byKey(Key('deactivate_staff_${_adminStaff.id}')),
          );
          expect(find.byKey(const Key('staff_admin_error')), findsOneWidget);
          expect(
            find.textContaining('cannot deactivate your own'),
            findsOneWidget,
          );

          // 8. Deactivate Sam Lead Cook, then reactivate.
          await _tapVisible(
            tester,
            find.byKey(Key('deactivate_staff_${sam.id}')),
          );
          expect(
            find.byKey(Key('reactivate_staff_${sam.id}')),
            findsOneWidget,
          );
          await _tapVisible(
            tester,
            find.byKey(Key('reactivate_staff_${sam.id}')),
          );
          expect(
            find.byKey(Key('deactivate_staff_${sam.id}')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'Admin edits an existing Station and generates a fresh pairing code '
        'for a revoked Station to re-pair a replacement tablet',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final adminStorage = await _signedInStorage(
            transport,
            email: 'admin@shellysbistro.local',
            password: 'admin-password',
          );
          final adminHarness = AppTestHarness(
            transport: transport,
            sessionStorage: adminStorage,
          );

          // Seed an active paired Station.
          final adminSession = await adminStorage.readSession();
          final station = await transport.createStation(
            accessToken: adminSession!.accessToken,
            request: const CreateStationRequest(
              name: 'Main Kitchen',
              defaultView: StationDefaultView.kitchen,
            ),
          );
          final initialCode = await transport.generateStationPairingCode(
            accessToken: adminSession.accessToken,
            stationId: station.id,
          );
          await transport.pairStation(
            PairStationRequest(pairingCode: initialCode.pairingCode),
          );

          await adminHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_stations')),
          );

          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);

          // Edit Station name, default view, and idle auto-clear timeout.
          await _tapVisible(
            tester,
            find.byKey(Key('edit_station_${station.id}')),
          );
          await tester.enterText(
            find.byKey(const Key('edit_station_name_field')),
            'Line 2 Packaging',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('edit_station_view_packaging_option')),
          );
          await tester.enterText(
            find.byKey(const Key('edit_station_idle_timeout_field')),
            '120',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('edit_station_submit_button')),
          );

          expect(find.text('Line 2 Packaging'), findsOneWidget);
          expect(
            find.textContaining('Default: Packaging View'),
            findsOneWidget,
          );
          expect(find.textContaining('120s'), findsOneWidget);

          // Revoke Station, then generate fresh re-pair code on the revoked
          // Station and pair a replacement tablet.
          await _tapVisible(
            tester,
            find.byKey(Key('revoke_station_${station.id}')),
          );
          expect(find.text('Revoked'), findsOneWidget);

          await _tapVisible(
            tester,
            find.byKey(Key('generate_pairing_code_${station.id}')),
          );
          final repairCode = tester
              .widget<SelectableText>(
                find.byKey(Key('pairing_code_value_${station.id}')),
              )
              .data!;

          final replacementTabletStorage = InMemorySessionStorage();
          final replacementHarness = AppTestHarness(
            transport: transport,
            sessionStorage: replacementTabletStorage,
          );
          await replacementHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          await _tapVisible(
            tester,
            find.byKey(const Key('open_station_pairing_button')),
          );
          await tester.enterText(
            find.byKey(const Key('station_pairing_code_field')),
            repairCode,
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('station_pair_submit_button')),
          );

          expect(find.text('Line 2 Packaging'), findsOneWidget);
          expect(find.textContaining('Packaging'), findsWidgets);
          expect(find.textContaining('120s'), findsOneWidget);

          // Admin refreshes Stations tab and sees the same Station Active.
          await adminHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_stations')),
          );
          expect(find.text('Line 2 Packaging'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);
        },
      );

      testWidgets(
        'Manager views Staff and Stations tabs in strict read-only mode with '
        'all Admin mutation controls hidden',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(
              _managerStaff,
              password: 'manager-password',
              pin: '1111',
            )
            ..registerStaffMember(_inactiveCook, pin: '2222');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final station = await transport.createStation(
            accessToken: adminSession.accessToken,
            request: const CreateStationRequest(
              name: 'Main Kitchen',
              defaultView: StationDefaultView.kitchen,
            ),
          );

          final managerStorage = await _signedInStorage(
            transport,
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );
          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Staff tab: read-only visibility of all Staff Members.
          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_staff')),
          );
          expect(find.text('Staff Members'), findsOneWidget);
          expect(find.text('Read-only'), findsOneWidget);
          expect(find.text('Bistro Admin'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(Card),
              matching: find.text('Jordan Manager'),
            ),
            findsOneWidget,
          );
          expect(find.text('Former Cook'), findsOneWidget);

          expect(
            find.byKey(const Key('open_create_staff_button')),
            findsNothing,
          );
          expect(
            find.byKey(Key('edit_staff_${_adminStaff.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('reset_pin_staff_${_managerStaff.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('reset_password_staff_${_managerStaff.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('deactivate_staff_${_managerStaff.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('reactivate_staff_${_inactiveCook.id}')),
            findsNothing,
          );

          // Stations tab: read-only visibility with Edit hidden too.
          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_stations')),
          );
          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(find.text('Read-only'), findsOneWidget);
          expect(find.byKey(Key('edit_station_${station.id}')), findsNothing);
          expect(find.byKey(const Key('create_station_button')), findsNothing);
          expect(
            find.byKey(Key('generate_pairing_code_${station.id}')),
            findsNothing,
          );
        },
      );
    },
  );
}
