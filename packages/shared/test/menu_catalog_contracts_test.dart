import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Menu catalog API paths', () {
    test('builds canonical REST paths with URL encoding', () {
      expect(menuItemsPath, '/api/v1/catering/menu_items');
      expect(
        menuItemPath('item-123'),
        '/api/v1/catering/menu_items/item-123',
      );
      expect(
        menuItemPath('id/with space'),
        '/api/v1/catering/menu_items/id%2Fwith%20space',
      );
      expect(
        menuItemDeactivatePath('item-123'),
        '/api/v1/catering/menu_items/item-123/deactivate',
      );
      expect(
        menuItemReactivatePath('item-123'),
        '/api/v1/catering/menu_items/item-123/reactivate',
      );
    });
  });

  group('Menu catalog enums', () {
    test('PackZone parses wire values case-insensitively', () {
      expect(PackZone.fromWireValue('dry'), PackZone.dry);
      expect(PackZone.fromWireValue(' COLD '), PackZone.cold);
      expect(PackZone.fromWireValue('Hot'), PackZone.hot);
      expect(PackZone.tryFromWireValue('frozen'), isNull);
      expect(() => PackZone.fromWireValue('frozen'), throwsFormatException);
    });

    test('PackPrepHorizon parses wire values case-insensitively', () {
      expect(PackPrepHorizon.fromWireValue('advance'), PackPrepHorizon.advance);
      expect(PackPrepHorizon.fromWireValue('day_of'), PackPrepHorizon.dayOf);
      expect(PackPrepHorizon.tryFromWireValue('weekly'), isNull);
      expect(
        () => PackPrepHorizon.fromWireValue('weekly'),
        throwsFormatException,
      );
    });

    test('PackQuantityMode parses wire values case-insensitively', () {
      expect(PackQuantityMode.fromWireValue('fixed'), PackQuantityMode.fixed);
      expect(
        PackQuantityMode.fromWireValue('per_unit'),
        PackQuantityMode.perUnit,
      );
      expect(PackQuantityMode.fromWireValue('ratio'), PackQuantityMode.ratio);
      expect(
        PackQuantityMode.fromWireValue('weight_per_unit'),
        PackQuantityMode.weightPerUnit,
      );
      expect(PackQuantityMode.tryFromWireValue('unknown'), isNull);
      expect(
        () => PackQuantityMode.fromWireValue('unknown'),
        throwsFormatException,
      );
    });
  });

  group('Menu catalog DTO JSON round-trips', () {
    final createdAt = DateTime.utc(2026, 12, 17, 14, 30);
    final updatedAt = DateTime.utc(2026, 12, 17, 15, 45);

    const rule = PackRule(
      id: 'rule-1',
      sortOrder: 0,
      componentName: 'Serving Tongs',
      zone: PackZone.dry,
      prepHorizon: PackPrepHorizon.advance,
      quantityMode: PackQuantityMode.ratio,
      quantity: 1,
      ratioDivisor: 15,
      unitLabel: 'tongs',
      labelTemplate: 'Utensils — {{client_name}}',
      packNotes: 'Wrap in clean linen napkin.',
    );

    final menuItem = MenuItem(
      id: 'item-1',
      name: 'Bison Stew Buffet',
      skuOrInvoiceCode: 'CAT-BISON-01',
      category: 'Hot Entrees',
      defaultColdLeadMinutes: 45,
      defaultHotLeadMinutes: 25,
      isActive: true,
      packRules: const <PackRule>[rule],
      createdAtUtc: createdAt,
      updatedAtUtc: updatedAt,
    );

    test('PackRuleInput round-trips JSON and preserves equality', () {
      final input = rule.toInput();
      final decoded = PackRuleInput.fromJson(input.toJson());
      expect(decoded, equals(input));
      expect(decoded.hashCode, equals(input.hashCode));
    });

    test('MenuItem and MenuItemListResponse round-trip JSON', () {
      final listResponse = MenuItemListResponse(
        menuItems: <MenuItem>[menuItem],
      );
      final decoded = MenuItemListResponse.fromJson(listResponse.toJson());
      expect(decoded, equals(listResponse));
      expect(decoded.menuItems.single, equals(menuItem));
      expect(decoded.menuItems.single.packRules.single, equals(rule));
      // Verify zero pricing/tax fields per ADR-0001.
      final json = menuItem.toJson();
      expect(json.containsKey('price'), isFalse);
      expect(json.containsKey('unitPrice'), isFalse);
      expect(json.containsKey('tax'), isFalse);
    });

    test('CreateMenuItemRequest and UpdateMenuItemRequest round-trip JSON', () {
      final createReq = CreateMenuItemRequest(
        name: 'Bison Stew Buffet',
        skuOrInvoiceCode: 'CAT-BISON-01',
        category: 'Hot Entrees',
        defaultColdLeadMinutes: 45,
        defaultHotLeadMinutes: 25,
        packRules: <PackRuleInput>[rule.toInput()],
      );
      final decodedCreate = CreateMenuItemRequest.fromJson(createReq.toJson());
      expect(decodedCreate, equals(createReq));

      final updateReq = UpdateMenuItemRequest(
        name: 'Bison Stew Buffet (Updated)',
        skuOrInvoiceCode: 'CAT-BISON-02',
        category: 'Hot Entrees',
        defaultColdLeadMinutes: 50,
        defaultHotLeadMinutes: 30,
        packRules: <PackRuleInput>[rule.toInput()],
      );
      final decodedUpdate = UpdateMenuItemRequest.fromJson(updateReq.toJson());
      expect(decodedUpdate, equals(updateReq));
    });
  });

  group('validateMenuItemInput & validatePackRuleInput', () {
    const validFixedRule = PackRuleInput(
      componentName: 'Full Chafing Tray',
      zone: PackZone.hot,
      prepHorizon: PackPrepHorizon.dayOf,
      quantityMode: PackQuantityMode.fixed,
      quantity: 1,
      unitLabel: 'tray',
    );

    const validPerUnitRule = PackRuleInput(
      componentName: 'Bannock Roll',
      zone: PackZone.dry,
      prepHorizon: PackPrepHorizon.dayOf,
      quantityMode: PackQuantityMode.perUnit,
      quantity: 1,
      unitLabel: 'roll',
    );

    const validRatioRule = PackRuleInput(
      componentName: 'Serving Tongs',
      zone: PackZone.dry,
      prepHorizon: PackPrepHorizon.advance,
      quantityMode: PackQuantityMode.ratio,
      quantity: 1,
      ratioDivisor: 15,
      unitLabel: 'tongs',
    );

    const validWeightRule = PackRuleInput(
      componentName: 'Cutlery Set',
      zone: PackZone.dry,
      prepHorizon: PackPrepHorizon.advance,
      quantityMode: PackQuantityMode.weightPerUnit,
      weightPerUnit: 18,
      unitLabel: 'g',
    );

    test('accepts valid Menu Item with all four Pack Rule quantity modes', () {
      final error = validateMenuItemInput(
        name: 'Bison Stew Buffet',
        defaultColdLeadMinutes: 60,
        defaultHotLeadMinutes: 30,
        packRules: const <PackRuleInput>[
          validFixedRule,
          validPerUnitRule,
          validRatioRule,
          validWeightRule,
        ],
      );
      expect(error, isNull);
    });

    test('rejects blank name, non-positive lead times, and empty rules', () {
      expect(
        validateMenuItemInput(
          name: '   ',
          packRules: const <PackRuleInput>[validFixedRule],
        ),
        isNotNull,
      );
      expect(
        validateMenuItemInput(
          name: 'Soup',
          defaultColdLeadMinutes: 0,
          packRules: const <PackRuleInput>[validFixedRule],
        ),
        isNotNull,
      );
      expect(
        validateMenuItemInput(
          name: 'Soup',
          defaultHotLeadMinutes: -10,
          packRules: const <PackRuleInput>[validFixedRule],
        ),
        isNotNull,
      );
      expect(
        validateMenuItemInput(
          name: 'Soup',
          packRules: const <PackRuleInput>[],
        ),
        isNotNull,
      );
    });

    test('enforces PackRule quantity_mode invariants strictly', () {
      // Blank componentName / unitLabel
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: ' ',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.fixed,
            quantity: 1,
            unitLabel: 'tray',
          ),
        ),
        isNotNull,
      );
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Tray',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.fixed,
            quantity: 1,
            unitLabel: '',
          ),
        ),
        isNotNull,
      );

      // fixed / per_unit reject missing or <= 0 quantity, or
      // ratioDivisor / weightPerUnit
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Tray',
            zone: PackZone.hot,
            prepHorizon: PackPrepHorizon.dayOf,
            quantityMode: PackQuantityMode.fixed,
            quantity: 0,
            unitLabel: 'tray',
          ),
        ),
        isNotNull,
      );
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Tray',
            zone: PackZone.hot,
            prepHorizon: PackPrepHorizon.dayOf,
            quantityMode: PackQuantityMode.perUnit,
            quantity: 1,
            ratioDivisor: 10,
            unitLabel: 'tray',
          ),
        ),
        isNotNull,
      );

      // ratio requires quantity > 0 AND ratioDivisor > 0, and rejects
      // weightPerUnit
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Tongs',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.ratio,
            quantity: 1,
            unitLabel: 'tongs',
          ),
        ),
        isNotNull,
      );
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Tongs',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.ratio,
            quantity: 1,
            ratioDivisor: 0,
            unitLabel: 'tongs',
          ),
        ),
        isNotNull,
      );
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Tongs',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.ratio,
            quantity: 1,
            ratioDivisor: 15,
            weightPerUnit: 5,
            unitLabel: 'tongs',
          ),
        ),
        isNotNull,
      );

      // weight_per_unit requires weightPerUnit > 0 and rejects
      // quantity / ratioDivisor
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Cutlery',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.weightPerUnit,
            unitLabel: 'g',
          ),
        ),
        isNotNull,
      );
      expect(
        validatePackRuleInput(
          const PackRuleInput(
            componentName: 'Cutlery',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.weightPerUnit,
            quantity: 1,
            weightPerUnit: 18,
            unitLabel: 'g',
          ),
        ),
        isNotNull,
      );
    });
  });
}
