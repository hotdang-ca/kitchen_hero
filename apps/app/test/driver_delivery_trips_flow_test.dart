import 'dart:typed_data';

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
  await tester.enterText(find.byKey(const Key('login_email_field')), email);
  await tester.enterText(
    find.byKey(const Key('login_password_field')),
    password,
  );
  await tester.tap(find.byKey(const Key('login_submit_button')));
  await tester.pumpAndSettle();
}

Future<CateringOrderDetail> _createAndPackOrder(
  InMemoryKitchenHeroTransport transport, {
  required String token,
  required String menuItemId,
  required String clientName,
  required String deliveryAddress,
  required int containerCount,
  int? hotContainers,
  int? coldContainers,
  int? dryContainers,
  List<String> dietaryTags = const <String>[],
}) async {
  final created = await transport.createCateringOrder(
    accessToken: token,
    request: CreateCateringOrderRequest(
      clientName: clientName,
      fulfillmentType: FulfillmentType.delivery,
      deliveryAddress: deliveryAddress,
      handoffAtUtc: DateTime.utc(2026, 12, 23, 17),
      dietaryTags: dietaryTags,
      lines: <CateringOrderLineInput>[
        CateringOrderLineInput(menuItemId: menuItemId, quantity: 2),
      ],
    ),
  );
  for (final item in created.packItems) {
    await transport.resolvePackItem(
      token: token,
      orderId: created.order.id,
      packItemId: item.id,
      request: const ResolvePackItemRequest(status: PackItemStatus.packed),
    );
  }
  return transport.markOrderPacked(
    token: token,
    orderId: created.order.id,
    request: MarkOrderPackedRequest(
      containerCount: containerCount,
      hotContainers: hotContainers,
      coldContainers: coldContainers,
      dryContainers: dryContainers,
    ),
  );
}

void main() {
  group('Driver Loaded Handoff & Multi-Stop Delivery Seam 2 flows', () {
    testWidgets(
      'Driver adjusts assigned Trip, logs mismatch Loaded Handoff Variance, '
      'completes 2-stop delivery out of order with delivery note & photo, '
      'and parks cleanly',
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
        final vehicle = await transport.createVehicle(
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

        final unreadyOrder = await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Delayed Corp',
            fulfillmentType: FulfillmentType.delivery,
            deliveryAddress: '99 Late Ln',
            handoffAtUtc: DateTime.utc(2026, 12, 23, 17),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 1),
            ],
          ),
        );
        final orderA = await _createAndPackOrder(
          transport,
          token: adminSession.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Corp',
          deliveryAddress: '100 King St',
          containerCount: 4,
          hotContainers: 2,
          coldContainers: 1,
          dryContainers: 1,
          dietaryTags: const <String>['Nut-Free'],
        );
        final orderB = await _createAndPackOrder(
          transport,
          token: adminSession.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Beta Tower',
          deliveryAddress: '200 Queen St',
          containerCount: 2,
        );

        // Manager pre-assigns a Trip with unreadyOrder + orderA.
        final assignedTrip = await transport.createAssignedTrip(
          accessToken: adminSession.accessToken,
          request: CreateAssignedTripRequest(
            vehicleId: vehicle.id,
            driverStaffId: _driverStaff.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Delayed Stop',
                address: '99 Late Ln',
                cateringOrderIds: <String>[unreadyOrder.order.id],
              ),
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '100 King St',
                cateringOrderIds: <String>[orderA.order.id],
              ),
            ],
          ),
        );

        final harness = AppTestHarness(
          transport: transport,
          mediaPicker: () async => MediaUploadRequest(
            contentType: MediaContentType.png,
            bytes: Uint8List.fromList(const <int>[
              0x89,
              0x50,
              0x4E,
              0x47,
              0x0D,
              0x0A,
              0x1A,
              0x0A,
              1,
              2,
              3,
            ]),
          ),
        );
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        await _signIn(
          tester,
          email: 'driver@restaurant.test',
          password: 'Password123!',
        );

        // Driver sees Assigned Trip and Ready Delivery Order (Beta Tower).
        expect(find.textContaining('My Assigned Trips'), findsOneWidget);
        expect(find.textContaining('Ready Delivery Orders'), findsOneWidget);
        expect(find.textContaining('Beta Tower'), findsWidgets);

        // Packed departure gate: Load & Depart is disabled while Delayed Corp
        // is still scheduled.
        expect(
          find.textContaining('Some orders are not packed yet'),
          findsOneWidget,
        );
        final loadDepartButtonBeforeDrop = tester.widget<FilledButton>(
          find.byKey(Key('driver_load_depart_trip_${assignedTrip.id}')),
        );
        expect(loadDepartButtonBeforeDrop.onPressed, isNull);

        // Adjust assigned Trip: drop Delayed Corp and add Beta Tower.
        await tester.tap(
          find.byKey(Key('driver_adjust_trip_${assignedTrip.id}')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(Key('adjust_drop_order_${unreadyOrder.order.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('adjust_add_order_${orderB.order.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('adjust_trip_save_button')));
        await tester.pumpAndSettle();

        // Open Load & Depart on the adjusted Trip.
        await tester.tap(
          find.byKey(Key('driver_load_depart_trip_${assignedTrip.id}')),
        );
        await tester.pumpAndSettle();

        // Expected container breakdown and dietary badge are visible.
        expect(find.textContaining('Hot 2'), findsOneWidget);
        expect(find.text('Nut-Free'), findsWidgets);

        // Entering 0 containers for orderA is rejected inline.
        await tester.enterText(
          find.byKey(Key('load_count_field_${orderA.order.id}')),
          '0',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('load_depart_submit_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('at least 1'), findsOneWidget);

        // Entering 3 (mismatch < 4) requires a Variance reason and defaults to
        // Shorted.
        await tester.enterText(
          find.byKey(Key('load_count_field_${orderA.order.id}')),
          '3',
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(Key('load_variance_reason_${orderA.order.id}')),
          '1 dry box left on packaging counter',
        );
        await tester.enterText(
          find.byKey(const Key('load_start_odometer_field')),
          '12015',
        );
        await tester.tap(find.byKey(const Key('load_depart_submit_button')));
        await tester.pumpAndSettle();

        // Active delivery Trip is now en_route with 2 stops.
        expect(
          find.byKey(const Key('driver_active_trip_card')),
          findsOneWidget,
        );
        final trips = await transport.listTrips(
          accessToken: adminSession.accessToken,
        );
        final activeTrip = trips.single;
        expect(activeTrip.stage, TripStage.enRoute);
        final stop1 = activeTrip.stops[0];
        final stop2 = activeTrip.stops[1];

        // Execute Stop 2 FIRST (out of order): Arrived -> Complete with note
        // and delivery photo.
        final stop2ArriveBtn =
            find.byKey(Key('stop_arrive_button_${stop2.id}'));
        await tester.ensureVisible(stop2ArriveBtn);
        await tester.tap(stop2ArriveBtn);
        await tester.pumpAndSettle();

        // Monotonic odometer gate: entering 12010 (< start 12015) is rejected
        // inline before submitting.
        await tester.enterText(
          find.byKey(const Key('stop_arrival_odometer_field')),
          '12010',
        );
        await tester.tap(find.byKey(const Key('stop_arrive_submit_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('cannot be less than'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('stop_arrival_odometer_field')),
          '12030',
        );
        await tester.tap(find.byKey(const Key('stop_arrive_submit_button')));
        await tester.pumpAndSettle();

        final stop2CompleteBtn =
            find.byKey(Key('stop_complete_button_${stop2.id}'));
        await tester.ensureVisible(stop2CompleteBtn);
        await tester.tap(stop2CompleteBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('stop_delivery_note_field')),
          'Left at front desk',
        );
        await tester.tap(find.byKey(const Key('stop_delivery_photo_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stop_complete_submit_button')));
        await tester.pumpAndSettle();

        // Now complete Stop 1: Arrived -> Complete -> auto-transitions to
        // Returning!
        final stop1ArriveBtn =
            find.byKey(Key('stop_arrive_button_${stop1.id}'));
        await tester.ensureVisible(stop1ArriveBtn);
        await tester.tap(stop1ArriveBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('stop_arrival_odometer_field')),
          '12045',
        );
        await tester.tap(find.byKey(const Key('stop_arrive_submit_button')));
        await tester.pumpAndSettle();

        final stop1CompleteBtn =
            find.byKey(Key('stop_complete_button_${stop1.id}'));
        await tester.ensureVisible(stop1CompleteBtn);
        await tester.tap(stop1CompleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('stop_complete_submit_button')));
        await tester.pumpAndSettle();

        // Trip is now Returning; Park Vehicle button is visible.
        final parkBtn = find.byKey(const Key('driver_park_trip_button'));
        expect(parkBtn, findsOneWidget);
        await tester.ensureVisible(parkBtn);
        await tester.tap(parkBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('park_trip_end_odometer_field')),
          '12060',
        );
        await tester.tap(find.byKey(const Key('park_trip_submit_button')));
        await tester.pumpAndSettle();

        // Trip parked cleanly and linked Handoff Variance persisted.
        final finalTrip = await transport.fetchTrip(
          accessToken: adminSession.accessToken,
          tripId: assignedTrip.id,
        );
        expect(finalTrip.stage, TripStage.parked);
        expect(finalTrip.endOdometer, 12060);
        expect(finalTrip.vehicleStatus, VehicleStatus.parked);

        final variances = await transport.listOrderVariances(
          accessToken: adminSession.accessToken,
          orderId: orderA.order.id,
        );
        expect(variances.length, 1);
        expect(variances.single.scope, VarianceScope.handoff);
        expect(variances.single.varianceType, VarianceType.shorted);
      },
    );

    testWidgets(
      'Driver self-starts a delivery Trip from Ready Delivery Orders with '
      'exact-match Loaded Handoff',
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
            currentOdometer: 15000,
          ),
        );
        final menuItem = await transport.createMenuItem(
          accessToken: adminSession.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Warm Pasta Tray',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Pasta Pan',
                zone: PackZone.hot,
                prepHorizon: PackPrepHorizon.dayOf,
                quantityMode: PackQuantityMode.fixed,
                quantity: 1,
                unitLabel: 'pan',
              ),
            ],
          ),
        );
        final readyOrder = await _createAndPackOrder(
          transport,
          token: adminSession.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Delta Studios',
          deliveryAddress: '500 Film Way',
          containerCount: 3,
        );

        final harness = AppTestHarness(transport: transport);
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        await _signIn(
          tester,
          email: 'driver@restaurant.test',
          password: 'Password123!',
        );

        await tester.tap(
          find.byKey(const Key('driver_start_delivery_trip_button')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(Key('self_start_select_order_${readyOrder.order.id}')),
        );
        await tester.pumpAndSettle();

        // Exact match is pre-filled (3 containers), odometer pre-filled
        // (15000).
        await tester.tap(find.byKey(const Key('load_depart_submit_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('driver_active_trip_card')),
          findsOneWidget,
        );
        expect(find.textContaining('Delta Studios'), findsWidgets);
      },
    );
  });
}
