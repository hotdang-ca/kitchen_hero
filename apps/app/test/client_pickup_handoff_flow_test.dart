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
    timestampUtc: DateTime.utc(2026, 12, 18, 14),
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
  displayName: 'Morgan Manager',
  email: 'morgan@restaurant.local',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _packagerStaff = StaffMemberProfile(
  id: '44444444-4444-4444-8444-444444444444',
  displayName: 'Jordan Packager',
  email: 'jordan@restaurant.local',
  roles: <StaffRole>[StaffRole.packager],
  isActive: true,
);

Future<InMemorySessionStorage> _loginStorage(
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

Future<InMemorySessionStorage> _pairedPackagingStationStorage(
  InMemoryKitchenHeroTransport transport, {
  required String adminToken,
}) async {
  final station = await transport.createStation(
    accessToken: adminToken,
    request: const CreateStationRequest(
      name: 'Packaging Counter 1',
      defaultView: StationDefaultView.packaging,
    ),
  );
  final code = await transport.generateStationPairingCode(
    accessToken: adminToken,
    stationId: station.id,
  );
  final session = await transport.pairStation(
    PairStationRequest(pairingCode: code.pairingCode),
  );
  final storage = InMemorySessionStorage();
  await storage.writeStationSession(session);
  return storage;
}

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(Key('pin_key_$digit')));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<CateringOrderDetail> _createAndPackOrder(
  InMemoryKitchenHeroTransport transport, {
  required String adminToken,
  required String menuItemId,
  required FulfillmentType fulfillmentType,
  required String clientName,
  int containerCount = 3,
}) async {
  final created = await transport.createCateringOrder(
    accessToken: adminToken,
    request: CreateCateringOrderRequest(
      clientName: clientName,
      fulfillmentType: fulfillmentType,
      deliveryAddress:
          fulfillmentType == FulfillmentType.delivery ? '100 Main St' : null,
      handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
      lines: <CateringOrderLineInput>[
        CateringOrderLineInput(menuItemId: menuItemId, quantity: 10),
      ],
    ),
  );
  for (final item in created.packItems) {
    await transport.resolvePackItem(
      token: adminToken,
      orderId: created.order.id,
      packItemId: item.id,
      request: const ResolvePackItemRequest(status: PackItemStatus.packed),
    );
  }
  return transport.markOrderPacked(
    token: adminToken,
    orderId: created.order.id,
    request: MarkOrderPackedRequest(containerCount: containerCount),
  );
}

void main() {
  group(
    'Client Picked Up Handoff & Unified Variances UI '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Packaging Board (Station + PIN) requires PIN before Mark Picked Up '
        'on packed pickup orders and records Handoff with recipient & note',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..fakeNowUtc = DateTime.utc(2026, 12, 18, 14)
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(
              _packagerStaff,
              password: 'packager-password',
              pin: '4321',
            );

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          final menuItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Bannock Box',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Bannock Tray',
                  zone: PackZone.hot,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'tray',
                ),
              ],
            ),
          );

          final pickupOrder = await _createAndPackOrder(
            transport,
            adminToken: adminSession.accessToken,
            menuItemId: menuItem.id,
            fulfillmentType: FulfillmentType.pickup,
            clientName: 'Prairie Clinic',
          );
          final deliveryOrder = await _createAndPackOrder(
            transport,
            adminToken: adminSession.accessToken,
            menuItemId: menuItem.id,
            fulfillmentType: FulfillmentType.delivery,
            clientName: 'Riverfront Offices',
          );

          final stationStorage = await _pairedPackagingStationStorage(
            transport,
            adminToken: adminSession.accessToken,
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: stationStorage,
          );
          await harness.pumpApp(tester, viewportSize: const Size(1100, 900));
          await tester.pumpAndSettle();

          // Switch to Packaging tab on Station shell if needed.
          final packagingBoard = find.byKey(const Key('packaging_board_view'));
          expect(packagingBoard, findsOneWidget);

          // Mark Picked Up button appears on packed pickup order, NOT delivery.
          final pickupButton = find.byKey(
            Key('packaging_mark_picked_up_${pickupOrder.order.id}'),
          );
          expect(pickupButton, findsOneWidget);
          expect(
            find.byKey(
              Key('packaging_mark_picked_up_${deliveryOrder.order.id}'),
            ),
            findsNothing,
          );

          // Tapping Mark Picked Up while unattributed prompts PIN verification.
          await tester.ensureVisible(pickupButton);
          await tester.tap(pickupButton);
          await tester.pumpAndSettle();

          final packagerAvatar =
              find.byKey(Key('station_prompt_avatar_${_packagerStaff.id}'));
          expect(packagerAvatar, findsOneWidget);
          await tester.tap(packagerAvatar);
          await tester.pumpAndSettle();
          await _enterPin(tester, '4321');

          expect(find.text('Acting as: Jordan Packager'), findsOneWidget);
          expectGloveFriendlyTargets(
            tester,
            find.byKey(const Key('packaging_board_view')),
          );

          // Now tap Mark Picked Up and submit recipient + note.
          await tester.ensureVisible(pickupButton);
          await tester.tap(pickupButton);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('client_pickup_dialog')), findsOneWidget);
          await tester.enterText(
            find.byKey(const Key('client_pickup_recipient_field')),
            'Alex Rivera',
          );
          await tester.enterText(
            find.byKey(const Key('client_pickup_note_field')),
            'Collected at side counter',
          );
          await tester.tap(
            find.byKey(const Key('client_pickup_confirm_button')),
          );
          await tester.pumpAndSettle();

          // Order is now picked_up and removed from active Packaging Board.
          expect(
            find.byKey(Key('packaging_order_${pickupOrder.order.id}')),
            findsNothing,
          );

          final refreshed = await transport.fetchCateringOrder(
            token: adminSession.accessToken,
            orderId: pickupOrder.order.id,
          );
          expect(refreshed.order.status, CateringOrderStatus.pickedUp);
          expect(refreshed.handoffs, hasLength(1));
          expect(refreshed.handoffs.single.recipientName, 'Alex Rivera');
          expect(refreshed.handoffs.single.note, 'Collected at side counter');
          expect(refreshed.handoffs.single.staffMemberId, _packagerStaff.id);
        },
      );

      testWidgets(
        'Manager Orders tab confirms Client Picked Up, hides edit/cancel on '
        'picked_up orders, and displays both Pack Item & Handoff Variances '
        'plus Handoff details',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..fakeNowUtc = DateTime.utc(2026, 12, 18, 14)
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          final menuItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Soup & Salad',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Serving Ladle',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'ladle',
                ),
              ],
            ),
          );

          // Create pickup order with a Pack Item variance and pack it.
          final pickupOrder = await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'North End Community Centre',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 10),
              ],
            ),
          );
          await transport.resolvePackItem(
            token: adminSession.accessToken,
            orderId: pickupOrder.order.id,
            packItemId: pickupOrder.packItems.single.id,
            request: const ResolvePackItemRequest(
              status: PackItemStatus.shorted,
              reason: 'Only 1 ladle available',
            ),
          );
          await transport.markOrderPacked(
            token: adminSession.accessToken,
            orderId: pickupOrder.order.id,
            request: const MarkOrderPackedRequest(containerCount: 4),
          );

          // Seed a Handoff + Handoff Variance on a separate delivery order.
          final deliveryOrder = await _createAndPackOrder(
            transport,
            adminToken: adminSession.accessToken,
            menuItemId: menuItem.id,
            fulfillmentType: FulfillmentType.delivery,
            clientName: 'Downtown Law',
            containerCount: 4,
          );
          final driverHandoff = Handoff(
            id: 'handoff-driver-1',
            cateringOrderId: deliveryOrder.order.id,
            tripId: 'trip-1',
            handoffType: HandoffType.driverLoad,
            expectedContainerCount: 4,
            actualContainerCount: 3,
            note: 'Cold bin missing at load',
            staffMemberId: _adminStaff.id,
            staffMemberName: 'Sam Driver',
            occurredAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
          );
          final handoffVariance = CateringVariance(
            id: 'var-handoff-1',
            cateringOrderId: deliveryOrder.order.id,
            handoffId: driverHandoff.id,
            varianceType: VarianceType.shorted,
            reason: 'Only 3 of 4 containers on counter',
            staffMemberId: _adminStaff.id,
            staffMemberName: 'Sam Driver',
            status: VarianceStatus.open,
            createdAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
            updatedAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
          );
          transport.seedOrderHandoff(
            orderId: deliveryOrder.order.id,
            handoff: driverHandoff,
            handoffVariance: handoffVariance,
            nextStatus: CateringOrderStatus.loaded,
          );

          final managerStorage = await _loginStorage(
            transport,
            email: 'morgan@restaurant.local',
            password: 'manager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );
          await harness.pumpApp(tester, viewportSize: const Size(1280, 900));
          await tester.pumpAndSettle();

          // Navigate to Manager Orders tab.
          await tester.tap(find.text('Orders').first);
          await tester.pumpAndSettle();

          // Open pickup order detail and confirm Mark Picked Up.
          await tester.tap(
            find.byKey(Key('catering_order_card_${pickupOrder.order.id}')),
          );
          await tester.pumpAndSettle();

          final markPickedUpButton =
              find.byKey(const Key('order_detail_mark_picked_up_button'));
          expect(markPickedUpButton, findsOneWidget);
          await tester.tap(markPickedUpButton);
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('client_pickup_recipient_field')),
            'Jamie Chen',
          );
          await tester.tap(
            find.byKey(const Key('client_pickup_confirm_button')),
          );
          await tester.pumpAndSettle();

          // Status is now Picked Up; Edit & Cancel are hidden; Handoff shown.
          expect(find.text('Picked Up'), findsWidgets);
          expect(
            find.byKey(const Key('order_detail_edit_button')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('order_detail_cancel_button')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('order_detail_handoffs_heading')),
            findsOneWidget,
          );
          expect(find.textContaining('Jamie Chen'), findsOneWidget);
          expect(find.text('Pack Item'), findsWidgets);

          // Close dialog and open delivery order with Handoff Variance.
          await tester.tap(find.byKey(const Key('order_detail_close_button')));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(Key('catering_order_card_${deliveryOrder.order.id}')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('order_detail_handoffs_heading')),
            findsOneWidget,
          );
          expect(find.textContaining('Driver Load'), findsOneWidget);
          expect(find.textContaining('3 / 4 containers'), findsOneWidget);
          expect(
            find.byKey(Key('detail_variance_${handoffVariance.id}')),
            findsOneWidget,
          );
          expect(
            find.textContaining('Only 3 of 4 containers on counter'),
            findsOneWidget,
          );

          // Resolve the Handoff Variance from the unified Variance list.
          final resolveBtn =
              find.byKey(Key('variance_resolve_${handoffVariance.id}'));
          await tester.ensureVisible(resolveBtn);
          await tester.tap(resolveBtn);
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('variance_resolution_confirm_button')),
          );
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(
                Key('detail_variance_status_${handoffVariance.id}'),
              ),
              matching: find.text('Resolved'),
            ),
            findsOneWidget,
          );
        },
      );
    },
  );
}
