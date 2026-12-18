import 'package:kitchen_hero_shared/src/contracts/menu_catalog_contracts.dart';
import 'package:meta/meta.dart';

/// Input line fed into [PackRuleCalculator] representing one ordered Menu Item
/// line (with its attached Pack Rules, quantity, and optional line-specific
/// dietary tags and special instructions).
@immutable
class PackCalculationLine {
  const PackCalculationLine({
    required this.orderLineQuantity,
    required this.packRules,
    this.dietaryTags = const <String>[],
    this.lineSpecialInstructions,
  });

  final int orderLineQuantity;
  final List<PackRuleInput> packRules;
  final List<String> dietaryTags;
  final String? lineSpecialInstructions;
}

/// Deterministic Pack Item output calculated by [PackRuleCalculator].
@immutable
class CalculatedPackItem {
  const CalculatedPackItem({
    required this.sourceKey,
    required this.componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantity,
    required this.unitLabel,
    required this.dietaryTags,
    this.labelTemplate,
    this.packNotes,
    this.lineSpecialInstructions,
  });

  final String sourceKey;
  final String componentName;
  final PackZone zone;
  final PackPrepHorizon prepHorizon;
  final double quantity;
  final String unitLabel;
  final String? labelTemplate;
  final String? packNotes;
  final List<String> dietaryTags;
  final String? lineSpecialInstructions;

  /// Human-readable quantity + unit label (e.g., `450g`, `2 tongs`).
  String get formattedQuantity => formatPackQuantity(quantity, unitLabel);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CalculatedPackItem &&
        other.sourceKey == sourceKey &&
        other.componentName == componentName &&
        other.zone == zone &&
        other.prepHorizon == prepHorizon &&
        other.quantity == quantity &&
        other.unitLabel == unitLabel &&
        other.labelTemplate == labelTemplate &&
        other.packNotes == packNotes &&
        _stringListEquals(other.dietaryTags, dietaryTags) &&
        other.lineSpecialInstructions == lineSpecialInstructions;
  }

  @override
  int get hashCode => Object.hash(
        sourceKey,
        componentName,
        zone,
        prepHorizon,
        quantity,
        unitLabel,
        labelTemplate,
        packNotes,
        Object.hashAll(dietaryTags),
        lineSpecialInstructions,
      );
}

/// Pure-Dart domain calculator that expands Menu Item order lines across all
/// four [PackQuantityMode] formulas and consolidates identical Pack Rule
/// outputs while preserving allergen and line-instruction isolation.
class PackRuleCalculator {
  const PackRuleCalculator();

  /// Convenience preview for a single Menu Item's [packRules] at
  /// [sampleQuantity] (e.g., in the Admin Catalog builder).
  List<CalculatedPackItem> previewForRules({
    required List<PackRuleInput> packRules,
    required int sampleQuantity,
    List<String> dietaryTags = const <String>[],
    String? lineSpecialInstructions,
  }) {
    return calculate(
      <PackCalculationLine>[
        PackCalculationLine(
          orderLineQuantity: sampleQuantity,
          packRules: packRules,
          dietaryTags: dietaryTags,
          lineSpecialInstructions: lineSpecialInstructions,
        ),
      ],
    );
  }

  /// Expands all [lines] into consolidated [CalculatedPackItem]s in
  /// deterministic insertion order.
  List<CalculatedPackItem> calculate(List<PackCalculationLine> lines) {
    final buckets = <String, _PackAccumulator>{};

    for (final line in lines) {
      if (line.orderLineQuantity <= 0) {
        throw ArgumentError.value(
          line.orderLineQuantity,
          'orderLineQuantity',
          'Order line quantity must be greater than zero.',
        );
      }

      final normalizedTags = _normalizeDietaryTags(line.dietaryTags);
      final normalizedInstructions =
          _normalizeOptionalText(line.lineSpecialInstructions);

      for (final rule in line.packRules) {
        final validationError = validatePackRuleInput(rule);
        if (validationError != null) {
          throw ArgumentError(validationError);
        }

        final computedQty = _roundQuantity(
          _computeRuleQuantity(rule, line.orderLineQuantity),
        );
        final sourceKey = buildSourceKey(
          componentName: rule.componentName,
          zone: rule.zone,
          prepHorizon: rule.prepHorizon,
          unitLabel: rule.unitLabel,
          labelTemplate: rule.labelTemplate,
          packNotes: rule.packNotes,
          dietaryTags: normalizedTags.display,
          lineSpecialInstructions: normalizedInstructions.display,
        );

        final existing = buckets[sourceKey];
        if (existing != null) {
          existing.quantity = _roundQuantity(existing.quantity + computedQty);
        } else {
          buckets[sourceKey] = _PackAccumulator(
            sourceKey: sourceKey,
            componentName: _collapseWhitespace(rule.componentName),
            zone: rule.zone,
            prepHorizon: rule.prepHorizon,
            quantity: computedQty,
            unitLabel: _collapseWhitespace(rule.unitLabel),
            labelTemplate: _normalizeOptionalText(rule.labelTemplate).display,
            packNotes: _normalizeOptionalText(rule.packNotes).display,
            dietaryTags: normalizedTags.display,
            lineSpecialInstructions: normalizedInstructions.display,
          );
        }
      }
    }

    return buckets.values
        .map((acc) => acc.toCalculatedPackItem())
        .toList(growable: false);
  }

  /// Computes the deterministic consolidation key for a rule-generated Pack
  /// Item.
  String buildSourceKey({
    required String componentName,
    required PackZone zone,
    required PackPrepHorizon prepHorizon,
    required String unitLabel,
    String? labelTemplate,
    String? packNotes,
    List<String> dietaryTags = const <String>[],
    String? lineSpecialInstructions,
  }) {
    final normalizedComponent = _normalizeKeyPart(componentName);
    final normalizedUnit = _normalizeKeyPart(unitLabel);
    final normalizedLabel = _normalizeKeyPart(labelTemplate ?? '');
    final normalizedNotes = _normalizeKeyPart(packNotes ?? '');
    final normalizedTags = _normalizeDietaryTags(dietaryTags).keyParts;
    final normalizedInstructions =
        _normalizeKeyPart(lineSpecialInstructions ?? '');

    final encodedTags =
        normalizedTags.map((tag) => '${tag.length}:$tag').join(',');

    final parts = <String>[
      normalizedComponent,
      zone.wireValue,
      prepHorizon.wireValue,
      normalizedUnit,
      normalizedLabel,
      normalizedNotes,
      encodedTags,
      normalizedInstructions,
    ];

    return parts.map((part) => '${part.length}:$part').join('|');
  }

  double _computeRuleQuantity(PackRuleInput rule, int orderLineQuantity) {
    return switch (rule.quantityMode) {
      PackQuantityMode.fixed => rule.quantity!,
      PackQuantityMode.perUnit => rule.quantity! * orderLineQuantity,
      PackQuantityMode.ratio =>
        (orderLineQuantity / rule.ratioDivisor!).ceil() * rule.quantity!,
      PackQuantityMode.weightPerUnit => rule.weightPerUnit! * orderLineQuantity,
    };
  }
}

/// Formats a numeric pack quantity and unit label cleanly (e.g. `450g`,
/// `1.5kg`, `2 tongs`).
String formatPackQuantity(double quantity, String unitLabel) {
  final rounded = _roundQuantity(quantity);
  final numericText = rounded == rounded.truncateToDouble()
      ? rounded.toInt().toString()
      : _trimTrailingZeros(rounded.toStringAsFixed(4));
  final trimmedUnit = unitLabel.trim();
  if (trimmedUnit.isEmpty) {
    return numericText;
  }
  const compactUnits = <String>{'g', 'kg', 'mg', 'ml', 'l', 'oz', 'lb'};
  if (compactUnits.contains(trimmedUnit.toLowerCase())) {
    return '$numericText$trimmedUnit';
  }
  return '$numericText $trimmedUnit';
}

class _PackAccumulator {
  _PackAccumulator({
    required this.sourceKey,
    required this.componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantity,
    required this.unitLabel,
    required this.labelTemplate,
    required this.packNotes,
    required this.dietaryTags,
    required this.lineSpecialInstructions,
  });

  final String sourceKey;
  final String componentName;
  final PackZone zone;
  final PackPrepHorizon prepHorizon;
  double quantity;
  final String unitLabel;
  final String? labelTemplate;
  final String? packNotes;
  final List<String> dietaryTags;
  final String? lineSpecialInstructions;

  CalculatedPackItem toCalculatedPackItem() {
    return CalculatedPackItem(
      sourceKey: sourceKey,
      componentName: componentName,
      zone: zone,
      prepHorizon: prepHorizon,
      quantity: quantity,
      unitLabel: unitLabel,
      labelTemplate: labelTemplate,
      packNotes: packNotes,
      dietaryTags: dietaryTags,
      lineSpecialInstructions: lineSpecialInstructions,
    );
  }
}

final RegExp _whitespacePattern = RegExp(r'\s+');

String _collapseWhitespace(String value) =>
    value.trim().replaceAll(_whitespacePattern, ' ');

String _normalizeKeyPart(String value) =>
    _collapseWhitespace(value).toLowerCase();

({String? display, String key}) _normalizeOptionalText(String? value) {
  if (value == null) return (display: null, key: '');
  final collapsed = _collapseWhitespace(value);
  if (collapsed.isEmpty) return (display: null, key: '');
  return (display: collapsed, key: collapsed.toLowerCase());
}

({List<String> display, List<String> keyParts}) _normalizeDietaryTags(
  List<String> tags,
) {
  final byKey = <String, String>{};
  for (final raw in tags) {
    final collapsed = _collapseWhitespace(raw);
    if (collapsed.isEmpty) continue;
    final key = collapsed.toLowerCase();
    byKey.putIfAbsent(key, () => collapsed);
  }
  final sortedKeys = byKey.keys.toList(growable: false)..sort();
  final display = sortedKeys.map((key) => byKey[key]!).toList(growable: false);
  return (display: display, keyParts: sortedKeys);
}

double _roundQuantity(double value) => (value * 10000).round() / 10000;

String _trimTrailingZeros(String formatted) {
  var end = formatted.length;
  while (end > 0 && formatted.codeUnitAt(end - 1) == 48 /* '0' */) {
    end--;
  }
  if (end > 0 && formatted.codeUnitAt(end - 1) == 46 /* '.' */) {
    end--;
  }
  return formatted.substring(0, end);
}

bool _stringListEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
