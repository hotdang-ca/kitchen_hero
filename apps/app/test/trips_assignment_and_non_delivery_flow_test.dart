import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _readyStatus() => ReadinessStatus(
      status: HealthStatuses.ok,
      service: 'kitchen_hero_api',
      bistroName: 'The Restaurant',
      bistroTimezone: 'America/Winnipeg',
      timestampUtc: DateTime.utc(2026, 12, 23, 12),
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
  group('Trips assignment & Driver non-delivery Seam 2 flows', () {
    testWidgets(
      'Manager assigns, edits, and cancels a multi-order delivery Trip on '
      'the Trips tab',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _readyStatus(),
        )
          ..registerStaffMember(_adminStaff, password: 'ChangeMe123!')
          ..registerStaffMember(_managerStaff, password: 'Password123!')
          ..registerStaffMember(_driverStaff, password: 'Password123!');

        final adminSession = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'admin@restaurant.local',
            password: 'ChangeMe123!',
          ),
        );
        await transport.createVehicle(
          accessToken: adminSession.accessToken,
          request: const CreateVehicleRequest(
            name: 'Sprinter 1',
            licensePlate: 'KH-101',
            currentOdometer: 12000,
          ),
        );
        final menuItem = await transport.createMenuItem(
          accessToken: adminSession.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Bistro Sandwich Platter',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Sandwich Box',
                zone: PackZone.cold,
                prepHorizon: PackPrepHorizon.dayOf,
                quantityMode: PackQuantityMode.fixed,
                quantity: 1,
                unitLabel: 'box',
              ),
            ],
          ),
        );
        final order1 = await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Acme Corp',
            fulfillmentType: FulfillmentType.delivery,
            deliveryAddress: '100 King St',
            handoffAtUtc: DateTime.utc(2026, 12, 23, 17),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 5),
            ],
          ),
        );
        final order2 = await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Acme Annex',
            fulfillmentType: FulfillmentType.delivery,
            deliveryAddress: '100 King St',
            handoffAtUtc: DateTime.utc(2026, 12, 23, 17, 15),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 3),
            ],
          ),
        );

        final harness = AppTestHarness(transport: transport);
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        await _signIn(
          tester,
          email: 'manager@restaurant.test',
          password: 'Password123!',
        );

        // Open Trips tab.
        final tripsTab = find.byKey(const Key('manager_admin_tab_trips'));
        await tester.ensureVisible(tripsTab);
        await tester.pumpAndSettle();
        await tester.tap(tripsTab);
        await tester.pumpAndSettle();
        expect(find.text('Vehicle Trips'), findsOneWidget);

        // Create an assigned delivery Trip with 2 orders on Stop 1.
        await tester.tap(find.byKey(const Key('assign_delivery_trip_button')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(Key('trip_form_stop_0_order_${order1.order.id}')),
        );
        await tester.tap(
          find.byKey(Key('trip_form_stop_0_order_${order2.order.id}')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('trip_form_submit_button')));
        await tester.pumpAndSettle();

        expect(find.textContaining('Assigned Trip created'), findsOneWidget);
        expect(find.textContaining('Acme Corp'), findsOneWidget);
        expect(find.textContaining('Acme Annex'), findsOneWidget);

        // Edit the assigned Trip: update stop destination label.
        await tester.tap(find.byKey(const Key('edit_trip_button_trip-1')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('trip_form_stop_0_label')),
          'Acme HQ Dock B',
        );
        await tester.tap(find.byKey(const Key('trip_form_submit_button')));
        await tester.pumpAndSettle();

        expect(find.textContaining('Acme HQ Dock B'), findsOneWidget);

        // Cancel the assigned Trip.
        await tester.tap(find.byKey(const Key('cancel_trip_button_trip-1')));
        await tester.pumpAndSettle();

        expect(find.text('Cancelled'), findsOneWidget);
        expect(
          find.byKey(const Key('cancel_trip_button_trip-1')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Driver runs non-delivery Trip start-to-park with monotonic odometer, '
      'and handles pre-trip & post-trip unsafe_do_not_use lockouts',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _readyStatus(),
        )
          ..registerStaffMember(_adminStaff, password: 'ChangeMe123!')
          ..registerStaffMember(_driverStaff, password: 'Password123!');

        final adminSession = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'admin@restaurant.local',
            password: 'ChangeMe123!',
          ),
        );
        await transport.createVehicle(
          accessToken: adminSession.accessToken,
          request: const CreateVehicleRequest(
            name: 'Sprinter 1',
            licensePlate: 'KH-101',
            currentOdometer: 12000,
          ),
        );
        await transport.createVehicle(
          accessToken: adminSession.accessToken,
          request: const CreateVehicleRequest(
            name: 'Transit 2',
            licensePlate: 'KH-202',
            currentOdometer: 5000,
          ),
        );

        final harness = AppTestHarness(transport: transport);
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        await _signIn(
          tester,
          email: 'driver@restaurant.test',
          password: 'Password123!',
        );

        expect(find.text('Driver Workspace'), findsOneWidget);

        // 1. Pre-trip unsafe_do_not_use locks Vehicle 1 and blocks departure.
        await tester.tap(
          find.byKey(const Key('driver_start_non_delivery_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('non_delivery_purpose_note_field')),
          'Produce pickup — approved by Jordan',
        );
        await tester.tap(find.byKey(const Key('pre_trip_check_issue_chip')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('pre_trip_issue_severity_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unsafe — Do Not Use').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('pre_trip_issue_description_field')),
          'Brake warning light on',
        );
        await tester.tap(
          find.byKey(const Key('start_non_delivery_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('locked Out of Service'), findsOneWidget);
        expect(find.byKey(const Key('driver_active_trip_card')), findsNothing);

        // 2. Start non-delivery Trip on Transit 2 (only parked Vehicle left),
        // then park with post-trip unsafe_do_not_use (closes Trip + locks
        // Vehicle).
        await tester.tap(
          find.byKey(const Key('driver_start_non_delivery_button')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('non_delivery_purpose_note_field')),
          'Market supply run — approved by Jordan',
        );
        await tester.enterText(
          find.byKey(const Key('non_delivery_start_odometer_field')),
          '5010',
        );
        await tester.tap(
          find.byKey(const Key('start_non_delivery_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('driver_active_trip_card')),
          findsOneWidget,
        );
        expect(find.textContaining('Start Odometer: 5010 km'), findsOneWidget);

        // Park with higher odometer and post-trip unsafe issue.
        await tester.tap(find.byKey(const Key('driver_park_trip_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('park_trip_end_odometer_field')),
          '5045',
        );
        await tester.tap(find.byKey(const Key('post_trip_check_issue_chip')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('post_trip_issue_severity_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Unsafe — Do Not Use').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('post_trip_issue_description_field')),
          'Flat tire on return',
        );
        await tester.tap(find.byKey(const Key('park_trip_submit_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('driver_active_trip_card')), findsNothing);
        expect(
          find.textContaining('Trip parked at 5045 km'),
          findsOneWidget,
        );
        expect(
          find.textContaining('locked Out of Service'),
          findsOneWidget,
        );
      },
    );
  });
}
