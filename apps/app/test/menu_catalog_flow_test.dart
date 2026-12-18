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
    timestampUtc: DateTime.utc(2026, 12, 17, 14),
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
    'Menu Item & Pack Rule Catalog Flow (Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Admin builds Menu Item with Pack Rules, verifies live sample-quantity '
        'preview, edits, archives, and reactivates',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final storage = await _createLoggedInStorage(
            transport,
            email: 'admin@shellysbistro.local',
            password: 'admin-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 900));
          await tester.pumpAndSettle();

          // Navigate to Catalog tab
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_catalog')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Menu Items & Pack Rules'), findsOneWidget);

          // Open builder
          await tester.tap(
            find.byKey(const Key('menu_catalog_new_button')),
          );
          await tester.pumpAndSettle();

          // Fill Menu Item fields
          await tester.enterText(
            find.byKey(const Key('menu_item_name_field')),
            'Bison Stew Buffet',
          );
          await tester.enterText(
            find.byKey(const Key('menu_item_sku_field')),
            'CAT-BISON-01',
          );
          await tester.enterText(
            find.byKey(const Key('menu_item_category_field')),
            'Hot Entrees',
          );
          await tester.enterText(
            find.byKey(const Key('menu_item_cold_lead_field')),
            '50',
          );
          await tester.enterText(
            find.byKey(const Key('menu_item_hot_lead_field')),
            '25',
          );

          // Rule 0: weight_per_unit — 18g Cutlery Set
          await tester.enterText(
            find.byKey(const Key('pack_rule_component_field_0')),
            'Cutlery Set',
          );
          await tester.tap(
            find.byKey(const Key('pack_rule_mode_dropdown_0')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Weight per unit').last);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('pack_rule_weight_field_0')),
            '18',
          );
          await tester.enterText(
            find.byKey(const Key('pack_rule_unit_label_field_0')),
            'g',
          );
          await tester.pumpAndSettle();

          // Add Rule 1: ratio — 1 per 15 Serving Tongs
          await tester.ensureVisible(
            find.byKey(const Key('menu_catalog_add_rule_button')),
          );
          await tester.tap(
            find.byKey(const Key('menu_catalog_add_rule_button')),
          );
          await tester.pumpAndSettle();

          await tester.ensureVisible(
            find.byKey(const Key('pack_rule_component_field_1')),
          );
          await tester.enterText(
            find.byKey(const Key('pack_rule_component_field_1')),
            'Serving Tongs',
          );
          await tester.tap(
            find.byKey(const Key('pack_rule_mode_dropdown_1')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Ratio (1 per N)').last);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('pack_rule_quantity_field_1')),
            '1',
          );
          await tester.enterText(
            find.byKey(const Key('pack_rule_ratio_divisor_field_1')),
            '15',
          );
          await tester.enterText(
            find.byKey(const Key('pack_rule_unit_label_field_1')),
            'tongs',
          );
          await tester.pumpAndSettle();

          // Live preview defaults to 25 guests -> 450g and 2 tongs
          await tester.ensureVisible(
            find.byKey(const Key('pack_rule_preview_quantity_field')),
          );
          expect(find.textContaining('450g'), findsOneWidget);
          expect(find.textContaining('2 tongs'), findsOneWidget);

          // Change sample quantity to 35 -> 630g and 3 tongs
          await tester.enterText(
            find.byKey(const Key('pack_rule_preview_quantity_field')),
            '35',
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('630g'), findsOneWidget);
          expect(find.textContaining('3 tongs'), findsOneWidget);

          // Save Menu Item
          await tester.ensureVisible(
            find.byKey(const Key('menu_catalog_save_button')),
          );
          await tester.tap(find.byKey(const Key('menu_catalog_save_button')));
          await tester.pumpAndSettle();

          // Catalog list shows the created Menu Item metadata & Pack Rule count
          expect(find.text('Bison Stew Buffet'), findsOneWidget);
          expect(find.textContaining('CAT-BISON-01'), findsOneWidget);
          expect(find.textContaining('Hot Entrees'), findsOneWidget);
          expect(find.textContaining('2 Pack Rules'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);

          // Archive (Deactivate) the Menu Item
          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final storedItems = await transport.listMenuItems(
            accessToken: adminSession.accessToken,
            includeInactive: true,
          );
          final createdId = storedItems.single.id;

          // Edit the Menu Item name and save
          await tester.ensureVisible(
            find.byKey(Key('menu_item_edit_$createdId')),
          );
          await tester.tap(find.byKey(Key('menu_item_edit_$createdId')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('menu_item_name_field')),
            'Bison Stew Buffet (Deluxe)',
          );
          await tester.ensureVisible(
            find.byKey(const Key('menu_catalog_save_button')),
          );
          await tester.tap(find.byKey(const Key('menu_catalog_save_button')));
          await tester.pumpAndSettle();
          expect(find.text('Bison Stew Buffet (Deluxe)'), findsOneWidget);

          await tester.ensureVisible(
            find.byKey(Key('menu_item_archive_$createdId')),
          );
          await tester.tap(find.byKey(Key('menu_item_archive_$createdId')));
          await tester.pumpAndSettle();
          expect(find.text('Archived'), findsOneWidget);

          // Reactivate the Menu Item
          await tester.ensureVisible(
            find.byKey(Key('menu_item_reactivate_$createdId')),
          );
          await tester.tap(find.byKey(Key('menu_item_reactivate_$createdId')));
          await tester.pumpAndSettle();
          expect(find.text('Active'), findsOneWidget);
        },
      );

      testWidgets(
        'Manager views active and archived Menu Items and Pack Rules in '
        'read-only mode with mutation controls hidden',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final activeItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Wild Rice Salad',
              skuOrInvoiceCode: 'CAT-SALAD-01',
              category: 'Cold Sides',
              defaultColdLeadMinutes: 45,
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
          final archivedItem = await transport.createMenuItem(
            accessToken: adminSession.accessToken,
            request: const CreateMenuItemRequest(
              name: 'Seasonal Berry Tart',
              category: 'Desserts',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Pastry Box',
                  zone: PackZone.cold,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.perUnit,
                  quantity: 1,
                  unitLabel: 'box',
                ),
              ],
            ),
          );
          await transport.deactivateMenuItem(
            accessToken: adminSession.accessToken,
            menuItemId: archivedItem.id,
          );

          final managerStorage = await _createLoggedInStorage(
            transport,
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 900));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('manager_admin_tab_catalog')),
          );
          await tester.pumpAndSettle();

          // Manager sees both active and archived items and their Pack Rules
          expect(find.text('Menu Items & Pack Rules'), findsOneWidget);
          expect(find.text('Wild Rice Salad'), findsOneWidget);
          expect(find.textContaining('CAT-SALAD-01'), findsOneWidget);
          expect(find.text('Seasonal Berry Tart'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);
          expect(find.text('Archived'), findsOneWidget);
          expect(find.textContaining('Salad Bowl'), findsOneWidget);

          // All Admin mutation controls are hidden for Manager
          expect(
            find.byKey(const Key('menu_catalog_new_button')),
            findsNothing,
          );
          expect(
            find.byKey(Key('menu_item_edit_${activeItem.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('menu_item_archive_${activeItem.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('menu_item_reactivate_${archivedItem.id}')),
            findsNothing,
          );
        },
      );
    },
  );
}
