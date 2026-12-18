import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  const calculator = PackRuleCalculator();

  const fixedRule = PackRuleInput(
    componentName: 'Serving Ladle',
    zone: PackZone.dry,
    prepHorizon: PackPrepHorizon.advance,
    quantityMode: PackQuantityMode.fixed,
    quantity: 1,
    unitLabel: 'ladle',
  );

  const perUnitRule = PackRuleInput(
    componentName: 'Bannock Roll',
    zone: PackZone.dry,
    prepHorizon: PackPrepHorizon.dayOf,
    quantityMode: PackQuantityMode.perUnit,
    quantity: 2,
    unitLabel: 'rolls',
  );

  const ratioRule = PackRuleInput(
    componentName: 'Serving Tongs',
    zone: PackZone.dry,
    prepHorizon: PackPrepHorizon.advance,
    quantityMode: PackQuantityMode.ratio,
    quantity: 1,
    ratioDivisor: 15,
    unitLabel: 'tongs',
  );

  const weightRule = PackRuleInput(
    componentName: 'Cutlery Set',
    zone: PackZone.dry,
    prepHorizon: PackPrepHorizon.advance,
    quantityMode: PackQuantityMode.weightPerUnit,
    weightPerUnit: 18,
    unitLabel: 'g',
  );

  group('PackRuleCalculator quantity modes', () {
    test('expands fixed, per_unit, ratio, and weight_per_unit accurately', () {
      final result = calculator.calculate(
        const <PackCalculationLine>[
          PackCalculationLine(
            orderLineQuantity: 25,
            packRules: <PackRuleInput>[
              fixedRule,
              perUnitRule,
              ratioRule,
              weightRule,
            ],
          ),
        ],
      );

      expect(result, hasLength(4));

      // fixed: 1 regardless of 25 guests
      expect(result[0].componentName, 'Serving Ladle');
      expect(result[0].quantity, 1);
      expect(result[0].unitLabel, 'ladle');

      // per_unit: 2 * 25 = 50
      expect(result[1].componentName, 'Bannock Roll');
      expect(result[1].quantity, 50);
      expect(result[1].unitLabel, 'rolls');

      // ratio: ceil(25 / 15) * 1 = 2
      expect(result[2].componentName, 'Serving Tongs');
      expect(result[2].quantity, 2);
      expect(result[2].unitLabel, 'tongs');

      // weight_per_unit: 18 * 25 = 450
      expect(result[3].componentName, 'Cutlery Set');
      expect(result[3].quantity, 450);
      expect(result[3].unitLabel, 'g');
    });

    test('ratio handles exact multiples and non-unit quantities', () {
      const twoPerTen = PackRuleInput(
        componentName: 'Small Dressing Cup',
        zone: PackZone.cold,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.ratio,
        quantity: 2,
        ratioDivisor: 10,
        unitLabel: 'cups',
      );

      final exact = calculator.previewForRules(
        packRules: const <PackRuleInput>[twoPerTen],
        sampleQuantity: 20,
      );
      expect(exact.single.quantity, 4);

      final roundedUp = calculator.previewForRules(
        packRules: const <PackRuleInput>[twoPerTen],
        sampleQuantity: 21,
      );
      expect(roundedUp.single.quantity, 6);
    });

    test('throws ArgumentError when orderLineQuantity is <= 0', () {
      expect(
        () => calculator.previewForRules(
          packRules: const <PackRuleInput>[fixedRule],
          sampleQuantity: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('PackRuleCalculator consolidation & allergen isolation', () {
    test(
      'merges identical Pack Rule outputs when dietary tags and line '
      'instructions match (ignoring whitespace, casing, and tag order)',
      () {
        const cutleryA = PackRuleInput(
          componentName: 'Cutlery Set',
          zone: PackZone.dry,
          prepHorizon: PackPrepHorizon.advance,
          quantityMode: PackQuantityMode.weightPerUnit,
          weightPerUnit: 18,
          unitLabel: 'g',
          packNotes: 'Wrap tightly',
        );
        const cutleryB = PackRuleInput(
          componentName: '  cutlery   set ',
          zone: PackZone.dry,
          prepHorizon: PackPrepHorizon.advance,
          quantityMode: PackQuantityMode.weightPerUnit,
          weightPerUnit: 18,
          unitLabel: 'G',
          packNotes: 'wrap   tightly',
        );

        final items = calculator.calculate(
          const <PackCalculationLine>[
            PackCalculationLine(
              orderLineQuantity: 10,
              packRules: <PackRuleInput>[cutleryA],
              dietaryTags: <String>['Nut-Free', 'Gluten-Free'],
              lineSpecialInstructions: 'Keep sealed',
            ),
            PackCalculationLine(
              orderLineQuantity: 15,
              packRules: <PackRuleInput>[cutleryB],
              dietaryTags: <String>['gluten-free', 'nut-free'],
              lineSpecialInstructions: '  keep  sealed ',
            ),
          ],
        );

        expect(items, hasLength(1));
        expect(items.single.quantity, 450);
        expect(items.single.dietaryTags, <String>['Gluten-Free', 'Nut-Free']);
      },
    );

    test(
      'keeps Pack Items separate when dietary/allergen tags differ',
      () {
        final items = calculator.calculate(
          const <PackCalculationLine>[
            PackCalculationLine(
              orderLineQuantity: 20,
              packRules: <PackRuleInput>[perUnitRule],
            ),
            PackCalculationLine(
              orderLineQuantity: 5,
              packRules: <PackRuleInput>[perUnitRule],
              dietaryTags: <String>['Gluten-Free'],
            ),
          ],
        );

        expect(items, hasLength(2));
        expect(items[0].quantity, 40);
        expect(items[0].dietaryTags, isEmpty);
        expect(items[1].quantity, 10);
        expect(items[1].dietaryTags, <String>['Gluten-Free']);
        expect(items[0].sourceKey, isNot(equals(items[1].sourceKey)));
      },
    );

    test(
      'keeps Pack Items separate when line special instructions differ',
      () {
        final items = calculator.calculate(
          const <PackCalculationLine>[
            PackCalculationLine(
              orderLineQuantity: 10,
              packRules: <PackRuleInput>[perUnitRule],
              lineSpecialInstructions: 'No butter',
            ),
            PackCalculationLine(
              orderLineQuantity: 10,
              packRules: <PackRuleInput>[perUnitRule],
              lineSpecialInstructions: 'Extra butter on side',
            ),
          ],
        );

        expect(items, hasLength(2));
        expect(items[0].sourceKey, isNot(equals(items[1].sourceKey)));
        expect(items[0].lineSpecialInstructions, 'No butter');
        expect(items[1].lineSpecialInstructions, 'Extra butter on side');
      },
    );

    test('sourceKey prevents comma-containing dietary tag collisions', () {
      final singleTag = calculator.calculate(
        const <PackCalculationLine>[
          PackCalculationLine(
            orderLineQuantity: 5,
            packRules: <PackRuleInput>[perUnitRule],
            dietaryTags: <String>['a,b'],
          ),
        ],
      );
      final twoTags = calculator.calculate(
        const <PackCalculationLine>[
          PackCalculationLine(
            orderLineQuantity: 5,
            packRules: <PackRuleInput>[perUnitRule],
            dietaryTags: <String>['a', 'b'],
          ),
        ],
      );

      expect(
        singleTag.single.sourceKey,
        isNot(equals(twoTags.single.sourceKey)),
      );
    });

    test('sourceKey is deterministic across repeated invocations', () {
      final first = calculator.previewForRules(
        packRules: const <PackRuleInput>[weightRule, ratioRule],
        sampleQuantity: 25,
      );
      final second = calculator.previewForRules(
        packRules: const <PackRuleInput>[weightRule, ratioRule],
        sampleQuantity: 35,
      );

      expect(first[0].sourceKey, equals(second[0].sourceKey));
      expect(first[1].sourceKey, equals(second[1].sourceKey));
      expect(first[0].quantity, 450);
      expect(second[0].quantity, 630);
    });
  });

  group('formatPackQuantity', () {
    test('formats whole numbers, decimals, and unit labels cleanly', () {
      expect(formatPackQuantity(450, 'g'), '450g');
      expect(formatPackQuantity(1.5, 'kg'), '1.5kg');
      expect(formatPackQuantity(2, 'tongs'), '2 tongs');
      expect(formatPackQuantity(2.25, 'trays'), '2.25 trays');
    });
  });
}
