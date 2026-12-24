import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/catering/kitchen_catering_queue_view.dart';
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
  displayName: 'Restaurant Admin',
  email: 'admin@restaurant.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _cookStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Sam Cook',
  email: 'sam@restaurant.local',
  roles: <StaffRole>[StaffRole.cook],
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

Future<InMemorySessionStorage> _createPairedKitchenStationStorage(
  InMemoryKitchenHeroTransport transport, {
  required String adminToken,
}) async {
  final station = await transport.createStation(
    accessToken: adminToken,
    request: const CreateStationRequest(
      name: 'Main Kitchen Tablet',
      defaultView: StationDefaultView.kitchen,
    ),
  );
  final code = await transport.generateStationPairingCode(
    accessToken: adminToken,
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
    'Kitchen Catering Production Queue (Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Kitchen Station neutral preview shows chronological active orders, '
        'prompts avatar + PIN on tap, supports Cold/Hot Ready, Undo, Delay '
        'ETA (+15m + reason), and syncs live from WebSocket orders events',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(
              _adminStaff,
              password: 'admin-password',
              pin: '1111',
            )
            ..registerStaffMember(
              _cookStaff,
              password: 'cook-password',
              pin: '4829',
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
              name: 'Bannock & Stew Buffet',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Hot Stew Tray',
                  zone: PackZone.hot,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 2,
                  unitLabel: 'trays',
                ),
              ],
            ),
          );

          // Later order created first to verify chronological sorting by
          // earliest pending Cold/Hot target ready time.
          final laterOrder = await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Afternoon Summit',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
              coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 19),
              hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 19, 30),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 10),
              ],
            ),
          );
          final earlierOrder = await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Prairie Health',
              fulfillmentType: FulfillmentType.delivery,
              deliveryAddress: '100 Main St',
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17),
              hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
              dietaryTags: const <String>['Gluten-Free', 'Nut-Free'],
              specialInstructions: 'Keep allergen trays on top shelf',
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: menuItem.id,
                  quantity: 25,
                  dietaryTags: const <String>['Dairy-Free'],
                  specialInstructions: 'Extra sage butter on side',
                ),
              ],
            ),
          );
          // Draft order must stay hidden from Kitchen Catering Queue.
          await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Tentative Quote Client',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 16),
              status: CateringOrderStatus.draft,
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 5),
              ],
            ),
          );

          final storage = await _createPairedKitchenStationStorage(
            transport,
            adminToken: adminSession.accessToken,
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Switch to Catering Queue tab in neutral mode.
          await tester.tap(
            find.byKey(const Key('station_kitchen_tab_catering_queue')),
          );
          await tester.pumpAndSettle();

          // Active orders appear; draft order is hidden.
          expect(find.text('Prairie Health'), findsOneWidget);
          expect(find.text('Afternoon Summit'), findsOneWidget);
          expect(find.text('Tentative Quote Client'), findsNothing);
          expect(
            find.textContaining('25 × Bannock & Stew Buffet'),
            findsOneWidget,
          );
          expect(find.text('Gluten-Free'), findsOneWidget);
          expect(find.text('Nut-Free'), findsOneWidget);
          expect(find.text('Dairy-Free'), findsOneWidget);
          expect(
            find.textContaining('Keep allergen trays on top shelf'),
            findsOneWidget,
          );

          // Chronological order: earlierOrder (17:00) above laterOrder (19:00).
          final earlierTop = tester
              .getTopLeft(
                find.byKey(Key('kitchen_queue_order_${earlierOrder.order.id}')),
              )
              .dy;
          final laterTop = tester
              .getTopLeft(
                find.byKey(Key('kitchen_queue_order_${laterOrder.order.id}')),
              )
              .dy;
          expect(earlierTop, lessThan(laterTop));

          // Glove-friendly >= 56px action button in neutral mode prompts PIN.
          final coldReadyBtn = find.byKey(
            Key('kitchen_cold_ready_${earlierOrder.order.id}'),
          );
          expect(coldReadyBtn, findsOneWidget);
          expect(tester.getSize(coldReadyBtn).height, greaterThanOrEqualTo(56));

          await tester.ensureVisible(coldReadyBtn);
          await tester.tap(coldReadyBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('station_pin_prompt_dialog')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(Key('station_prompt_avatar_${_cookStaff.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4829');

          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // Now acting as Sam Cook: tap Cold Ready on earlierOrder.
          final actingColdReadyBtn = find.byKey(
            Key('kitchen_cold_ready_${earlierOrder.order.id}'),
          );
          await tester.ensureVisible(actingColdReadyBtn);
          await tester.tap(actingColdReadyBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('kitchen_cold_undo_${earlierOrder.order.id}')),
            findsOneWidget,
          );
          expect(find.text('Cold Ready'), findsOneWidget);

          // Tap Delay Hot -> opens Delay ETA dialog -> enter reason & tap +15m.
          final delayHotBtn = find.byKey(
            Key('kitchen_hot_delay_${earlierOrder.order.id}'),
          );
          expect(tester.getSize(delayHotBtn).height, greaterThanOrEqualTo(56));
          await tester.ensureVisible(delayHotBtn);
          await tester.tap(delayHotBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('kitchen_delay_eta_dialog')),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const Key('kitchen_delay_eta_reason_field')),
            'Oven recovery',
          );
          final plus15Btn = find.byKey(
            const Key('kitchen_delay_eta_plus_15m_button'),
          );
          expect(tester.getSize(plus15Btn).height, greaterThanOrEqualTo(56));
          await tester.tap(plus15Btn);
          await tester.pumpAndSettle();

          expect(find.textContaining('Delayed ETA'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(KitchenCateringQueueView),
              matching: find.textContaining('Oven recovery'),
            ),
            findsOneWidget,
          );

          // Tap Hot Ready -> clears delay and shows Undo Hot.
          final hotReadyBtn = find.byKey(
            Key('kitchen_hot_ready_${earlierOrder.order.id}'),
          );
          await tester.ensureVisible(hotReadyBtn);
          await tester.tap(hotReadyBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('kitchen_hot_undo_${earlierOrder.order.id}')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byType(KitchenCateringQueueView),
              matching: find.textContaining('Oven recovery'),
            ),
            findsNothing,
          );

          // Undo Cold Ready -> returns Cold Ready button.
          final undoColdBtn = find.byKey(
            Key('kitchen_cold_undo_${earlierOrder.order.id}'),
          );
          await tester.ensureVisible(undoColdBtn);
          await tester.tap(undoColdBtn);
          await tester.pumpAndSettle();
          expect(
            find.byKey(Key('kitchen_cold_ready_${earlierOrder.order.id}')),
            findsOneWidget,
          );

          // Live WebSocket sync: new order appears without manual reload.
          final liveOrder = await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Live Incoming Banquet',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 17, 45),
              coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 16, 45),
              hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 15),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 15),
              ],
            ),
          );
          transport.broadcastTopicEvent(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderCreated,
            payload: <String, Object?>{
              'orderId': liveOrder.order.id,
              'orderNumber': liveOrder.order.orderNumber,
            },
          );
          await tester.pumpAndSettle();

          expect(find.text('Live Incoming Banquet'), findsOneWidget);
        },
      );

      testWidgets(
        'Individual Cook session can signal Cold Ready and custom Delay ETA '
        'from Kitchen Catering Queue tab',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(
              _adminStaff,
              password: 'admin-password',
              pin: '1111',
            )
            ..registerStaffMember(
              _cookStaff,
              password: 'cook-password',
              pin: '4829',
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
              name: 'Wild Rice Salad',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Salad Bowl',
                  zone: PackZone.cold,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'bowl',
                ),
              ],
            ),
          );
          final order = await transport.createCateringOrder(
            accessToken: adminSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Riverfront Council',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17),
              hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 12),
              ],
            ),
          );

          final storage = await _createLoggedInStorage(
            transport,
            email: 'sam@restaurant.local',
            password: 'cook-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('kitchen_tab_catering_queue')));
          await tester.pumpAndSettle();

          expect(find.text('Riverfront Council'), findsOneWidget);

          // Log custom revised clock time (17:25 UTC) Cold Delay ETA.
          await tester.tap(
            find.byKey(Key('kitchen_cold_delay_${order.order.id}')),
          );
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('kitchen_delay_eta_custom_time_field')),
            '17:25',
          );
          await tester.enterText(
            find.byKey(const Key('kitchen_delay_eta_reason_field')),
            'Chilling dressing',
          );
          await tester.tap(
            find.byKey(const Key('kitchen_delay_eta_custom_submit_button')),
          );
          await tester.pumpAndSettle();

          expect(find.textContaining('17:25 UTC'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(KitchenCateringQueueView),
              matching: find.textContaining('Chilling dressing'),
            ),
            findsOneWidget,
          );
        },
      );
    },
  );
}
