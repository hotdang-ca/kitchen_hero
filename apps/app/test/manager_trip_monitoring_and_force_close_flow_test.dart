import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _readyStatus() => ReadinessStatus(
      status: HealthStatuses.ok,
      service: 'kitchen_hero_api',
      bistroName: 'The Restaurant',
      bistroTimezone: 'America/Winnipeg',
      timestampUtc: DateTime.utc(2026, 12, 23, 14),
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

Future<CateringOrderDetail> _createAndPackDeliveryOrder(
  InMemoryKitchenHeroTransport transport, {
  required String accessToken,
  required String menuItemId,
  required String clientName,
  required String deliveryAddress,
  int containers = 3,
}) async {
  var detail = await transport.createCateringOrder(
    accessToken: accessToken,
    request: CreateCateringOrderRequest(
      clientName: clientName,
      fulfillmentType: FulfillmentType.delivery,
      deliveryAddress: deliveryAddress,
      handoffAtUtc: DateTime.utc(2026, 12, 23, 17),
      lines: <CateringOrderLineInput>[
        CateringOrderLineInput(menuItemId: menuItemId, quantity: 4),
      ],
    ),
  );
  for (final item in detail.packItems) {
    detail = await transport.resolvePackItem(
      token: accessToken,
      orderId: detail.order.id,
      packItemId: item.id,
      request: const ResolvePackItemRequest(status: PackItemStatus.packed),
    );
  }
  return transport.markOrderPacked(
    token: accessToken,
    orderId: detail.order.id,
    request: MarkOrderPackedRequest(containerCount: containers),
  );
}

void main() {
  group('Manager Trip Monitoring & Force-Close Reconciliation Seam 2', () {
    testWidgets(
      'Manager filters live WebSocket Trips and force-closes an en_route '
      'delivery Trip with per-stop Mark Delivered and Return to Packed '
      'dispositions',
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
        final driverSession = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'driver@restaurant.test',
            password: 'Password123!',
          ),
        );

        final vehicle1 = await transport.createVehicle(
          accessToken: adminSession.accessToken,
          request: const CreateVehicleRequest(
            name: 'Sprinter 1',
            licensePlate: 'KH-101',
            currentOdometer: 12000,
          ),
        );
        final vehicle2 = await transport.createVehicle(
          accessToken: adminSession.accessToken,
          request: const CreateVehicleRequest(
            name: 'Transit 2',
            licensePlate: 'KH-202',
            currentOdometer: 5000,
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
        final order1 = await _createAndPackDeliveryOrder(
          transport,
          accessToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Corp',
          deliveryAddress: '100 King St',
          containers: 4,
        );
        final order2 = await _createAndPackDeliveryOrder(
          transport,
          accessToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Beta Labs',
          deliveryAddress: '200 Queen St',
        );
        final order3 = await _createAndPackDeliveryOrder(
          transport,
          accessToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Gamma Co',
          deliveryAddress: '300 Bay St',
          containers: 2,
        );

        // Pre-create one assigned Trip on Vehicle 2.
        final assignedTrip = await transport.createAssignedTrip(
          accessToken: adminSession.accessToken,
          request: CreateAssignedTripRequest(
            vehicleId: vehicle2.id,
            driverStaffId: _driverStaff.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Gamma Tower',
                address: '300 Bay St',
                cateringOrderIds: <String>[order3.order.id],
              ),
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

        expect(
          find.byKey(Key('manager_trip_card_${assignedTrip.id}')),
          findsOneWidget,
        );
        expect(find.text('Assigned (1)'), findsOneWidget);
        expect(find.text('Active (0)'), findsOneWidget);

        // Driver starts a 2-stop delivery Trip live in the background;
        // WebSocket event refreshes Manager Trips tab automatically.
        final activeTrip = await transport.startDeliveryTrip(
          accessToken: driverSession.accessToken,
          request: StartDeliveryTripRequest(
            vehicleId: vehicle1.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '100 King St',
                cateringOrderIds: <String>[order1.order.id],
              ),
              TripStopInput(
                destinationLabel: 'Beta Office',
                address: '200 Queen St',
                cateringOrderIds: <String>[order2.order.id],
              ),
            ],
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: order1.order.id,
                actualContainerCount: 4,
              ),
              DriverOrderLoadInput(
                cateringOrderId: order2.order.id,
                actualContainerCount: 3,
              ),
            ],
            startOdometer: 12050,
            conditionCheck: const TripConditionCheckInput.passed(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Active (1)'), findsOneWidget);
        expect(
          find.byKey(Key('manager_trip_card_${activeTrip.id}')),
          findsOneWidget,
        );
        expect(find.textContaining('Stops: 0/2 completed'), findsOneWidget);

        // Filter to Active Trips only.
        await tester.tap(find.byKey(const Key('trips_filter_active')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(Key('manager_trip_card_${activeTrip.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(Key('manager_trip_card_${assignedTrip.id}')),
          findsNothing,
        );

        // Open Force-Close dialog on the active Trip.
        await tester.tap(
          find.byKey(Key('force_close_trip_button_${activeTrip.id}')),
        );
        await tester.pumpAndSettle();

        // Empty audit note is blocked with inline validation error.
        await tester.tap(find.byKey(const Key('force_close_submit_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('force_close_error_banner')),
          findsOneWidget,
        );

        // Enter required audit note and closing odometer.
        await tester.enterText(
          find.byKey(const Key('force_close_note_field')),
          'Driver forgot to park; Stop 1 delivered, Stop 2 returned.',
        );
        await tester.enterText(
          find.byKey(const Key('force_close_odometer_field')),
          '12095',
        );

        // Use bulk default (Mark Delivered), then override Stop 2 back to
        // Return to Packed.
        await tester.tap(
          find.byKey(const Key('force_close_bulk_mark_delivered')),
        );
        await tester.pumpAndSettle();

        final stop2Id = activeTrip.stops[1].id;
        final stop2ReturnChip =
            find.byKey(Key('force_close_stop_${stop2Id}_return_to_packed'));
        await tester.ensureVisible(stop2ReturnChip);
        await tester.pumpAndSettle();
        await tester.tap(stop2ReturnChip);
        await tester.pumpAndSettle();

        // Submit Force-Close.
        await tester.tap(find.byKey(const Key('force_close_submit_button')));
        await tester.pumpAndSettle();

        expect(find.textContaining('Trip force-closed'), findsOneWidget);
        expect(find.text('Active (0)'), findsOneWidget);
        expect(find.text('Completed (1)'), findsOneWidget);

        // Switch to Completed filter to inspect the Force-Closed Trip card.
        await tester.tap(find.byKey(const Key('trips_filter_completed')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(Key('manager_trip_card_${activeTrip.id}')),
          findsOneWidget,
        );
        expect(find.text('Force-Closed'), findsOneWidget);
        expect(
          find.textContaining(
            'Driver forgot to park; Stop 1 delivered, Stop 2 returned.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Acme Corp [Delivered]'), findsOneWidget);
        expect(find.textContaining('Beta Labs [Packed]'), findsOneWidget);
        expect(find.textContaining('End 12095 km'), findsOneWidget);

        // Verify Beta Labs order is back in ready delivery orders.
        final readyOrders = await transport.listReadyDeliveryOrders(
          accessToken: driverSession.accessToken,
        );
        expect(
          readyOrders.map((o) => o.cateringOrderId),
          contains(order2.order.id),
        );
      },
    );
  });
}
