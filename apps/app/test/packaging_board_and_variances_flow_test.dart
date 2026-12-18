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
    timestampUtc: DateTime.utc(2026, 12, 18, 14),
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
  displayName: 'Morgan Manager',
  email: 'morgan@shellysbistro.local',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _cookStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Casey Cook',
  email: 'casey@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _packagerStaff = StaffMemberProfile(
  id: '44444444-4444-4444-8444-444444444444',
  displayName: 'Jordan Packager',
  email: 'jordan@shellysbistro.local',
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

void main() {
  group(
    'Packaging Board, Label Instructions, Variances & Packed Completion '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Sprint 2 exit scenario: Advance vs Today split, zone/horizon '
        'filters, 450g cutlery -> live mid-flight +180g delta, Label '
        'Instructions, Shorted Variance + Manager resolution, Kitchen Hot '
        'Ready badge, and Packed with 4 containers',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..fakeNowUtc = DateTime.utc(2026, 12, 18, 14)
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password')
            ..registerStaffMember(_cookStaff, password: 'cook-password')
            ..registerStaffMember(
              _packagerStaff,
              password: 'packager-password',
              pin: '4321',
            );

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final managerSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'morgan@shellysbistro.local',
              password: 'manager-password',
            ),
          );
          final cookSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'casey@shellysbistro.local',
              password: 'cook-password',
            ),
          );

          final buffetItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Bison Stew Buffet',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Cutlery Set',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.weightPerUnit,
                  weightPerUnit: 18,
                  unitLabel: 'g',
                  labelTemplate: 'Dry Utensils Box',
                ),
                PackRuleInput(
                  componentName: 'Serving Tongs',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.ratio,
                  quantity: 1,
                  ratioDivisor: 15,
                  unitLabel: 'tongs',
                ),
                PackRuleInput(
                  componentName: 'Bison Stew Tray',
                  zone: PackZone.hot,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'tray',
                ),
              ],
            ),
          );

          final bannockItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Warm Bannock Basket',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Bannock Basket',
                  zone: PackZone.hot,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'basket',
                ),
              ],
            ),
          );

          // Today order (25 guests) -> Active Today.
          final todayOrder = await transport.createCateringOrder(
            accessToken: managerSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Red River Health',
              fulfillmentType: FulfillmentType.delivery,
              deliveryAddress: '100 Main St',
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              dietaryTags: const <String>['Nut-Free'],
              specialInstructions: 'Call loading dock on arrival',
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: buffetItem.id,
                  quantity: 25,
                ),
                CateringOrderLineInput(
                  menuItemId: bannockItem.id,
                  quantity: 1,
                ),
              ],
            ),
          );

          // Tomorrow order -> Advance Prep (Tomorrow+).
          final tomorrowOrder = await transport.createCateringOrder(
            accessToken: managerSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Assiniboine Council',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 19, 17),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: buffetItem.id,
                  quantity: 15,
                ),
              ],
            ),
          );

          // Pump app as Packager.
          final packagerStorage = await _loginStorage(
            transport,
            email: 'jordan@shellysbistro.local',
            password: 'packager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: packagerStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 1000));
          await tester.pumpAndSettle();

          expectGloveFriendlyTargets(
            tester,
            find.byKey(const Key('packaging_board_view')),
          );

          // Verify Active Today vs Advance Prep (Tomorrow+) split.
          expect(
            find.descendant(
              of: find.byKey(const Key('packaging_section_active_today')),
              matching: find.text('Red River Health'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('packaging_section_advance_prep')),
              matching: find.text('Assiniboine Council'),
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('packaging_order_${tomorrowOrder.order.id}')),
            findsOneWidget,
          );

          // Filter by Dry + Advance -> shows Cutlery Set (450g) and hides Hot
          // Bison Stew Tray.
          await tester.tap(find.byKey(const Key('packaging_filter_zone_dry')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('packaging_filter_horizon_advance')),
          );
          await tester.pumpAndSettle();

          final cutleryItem = todayOrder.packItems
              .firstWhere((i) => i.componentName == 'Cutlery Set');
          final tongsItem = todayOrder.packItems
              .firstWhere((i) => i.componentName == 'Serving Tongs');
          final stewItem = todayOrder.packItems
              .firstWhere((i) => i.componentName == 'Bison Stew Tray');
          final bannockPackItem = todayOrder.packItems
              .firstWhere((i) => i.componentName == 'Bannock Basket');

          expect(find.text('Cutlery Set — 450g'), findsOneWidget);
          expect(
            find.byKey(Key('packaging_item_${stewItem.id}')),
            findsNothing,
          );

          // Packager completes Advance cutlery prep (450g).
          await tester.ensureVisible(
            find.byKey(Key('packaging_pack_item_${cutleryItem.id}')),
          );
          await tester.tap(
            find.byKey(Key('packaging_pack_item_${cutleryItem.id}')),
          );
          await tester.pumpAndSettle();

          // Reset filters to All so all items are visible.
          await tester.ensureVisible(
            find.byKey(const Key('packaging_filter_zone_all')),
          );
          await tester.tap(find.byKey(const Key('packaging_filter_zone_all')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('packaging_filter_horizon_all')),
          );
          await tester.pumpAndSettle();

          // Manager bumps order mid-flight from 25 -> 35 guests and drops
          // Bannock Basket.
          await transport.updateCateringOrder(
            accessToken: managerSession.accessToken,
            orderId: todayOrder.order.id,
            request: UpdateCateringOrderRequest(
              clientName: 'Red River Health',
              fulfillmentType: FulfillmentType.delivery,
              deliveryAddress: '100 Main St',
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              dietaryTags: const <String>['Nut-Free'],
              specialInstructions: 'Call loading dock on arrival',
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: buffetItem.id,
                  quantity: 35,
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();

          // Live mid-flight banner + delta badge + struck-through removed item
          // appear.
          expect(
            find.byKey(const Key('packaging_live_alert_banner')),
            findsOneWidget,
          );
          expect(
            find.text('Was 450g → Now 630g (+180g)'),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('packaging_ack_removed_${bannockPackItem.id}')),
            findsOneWidget,
          );

          // Open structured Label Instructions on Cutlery Set.
          final labelToggle =
              find.byKey(Key('packaging_label_toggle_${cutleryItem.id}'));
          await tester.ensureVisible(labelToggle);
          await tester.tap(labelToggle);
          await tester.pumpAndSettle();

          final labelCard =
              find.byKey(Key('packaging_label_card_${cutleryItem.id}'));
          expect(labelCard, findsOneWidget);
          expect(
            find.descendant(
              of: labelCard,
              matching: find.text('Client: Red River Health'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: labelCard,
              matching: find.text('Quantity / Weight: 630g'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: labelCard,
              matching: find.text('Zone: DRY'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: labelCard,
              matching: find.text('Box 1 of 3'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: labelCard,
              matching: find.text('Nut-Free'),
            ),
            findsOneWidget,
          );

          // Re-confirm updated Cutlery Set (630g).
          final repackCutlery =
              find.byKey(Key('packaging_pack_item_${cutleryItem.id}'));
          await tester.ensureVisible(repackCutlery);
          await tester.tap(repackCutlery);
          await tester.pumpAndSettle();

          // Log Shorted Variance on Serving Tongs.
          final varianceBtn =
              find.byKey(Key('packaging_variance_item_${tongsItem.id}'));
          await tester.ensureVisible(varianceBtn);
          await tester.tap(varianceBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('packaging_variance_dialog')),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const Key('variance_reason_field')),
            'Short 1 pair of serving tongs',
          );
          await tester.tap(find.byKey(const Key('variance_submit_button')));
          await tester.pumpAndSettle();

          // Kitchen signals Hot Ready -> live Hot Ready badge appears on
          // Packaging Board.
          await transport.updateKitchenReadiness(
            token: cookSession.accessToken,
            orderId: todayOrder.order.id,
            request: const UpdateKitchenReadinessRequest(
              zone: KitchenReadinessZone.hot,
              action: KitchenReadinessAction.markReady,
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(Key('packaging_hot_badge_${todayOrder.order.id}')),
              matching: find.textContaining('Hot Ready'),
            ),
            findsOneWidget,
          );

          // Pack Bison Stew Tray and acknowledge removed Bannock Basket.
          final packStew =
              find.byKey(Key('packaging_pack_item_${stewItem.id}'));
          await tester.ensureVisible(packStew);
          await tester.tap(packStew);
          await tester.pumpAndSettle();

          final ackRemoved =
              find.byKey(Key('packaging_ack_removed_${bannockPackItem.id}'));
          await tester.ensureVisible(ackRemoved);
          await tester.tap(ackRemoved);
          await tester.pumpAndSettle();

          // Mark order Packed with 4 containers (2 Hot, 1 Cold, 1 Dry).
          final markPackedBtn =
              find.byKey(Key('packaging_mark_packed_${todayOrder.order.id}'));
          await tester.ensureVisible(markPackedBtn);
          await tester.tap(markPackedBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('mark_order_packed_dialog')),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const Key('packed_total_containers_field')),
            '4',
          );
          await tester.enterText(
            find.byKey(const Key('packed_hot_containers_field')),
            '2',
          );
          await tester.enterText(
            find.byKey(const Key('packed_cold_containers_field')),
            '1',
          );
          await tester.enterText(
            find.byKey(const Key('packed_dry_containers_field')),
            '1',
          );
          await tester.tap(find.byKey(const Key('packed_confirm_button')));
          await tester.pumpAndSettle();

          expect(
            find.text('Packed: 4 container(s) (2 Hot, 1 Cold, 1 Dry)'),
            findsOneWidget,
          );

          // Now switch to Manager session and resolve the open Variance in the
          // Orders tab.
          final managerStorage = await _loginStorage(
            transport,
            email: 'morgan@shellysbistro.local',
            password: 'manager-password',
          );
          final managerHarness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );
          await managerHarness.pumpApp(
            tester,
            viewportSize: const Size(1280, 1000),
          );
          await tester.pumpAndSettle();

          // Navigate to Manager/Admin -> Orders tab.
          await tester.tap(find.text('Orders').first);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('order_card_open_variances_${todayOrder.order.id}')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(Key('catering_order_card_${todayOrder.order.id}')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('catering_order_detail_dialog')),
            findsOneWidget,
          );
          final variances = await transport.listOrderVariances(
            accessToken: managerSession.accessToken,
            orderId: todayOrder.order.id,
          );
          expect(variances, hasLength(1));
          final variance = variances.single;

          final resolveBtn = find.byKey(Key('variance_resolve_${variance.id}'));
          await tester.ensureVisible(resolveBtn);
          await tester.tap(resolveBtn);
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('variance_resolution_note_field')),
            'Client confirmed extra tongs on site',
          );
          await tester.tap(
            find.byKey(const Key('variance_resolution_confirm_button')),
          );
          await tester.pumpAndSettle();

          expect(
            find.text('Resolution Note: Client confirmed extra tongs on site'),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'paired Packaging Station neutral-mode read-only preview prompts '
        'avatar + 4-digit PIN on interaction, then allows packing items',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..fakeNowUtc = DateTime.utc(2026, 12, 18, 14)
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_packagerStaff, pin: '4321');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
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
              clientName: 'Prairie Clinic',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 17),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 10),
              ],
            ),
          );
          final saladItem = order.packItems.single;

          final stationStorage = await _pairedPackagingStationStorage(
            transport,
            adminToken: adminSession.accessToken,
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: stationStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 1000));
          await tester.pumpAndSettle();

          expectGloveFriendlyTargets(
            tester,
            find.byKey(const Key('packaging_board_view')),
          );

          // Neutral mode shows live order in read-only preview.
          expect(find.text('Prairie Clinic'), findsOneWidget);
          expect(find.text('Salad Bowl — 1 bowl'), findsOneWidget);

          // Tapping Pack Item in neutral mode prompts avatar + 4-digit PIN.
          final packBtn =
              find.byKey(Key('packaging_pack_item_${saladItem.id}'));
          await tester.ensureVisible(packBtn);
          await tester.tap(packBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('station_pin_prompt_dialog')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(Key('station_prompt_avatar_${_packagerStaff.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4321');

          expect(find.text('Acting as: Jordan Packager'), findsOneWidget);

          // Now in acting mode, tapping Pack Item packs the item cleanly.
          await tester.ensureVisible(packBtn);
          await tester.tap(packBtn);
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(Key('packaging_item_status_${saladItem.id}')),
              matching: find.text('Packed'),
            ),
            findsOneWidget,
          );
        },
      );
    },
  );
}
