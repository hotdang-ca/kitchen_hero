import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _readyStatus() => ReadinessStatus(
      status: HealthStatuses.ok,
      service: 'kitchen_hero_api',
      bistroName: 'The Restaurant',
      bistroTimezone: 'America/Winnipeg',
      timestampUtc: DateTime.utc(2026, 12, 18, 12),
      postgres: const DependencyHealth(healthy: true),
      objectStorage: const DependencyHealth(healthy: true),
    );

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
  email: 'manager@restaurant.test',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Alex Driver',
  email: 'driver@restaurant.test',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

Future<void> _signIn(
  WidgetTester tester, {
  required String email,
  required String password,
}) async {
  await tester.enterText(
    find.byKey(const Key('login_email_field')),
    email,
  );
  await tester.enterText(
    find.byKey(const Key('login_password_field')),
    password,
  );
  await tester.tap(find.byKey(const Key('login_submit_button')));
  await tester.pumpAndSettle();
}

void main() {
  group('Fleet & Condition Reports Seam 2 flows', () {
    testWidgets(
      'Admin performs Vehicle CRUD, sees blocked premature reactivation, '
      'and resolves unsafe Condition Report returning Vehicle to Parked',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _readyStatus(),
        )..registerStaffMember(_adminStaff, password: 'ChangeMe123!');
        final harness = AppTestHarness(
          transport: transport,
          mediaPicker: defaultSampleMediaPicker,
        );

        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        await _signIn(
          tester,
          email: 'admin@restaurant.local',
          password: 'ChangeMe123!',
        );

        // Open Fleet tab.
        final fleetTab = find.byKey(const Key('manager_admin_tab_fleet'));
        await tester.ensureVisible(fleetTab);
        await tester.pumpAndSettle();
        await tester.tap(fleetTab);
        await tester.pumpAndSettle();
        expect(find.text('Fleet & Condition Reports'), findsOneWidget);

        // Admin creates a Vehicle.
        await tester.tap(find.byKey(const Key('fleet_add_vehicle_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vehicle_name_field')),
          'Catering Sprinter #1',
        );
        await tester.enterText(
          find.byKey(const Key('vehicle_license_plate_field')),
          'KH-101',
        );
        await tester.enterText(
          find.byKey(const Key('vehicle_odometer_field')),
          '42100',
        );
        await tester.tap(find.byKey(const Key('vehicle_form_save_button')));
        await tester.pumpAndSettle();

        expect(find.text('Catering Sprinter #1'), findsOneWidget);
        expect(find.textContaining('KH-101'), findsOneWidget);
        expect(find.textContaining('42100 km'), findsOneWidget);
        expect(find.text('Parked'), findsWidgets);

        // Admin files an unsafe_do_not_use Condition Report with a photo.
        await tester.tap(
          find.byKey(const Key('fleet_report_vehicle_issue_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('condition_report_severity_unsafe_do_not_use')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('condition_report_description_field')),
          'Front right tire sidewall bulge.',
        );
        await tester.tap(
          find.byKey(const Key('condition_report_attach_photo_button')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Photo attached'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('condition_report_submit_button')),
        );
        await tester.pumpAndSettle();

        // Vehicle is now Out of Service and the report is listed.
        expect(find.text('Out of Service'), findsWidgets);
        expect(find.text('Front right tire sidewall bulge.'), findsOneWidget);

        // Attempting to edit Vehicle back to Parked is blocked with conflict.
        await tester.tap(find.byKey(const Key('fleet_edit_vehicle_veh-1')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vehicle_status_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Parked').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vehicle_form_save_button')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('unsafe_do_not_use'),
          findsWidgets,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Acknowledge then Resolve the final unsafe report with default-checked
        // "Return vehicle to Parked".
        final ackButton =
            find.byKey(const Key('condition_report_acknowledge_cr-1'));
        await tester.ensureVisible(ackButton);
        await tester.pumpAndSettle();
        await tester.tap(ackButton);
        await tester.pumpAndSettle();
        expect(find.text('Acknowledged'), findsWidgets);

        final resolveButton =
            find.byKey(const Key('condition_report_resolve_cr-1'));
        await tester.ensureVisible(resolveButton);
        await tester.pumpAndSettle();
        await tester.tap(resolveButton);
        await tester.pumpAndSettle();

        final returnCheckbox = tester.widget<CheckboxListTile>(
          find.byKey(const Key('condition_report_return_to_parked_checkbox')),
        );
        expect(returnCheckbox.value, isTrue);

        await tester.enterText(
          find.byKey(const Key('condition_report_resolution_note_field')),
          'Installed new tire and balanced wheel.',
        );
        await tester.tap(
          find.byKey(const Key('condition_report_resolve_confirm_button')),
        );
        await tester.pumpAndSettle();

        // Vehicle is back to Parked!
        expect(find.text('Parked'), findsWidgets);
        expect(
          find.textContaining('Installed new tire and balanced wheel.'),
          findsOneWidget,
        );

        // Admin can deactivate and reactivate the Vehicle.
        final deactivateBtn =
            find.byKey(const Key('fleet_deactivate_vehicle_veh-1'));
        await tester.ensureVisible(deactivateBtn);
        await tester.pumpAndSettle();
        await tester.tap(deactivateBtn);
        await tester.pumpAndSettle();
        expect(find.text('Catering Sprinter #1'), findsNothing);

        final showInactiveBtn =
            find.byKey(const Key('fleet_show_inactive_toggle'));
        await tester.ensureVisible(showInactiveBtn);
        await tester.pumpAndSettle();
        await tester.tap(showInactiveBtn);
        await tester.pumpAndSettle();
        expect(find.text('Catering Sprinter #1'), findsOneWidget);

        final reactivateBtn =
            find.byKey(const Key('fleet_reactivate_vehicle_veh-1'));
        await tester.ensureVisible(reactivateBtn);
        await tester.pumpAndSettle();
        await tester.tap(reactivateBtn);
        await tester.pumpAndSettle();
        expect(find.text('Catering Sprinter #1'), findsOneWidget);
      },
    );

    testWidgets(
      'Manager sees read-only Vehicles on Fleet tab and Driver files '
      'standalone Vehicle Condition Report from Driver workspace',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _readyStatus(),
        )
          ..registerStaffMember(_adminStaff, password: 'ChangeMe123!')
          ..registerStaffMember(_managerStaff, password: 'Password123!')
          ..registerStaffMember(_driverStaff, password: 'Password123!')
          ..seedVehicle(
            name: 'Catering Cargo #2',
            licensePlate: 'KH-202',
            currentOdometer: 18500,
          );

        final harness = AppTestHarness(
          transport: transport,
          mediaPicker: defaultSampleMediaPicker,
        );

        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        // Driver logs in and reports a Vehicle issue.
        await _signIn(
          tester,
          email: 'driver@restaurant.test',
          password: 'Password123!',
        );
        expect(find.text('Driver Workspace'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('driver_report_vehicle_issue_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('condition_report_severity_unsafe_do_not_use')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('condition_report_description_field')),
          'Side door latch broken.',
        );
        await tester.tap(
          find.byKey(const Key('condition_report_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Condition Report submitted'),
          findsOneWidget,
        );

        // Sign out Driver and sign in Manager.
        await tester.tap(find.text('Sign Out'));
        await tester.pumpAndSettle();

        await _signIn(
          tester,
          email: 'manager@restaurant.test',
          password: 'Password123!',
        );

        final fleetTab = find.byKey(const Key('manager_admin_tab_fleet'));
        await tester.ensureVisible(fleetTab);
        await tester.pumpAndSettle();
        await tester.tap(fleetTab);
        await tester.pumpAndSettle();

        // Manager sees the Vehicle read-only (no Add/Edit/Deactivate buttons).
        expect(find.text('Catering Cargo #2'), findsOneWidget);
        expect(find.text('Out of Service'), findsWidgets);
        expect(find.byKey(const Key('fleet_add_vehicle_button')), findsNothing);
        expect(
          find.byKey(const Key('fleet_edit_vehicle_veh-1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('fleet_deactivate_vehicle_veh-1')),
          findsNothing,
        );

        // Manager sees Driver's Condition Report and can resolve it.
        expect(find.text('Side door latch broken.'), findsOneWidget);
        final mgrResolveBtn =
            find.byKey(const Key('condition_report_resolve_cr-1'));
        await tester.ensureVisible(mgrResolveBtn);
        await tester.pumpAndSettle();
        await tester.tap(mgrResolveBtn);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('condition_report_resolution_note_field')),
          'Replaced latch assembly.',
        );
        await tester.tap(
          find.byKey(const Key('condition_report_resolve_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Parked'), findsWidgets);
      },
    );
  });
}
