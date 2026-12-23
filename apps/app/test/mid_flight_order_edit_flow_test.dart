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
    timestampUtc: DateTime.utc(2026, 12, 18, 15),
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

void main() {
  group(
    'Manager Mid-Flight Catering Order Edit, Packed Reopen & Ad-Hoc Pack Items '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Manager performs mid-flight guest-count bump (+180g delta), sees '
        'removed item & acknowledges it, and adds/removes an ad-hoc Pack Item',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          final bannock = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Bannock Taco Bar',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Cutlery Sets',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.weightPerUnit,
                  weightPerUnit: 18,
                  unitLabel: 'g',
                ),
                PackRuleInput(
                  componentName: 'Serving Tongs',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 2,
                  unitLabel: 'tongs',
                ),
              ],
            ),
          );
          final soup = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Wild Rice Soup',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Soup Cambro',
                  zone: PackZone.hot,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'cambro',
                ),
              ],
            ),
          );

          final managerSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'manager@restaurant.local',
              password: 'manager-password',
            ),
          );
          final created = await transport.createCateringOrder(
            accessToken: managerSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Red River College',
              fulfillmentType: FulfillmentType.delivery,
              deliveryAddress: '2055 Notre Dame Ave',
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: bannock.id, quantity: 25),
                CateringOrderLineInput(menuItemId: soup.id, quantity: 25),
              ],
            ),
          );
          transport.setCateringOrderStatusForTest(
            orderId: created.order.id,
            status: CateringOrderStatus.inPrep,
            markAllPackItemsPacked: true,
          );

          final storage = InMemorySessionStorage();
          await storage.writeSession(managerSession);
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(
            tester,
            viewportSize: const Size(1280, 960),
          );
          await tester.pumpAndSettle();

          // Open Manager Orders tab and select the order detail dialog.
          await tester.tap(find.byKey(const Key('manager_admin_tab_orders')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Red River College'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('catering_order_detail_dialog')),
            findsOneWidget,
          );

          // Tap Edit Order.
          await tester.tap(find.byKey(const Key('order_detail_edit_button')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('catering_order_form_dialog')),
            findsOneWidget,
          );

          // Bump Bannock Taco Bar quantity from 25 -> 35 and remove Soup line.
          await tester.enterText(
            find.byKey(const Key('order_line_quantity_0')),
            '35',
          );
          await tester.ensureVisible(
            find.byKey(const Key('order_remove_line_1')),
          );
          await tester.tap(find.byKey(const Key('order_remove_line_1')));
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('order_save_changes_button')));
          await tester.pumpAndSettle();

          // Verify +180g delta badge and struck-through Removed item appear.
          expect(
            find.text('Was 450g → Now 630g (+180g)'),
            findsOneWidget,
          );
          expect(find.text('Removed'), findsOneWidget);

          // Acknowledge the removed Soup Cambro item.
          final ackFinder = find.text('Acknowledge Removal');
          expect(ackFinder, findsOneWidget);
          await tester.ensureVisible(ackFinder);
          await tester.tap(ackFinder);
          await tester.pumpAndSettle();
          expect(find.text('Removed (Acknowledged)'), findsOneWidget);

          // Add an ad-hoc Pack Item.
          await tester.ensureVisible(
            find.byKey(const Key('order_detail_add_adhoc_button')),
          );
          await tester.tap(
            find.byKey(const Key('order_detail_add_adhoc_button')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('add_adhoc_pack_item_dialog')),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('adhoc_component_name_field')),
            'Birthday Candles',
          );
          await tester.enterText(
            find.byKey(const Key('adhoc_quantity_field')),
            '2',
          );
          await tester.enterText(
            find.byKey(const Key('adhoc_unit_label_field')),
            'packs',
          );
          await tester.tap(find.byKey(const Key('confirm_add_adhoc_button')));
          await tester.pumpAndSettle();

          expect(find.text('Birthday Candles — 2 packs'), findsOneWidget);
          expect(find.text('Ad-Hoc'), findsOneWidget);
        },
      );

      testWidgets(
        'Manager editing a packed order must confirm reopening to In Prep',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );
          final bannock = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Bannock Taco Bar',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Cutlery Sets',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.weightPerUnit,
                  weightPerUnit: 18,
                  unitLabel: 'g',
                ),
              ],
            ),
          );

          final managerStorage = await _createLoggedInStorage(
            transport,
            email: 'manager@restaurant.local',
            password: 'manager-password',
          );
          final managerSession = (await managerStorage.readSession())!;
          final created = await transport.createCateringOrder(
            accessToken: managerSession.accessToken,
            request: CreateCateringOrderRequest(
              clientName: 'Packed Order Client',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 19),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: bannock.id, quantity: 25),
              ],
            ),
          );
          transport.setCateringOrderStatusForTest(
            orderId: created.order.id,
            status: CateringOrderStatus.packed,
            markAllPackItemsPacked: true,
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );
          await harness.pumpApp(
            tester,
            viewportSize: const Size(1280, 960),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('manager_admin_tab_orders')));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Packed Order Client'));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const Key('order_detail_status_chip')),
              matching: find.text('Packed'),
            ),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('order_detail_edit_button')));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('order_line_quantity_0')),
            '35',
          );
          await tester.tap(find.byKey(const Key('order_save_changes_button')));
          await tester.pumpAndSettle();

          // Explicit confirmation dialog appears for packed order.
          expect(
            find.byKey(const Key('reopen_packed_order_dialog')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const Key('confirm_reopen_packed_button')),
          );
          await tester.pumpAndSettle();

          // Order reopened to In Prep and delta badge visible.
          expect(
            find.descendant(
              of: find.byKey(const Key('order_detail_status_chip')),
              matching: find.text('In Prep'),
            ),
            findsOneWidget,
          );
          expect(
            find.text('Was 450g → Now 630g (+180g)'),
            findsOneWidget,
          );
        },
      );
    },
  );
}
