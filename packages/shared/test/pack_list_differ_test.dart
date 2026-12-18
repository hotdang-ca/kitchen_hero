import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  const calculator = PackRuleCalculator();
  const differ = PackListDiffer();
  final now = DateTime.utc(2026, 12, 18, 12);

  PackItem buildExistingItem({
    required String id,
    required CalculatedPackItem calculated,
    int sortOrder = 0,
    PackItemStatus status = PackItemStatus.pending,
    String? updatedByStaffId,
    String? updatedByStationId,
    bool removedAcknowledged = false,
  }) {
    return PackItem(
      id: id,
      sortOrder: sortOrder,
      sourceKey: calculated.sourceKey,
      componentName: calculated.componentName,
      zone: calculated.zone,
      prepHorizon: calculated.prepHorizon,
      quantity: calculated.quantity,
      unitLabel: calculated.unitLabel,
      labelTemplate: calculated.labelTemplate,
      packNotes: calculated.packNotes,
      dietaryTags: calculated.dietaryTags,
      lineSpecialInstructions: calculated.lineSpecialInstructions,
      status: status,
      isAdHoc: false,
      removedAcknowledged: removedAcknowledged,
      updatedByStaffId: updatedByStaffId,
      updatedByStationId: updatedByStationId,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
  }

  group('PackListDiffer', () {
    test(
        'preserves unchanged completed items and attribution while reopening '
        'changed items with previousQuantity and +180g delta', () {
      const cutleryRule = PackRuleInput(
        componentName: 'Cutlery Set',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.weightPerUnit,
        weightPerUnit: 18,
        unitLabel: 'g',
      );
      const tongsRule = PackRuleInput(
        componentName: 'Serving Tongs',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.fixed,
        quantity: 2,
        unitLabel: 'tongs',
      );

      final initialCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[cutleryRule, tongsRule],
        sampleQuantity: 25,
      );
      final existing = <PackItem>[
        buildExistingItem(
          id: 'item-cutlery',
          calculated: initialCalc[0],
          status: PackItemStatus.packed,
          updatedByStaffId: 'staff-1',
          updatedByStationId: 'station-1',
        ),
        buildExistingItem(
          id: 'item-tongs',
          calculated: initialCalc[1],
          sortOrder: 1,
          status: PackItemStatus.packed,
          updatedByStaffId: 'staff-1',
          updatedByStationId: 'station-1',
        ),
      ];

      final nextCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[cutleryRule, tongsRule],
        sampleQuantity: 35,
      );

      final diff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.inPrep,
      );

      expect(diff.hasChanges, isTrue);
      expect(diff.addedItems, isEmpty);
      expect(diff.deletedItemIds, isEmpty);

      // Tongs unchanged -> preserved with packed status and attribution.
      expect(diff.preservedItems, hasLength(1));
      expect(diff.preservedItems.single.existing.id, 'item-tongs');
      expect(diff.preservedItems.single.existing.status, PackItemStatus.packed);
      expect(diff.preservedItems.single.existing.updatedByStaffId, 'staff-1');
      expect(
        diff.preservedItems.single.existing.updatedByStationId,
        'station-1',
      );

      // Cutlery changed 450g -> 630g (+180g) -> reopened to needs_update.
      expect(diff.updatedItems, hasLength(1));
      final updated = diff.updatedItems.single;
      expect(updated.existingId, 'item-cutlery');
      expect(updated.status, PackItemStatus.needsUpdate);
      expect(updated.quantity, 630);
      expect(updated.previousQuantity, 450);
      expect(updated.deltaQuantity, 180);
      expect(updated.removedAcknowledged, isFalse);

      final materialized = PackItem(
        id: updated.existingId,
        sortOrder: updated.sortOrder,
        sourceKey: updated.sourceKey,
        componentName: updated.componentName,
        zone: updated.zone,
        prepHorizon: updated.prepHorizon,
        quantity: updated.quantity,
        unitLabel: updated.unitLabel,
        status: updated.status,
        isAdHoc: false,
        previousQuantity: updated.previousQuantity,
        deltaQuantity: updated.deltaQuantity,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      expect(materialized.formattedDeltaBadge, 'Was 450g → Now 630g (+180g)');
    });

    test(
        'reopens item to needs_update with previousSummary on dietary/note edit',
        () {
      const trayRule = PackRuleInput(
        componentName: 'Bannock Tray',
        zone: PackZone.hot,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.fixed,
        quantity: 1,
        unitLabel: 'tray',
      );

      final initialCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[trayRule],
        sampleQuantity: 10,
      );
      final existing = <PackItem>[
        buildExistingItem(
          id: 'item-tray',
          calculated: initialCalc.single,
          status: PackItemStatus.packed,
        ),
      ];

      final nextCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[trayRule],
        sampleQuantity: 10,
        dietaryTags: const <String>['Gluten-Free'],
        lineSpecialInstructions: 'Wrap separately',
      );

      final diff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.inPrep,
      );

      expect(diff.hasChanges, isTrue);
      expect(diff.addedItems, isEmpty);
      expect(diff.deletedItemIds, isEmpty);
      expect(diff.updatedItems, hasLength(1));

      final updated = diff.updatedItems.single;
      expect(updated.existingId, 'item-tray');
      expect(updated.status, PackItemStatus.needsUpdate);
      expect(updated.sourceKey, nextCalc.single.sourceKey);
      expect(updated.dietaryTags, const <String>['Gluten-Free']);
      expect(updated.lineSpecialInstructions, 'Wrap separately');
      expect(updated.previousQuantity, 1);
      expect(updated.deltaQuantity, 0);
      expect(updated.previousSummary, isNotNull);
      expect(updated.previousSummary, contains('Dietary'));
    });

    test(
        'preserves standard item while flagging newly added allergen-isolated '
        'item as mid-flight NEW addition', () {
      const trayRule = PackRuleInput(
        componentName: 'Bannock Tray',
        zone: PackZone.hot,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 1,
        unitLabel: 'tray',
      );

      final initialCalc = calculator.calculate(const <PackCalculationLine>[
        PackCalculationLine(
          orderLineQuantity: 2,
          packRules: <PackRuleInput>[trayRule],
        ),
      ]);
      final existing = <PackItem>[
        buildExistingItem(
          id: 'item-std',
          calculated: initialCalc.single,
          status: PackItemStatus.packed,
        ),
      ];

      final nextCalc = calculator.calculate(const <PackCalculationLine>[
        PackCalculationLine(
          orderLineQuantity: 2,
          packRules: <PackRuleInput>[trayRule],
        ),
        PackCalculationLine(
          orderLineQuantity: 1,
          packRules: <PackRuleInput>[trayRule],
          dietaryTags: <String>['Gluten-Free'],
        ),
      ]);

      final diff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.inPrep,
      );

      expect(diff.preservedItems, hasLength(1));
      expect(diff.preservedItems.single.existing.id, 'item-std');
      expect(diff.updatedItems, isEmpty);
      expect(diff.addedItems, hasLength(1));
      expect(diff.addedItems.single.isMidFlightAddition, isTrue);
      expect(diff.addedItems.single.calculated.dietaryTags, <String>[
        'Gluten-Free',
      ]);
    });

    test(
        'marks removed items as removed (unacknowledged) on in_prep and packed '
        'orders, and prunes them on scheduled/draft orders', () {
      const soupRule = PackRuleInput(
        componentName: 'Wild Rice Soup',
        zone: PackZone.hot,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.fixed,
        quantity: 2,
        unitLabel: 'cambros',
      );
      const saladRule = PackRuleInput(
        componentName: 'Berry Salad',
        zone: PackZone.cold,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.fixed,
        quantity: 1,
        unitLabel: 'bowl',
      );

      final initialCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[soupRule, saladRule],
        sampleQuantity: 10,
      );
      final existing = <PackItem>[
        buildExistingItem(id: 'item-soup', calculated: initialCalc[0]),
        buildExistingItem(
          id: 'item-salad',
          calculated: initialCalc[1],
          sortOrder: 1,
          status: PackItemStatus.packed,
        ),
      ];
      final nextCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[soupRule],
        sampleQuantity: 10,
      );

      // in_prep -> transitions removed item to removed, unacknowledged.
      final inPrepDiff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.inPrep,
      );
      expect(inPrepDiff.deletedItemIds, isEmpty);
      expect(inPrepDiff.updatedItems, hasLength(1));
      expect(inPrepDiff.updatedItems.single.existingId, 'item-salad');
      expect(inPrepDiff.updatedItems.single.status, PackItemStatus.removed);
      expect(inPrepDiff.updatedItems.single.removedAcknowledged, isFalse);

      // packed (reopened) -> also transitions removed item to status=removed.
      final packedDiff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.packed,
      );
      expect(packedDiff.deletedItemIds, isEmpty);
      expect(packedDiff.updatedItems.single.status, PackItemStatus.removed);

      // scheduled -> cleanly prunes unstarted removed item.
      final scheduledDiff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.scheduled,
      );
      expect(scheduledDiff.updatedItems, isEmpty);
      expect(scheduledDiff.deletedItemIds, const <String>['item-salad']);
    });

    test('preserves ad-hoc Pack Items and already-acknowledged removed items',
        () {
      const soupRule = PackRuleInput(
        componentName: 'Wild Rice Soup',
        zone: PackZone.hot,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.fixed,
        quantity: 2,
        unitLabel: 'cambros',
      );
      const saladRule = PackRuleInput(
        componentName: 'Berry Salad',
        zone: PackZone.cold,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.fixed,
        quantity: 1,
        unitLabel: 'bowl',
      );

      final initialCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[soupRule, saladRule],
        sampleQuantity: 10,
      );
      final adHocItem = PackItem(
        id: 'item-adhoc',
        sortOrder: 2,
        componentName: 'Birthday Candles',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantity: 1,
        unitLabel: 'pack',
        status: PackItemStatus.packed,
        isAdHoc: true,
        updatedByStaffId: 'staff-2',
        createdAtUtc: now,
        updatedAtUtc: now,
      );

      final existing = <PackItem>[
        buildExistingItem(id: 'item-soup', calculated: initialCalc[0]),
        buildExistingItem(
          id: 'item-salad',
          calculated: initialCalc[1],
          sortOrder: 1,
          status: PackItemStatus.removed,
          removedAcknowledged: true,
        ),
        adHocItem,
      ];

      final nextCalc = calculator.previewForRules(
        packRules: const <PackRuleInput>[soupRule],
        sampleQuantity: 10,
      );

      final diff = differ.diff(
        existingItems: existing,
        calculatedItems: nextCalc,
        orderStatus: CateringOrderStatus.inPrep,
      );

      expect(diff.hasChanges, isFalse);
      expect(diff.updatedItems, isEmpty);
      expect(diff.addedItems, isEmpty);
      expect(diff.deletedItemIds, isEmpty);
      expect(
        diff.preservedItems.map((p) => p.existing.id),
        containsAll(<String>['item-soup', 'item-salad', 'item-adhoc']),
      );
    });
  });
}
