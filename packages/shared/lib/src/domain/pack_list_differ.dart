import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/menu_catalog_contracts.dart';
import 'package:kitchen_hero_shared/src/domain/pack_rule_calculator.dart';
import 'package:meta/meta.dart';

/// Existing Pack Item preserved untouched during a mid-flight order edit.
@immutable
class PackItemPreservedAction {
  const PackItemPreservedAction({
    required this.existing,
    required this.sortOrder,
  });

  final PackItem existing;
  final int sortOrder;
}

/// Existing Pack Item mutated during a mid-flight order edit (either reopened
/// to `needs_update` with quantity/metadata deltas, or transitioned to
/// `removed` with `removedAcknowledged = false`).
@immutable
class PackItemUpdateAction {
  const PackItemUpdateAction({
    required this.existingId,
    required this.sortOrder,
    required this.sourceKey,
    required this.componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantity,
    required this.unitLabel,
    required this.dietaryTags,
    required this.status,
    required this.isMidFlightAddition,
    required this.removedAcknowledged,
    this.labelTemplate,
    this.packNotes,
    this.lineSpecialInstructions,
    this.previousQuantity,
    this.deltaQuantity,
    this.previousSummary,
  });

  final String existingId;
  final int sortOrder;
  final String? sourceKey;
  final String componentName;
  final PackZone zone;
  final PackPrepHorizon prepHorizon;
  final double quantity;
  final String unitLabel;
  final String? labelTemplate;
  final String? packNotes;
  final List<String> dietaryTags;
  final String? lineSpecialInstructions;
  final PackItemStatus status;
  final double? previousQuantity;
  final double? deltaQuantity;
  final String? previousSummary;
  final bool isMidFlightAddition;
  final bool removedAcknowledged;
}

/// Newly calculated Pack Item inserted during a mid-flight order edit.
@immutable
class PackItemAddAction {
  const PackItemAddAction({
    required this.calculated,
    required this.sortOrder,
    required this.isMidFlightAddition,
  });

  final CalculatedPackItem calculated;
  final int sortOrder;
  final bool isMidFlightAddition;
}

/// Deterministic diff result produced by [PackListDiffer].
@immutable
class PackListDiffResult {
  const PackListDiffResult({
    required this.preservedItems,
    required this.updatedItems,
    required this.addedItems,
    required this.deletedItemIds,
  });

  final List<PackItemPreservedAction> preservedItems;
  final List<PackItemUpdateAction> updatedItems;
  final List<PackItemAddAction> addedItems;
  final List<String> deletedItemIds;

  bool get hasChanges =>
      updatedItems.isNotEmpty ||
      addedItems.isNotEmpty ||
      deletedItemIds.isNotEmpty;

  int get changedCount => updatedItems
      .where((item) => item.status == PackItemStatus.needsUpdate)
      .length;

  int get addedCount => addedItems.length;

  int get removedCount =>
      updatedItems
          .where((item) => item.status == PackItemStatus.removed)
          .length +
      deletedItemIds.length;
}

/// Pure-Dart domain differ that compares existing persisted [PackItem]s against
/// newly computed [CalculatedPackItem]s on a Catering Order edit.
///
/// - Preserves unchanged items (and their completion state + attribution).
/// - Reopens changed items to [PackItemStatus.needsUpdate] with stored
///   `previousQuantity` and `deltaQuantity` (and `previousSummary` for
///   dietary/label/note changes).
/// - Flags newly introduced items as [PackItemStatus.pending] with
///   `isMidFlightAddition = true`.
/// - Marks removed rule-generated items as [PackItemStatus.removed]
///   (`removedAcknowledged = false`) when the order is `in_prep` or reopened
///   from `packed`, or cleanly prunes them on `draft`/`scheduled` orders.
/// - Preserves all ad-hoc Pack Items (`isAdHoc = true`) untouched.
class PackListDiffer {
  const PackListDiffer();

  PackListDiffResult diff({
    required List<PackItem> existingItems,
    required List<CalculatedPackItem> calculatedItems,
    required CateringOrderStatus orderStatus,
  }) {
    final preserveRemovedForAcknowledgment =
        orderStatus == CateringOrderStatus.inPrep ||
            orderStatus == CateringOrderStatus.packed;

    final adHocItems = <PackItem>[];
    final ruleItems = <PackItem>[];
    for (final item in existingItems) {
      if (item.isAdHoc) {
        adHocItems.add(item);
      } else {
        ruleItems.add(item);
      }
    }

    // Pass 1: exact source_key matches.
    final ruleBySourceKey = <String, PackItem>{};
    for (final item in ruleItems) {
      final key = item.sourceKey;
      if (key != null && !ruleBySourceKey.containsKey(key)) {
        ruleBySourceKey[key] = item;
      }
    }

    final matchedExistingByCalcIndex = <int, PackItem>{};
    final matchedExistingIds = <String>{};

    for (var i = 0; i < calculatedItems.length; i++) {
      final calc = calculatedItems[i];
      final existing = ruleBySourceKey[calc.sourceKey];
      if (existing != null && matchedExistingIds.add(existing.id)) {
        matchedExistingByCalcIndex[i] = existing;
      }
    }

    // Pass 2: unique 1-to-1 base-identity matches for metadata-only edits
    // (dietary tags, line instructions, label template, or pack notes changed
    // on the same component).
    final unmatchedExistingByBase = <String, List<PackItem>>{};
    for (final item in ruleItems) {
      if (matchedExistingIds.contains(item.id)) continue;
      if (item.status == PackItemStatus.removed) continue;
      final baseKey = _baseIdentityKey(
        componentName: item.componentName,
        zone: item.zone,
        prepHorizon: item.prepHorizon,
        unitLabel: item.unitLabel,
      );
      unmatchedExistingByBase
          .putIfAbsent(baseKey, () => <PackItem>[])
          .add(item);
    }

    final unmatchedCalcByBase = <String, List<int>>{};
    for (var i = 0; i < calculatedItems.length; i++) {
      if (matchedExistingByCalcIndex.containsKey(i)) continue;
      final calc = calculatedItems[i];
      final baseKey = _baseIdentityKey(
        componentName: calc.componentName,
        zone: calc.zone,
        prepHorizon: calc.prepHorizon,
        unitLabel: calc.unitLabel,
      );
      unmatchedCalcByBase.putIfAbsent(baseKey, () => <int>[]).add(i);
    }

    for (final entry in unmatchedCalcByBase.entries) {
      final calcIndices = entry.value;
      final existingCandidates = unmatchedExistingByBase[entry.key];
      if (calcIndices.length == 1 &&
          existingCandidates != null &&
          existingCandidates.length == 1) {
        final calcIndex = calcIndices.single;
        final existing = existingCandidates.single;
        if (matchedExistingIds.add(existing.id)) {
          matchedExistingByCalcIndex[calcIndex] = existing;
        }
      }
    }

    final preservedItems = <PackItemPreservedAction>[];
    final updatedItems = <PackItemUpdateAction>[];
    final addedItems = <PackItemAddAction>[];
    final deletedItemIds = <String>[];

    var nextSortOrder = 0;

    // Emit calculated items in deterministic calculator order.
    for (var i = 0; i < calculatedItems.length; i++) {
      final calc = calculatedItems[i];
      final existing = matchedExistingByCalcIndex[i];
      final sortOrder = nextSortOrder++;

      if (existing == null) {
        addedItems.add(
          PackItemAddAction(
            calculated: calc,
            sortOrder: sortOrder,
            isMidFlightAddition: true,
          ),
        );
        continue;
      }

      if (existing.status == PackItemStatus.removed) {
        updatedItems.add(
          PackItemUpdateAction(
            existingId: existing.id,
            sortOrder: sortOrder,
            sourceKey: calc.sourceKey,
            componentName: calc.componentName,
            zone: calc.zone,
            prepHorizon: calc.prepHorizon,
            quantity: calc.quantity,
            unitLabel: calc.unitLabel,
            labelTemplate: calc.labelTemplate,
            packNotes: calc.packNotes,
            dietaryTags: calc.dietaryTags,
            lineSpecialInstructions: calc.lineSpecialInstructions,
            status: PackItemStatus.needsUpdate,
            previousQuantity: 0,
            deltaQuantity: calc.quantity,
            previousSummary: 'Previously removed',
            isMidFlightAddition: false,
            removedAcknowledged: false,
          ),
        );
        continue;
      }

      final quantityChanged = (calc.quantity - existing.quantity).abs() > 1e-9;
      final metadataSummary = _buildMetadataDiffSummary(existing, calc);
      final metadataChanged = metadataSummary != null;

      if (quantityChanged || metadataChanged) {
        updatedItems.add(
          PackItemUpdateAction(
            existingId: existing.id,
            sortOrder: sortOrder,
            sourceKey: calc.sourceKey,
            componentName: calc.componentName,
            zone: calc.zone,
            prepHorizon: calc.prepHorizon,
            quantity: calc.quantity,
            unitLabel: calc.unitLabel,
            labelTemplate: calc.labelTemplate,
            packNotes: calc.packNotes,
            dietaryTags: calc.dietaryTags,
            lineSpecialInstructions: calc.lineSpecialInstructions,
            status: PackItemStatus.needsUpdate,
            previousQuantity: existing.quantity,
            deltaQuantity: _roundQuantity(calc.quantity - existing.quantity),
            previousSummary: metadataSummary,
            isMidFlightAddition: existing.isMidFlightAddition,
            removedAcknowledged: false,
          ),
        );
      } else {
        preservedItems.add(
          PackItemPreservedAction(
            existing: existing,
            sortOrder: sortOrder,
          ),
        );
      }
    }

    // Handle unmatched existing rule-generated items (removed from order).
    for (final existing in ruleItems) {
      if (matchedExistingIds.contains(existing.id)) continue;

      if (!preserveRemovedForAcknowledgment) {
        deletedItemIds.add(existing.id);
        continue;
      }

      final sortOrder = nextSortOrder++;
      if (existing.status == PackItemStatus.removed) {
        // Already removed on an earlier edit; preserve acknowledgment state.
        preservedItems.add(
          PackItemPreservedAction(
            existing: existing,
            sortOrder: sortOrder,
          ),
        );
      } else {
        updatedItems.add(
          PackItemUpdateAction(
            existingId: existing.id,
            sortOrder: sortOrder,
            sourceKey: existing.sourceKey,
            componentName: existing.componentName,
            zone: existing.zone,
            prepHorizon: existing.prepHorizon,
            quantity: existing.quantity,
            unitLabel: existing.unitLabel,
            labelTemplate: existing.labelTemplate,
            packNotes: existing.packNotes,
            dietaryTags: existing.dietaryTags,
            lineSpecialInstructions: existing.lineSpecialInstructions,
            status: PackItemStatus.removed,
            previousQuantity: existing.previousQuantity,
            deltaQuantity: existing.deltaQuantity,
            previousSummary: existing.previousSummary,
            isMidFlightAddition: existing.isMidFlightAddition,
            removedAcknowledged: false,
          ),
        );
      }
    }

    // Always preserve ad-hoc Pack Items untouched after rule-generated items.
    for (final adHoc in adHocItems) {
      preservedItems.add(
        PackItemPreservedAction(
          existing: adHoc,
          sortOrder: nextSortOrder++,
        ),
      );
    }

    return PackListDiffResult(
      preservedItems: List<PackItemPreservedAction>.unmodifiable(
        preservedItems,
      ),
      updatedItems: List<PackItemUpdateAction>.unmodifiable(updatedItems),
      addedItems: List<PackItemAddAction>.unmodifiable(addedItems),
      deletedItemIds: List<String>.unmodifiable(deletedItemIds),
    );
  }
}

final RegExp _whitespacePattern = RegExp(r'\s+');

String _normalizeBasePart(String value) =>
    value.trim().replaceAll(_whitespacePattern, ' ').toLowerCase();

String _baseIdentityKey({
  required String componentName,
  required PackZone zone,
  required PackPrepHorizon prepHorizon,
  required String unitLabel,
}) {
  final parts = <String>[
    _normalizeBasePart(componentName),
    zone.wireValue,
    prepHorizon.wireValue,
    _normalizeBasePart(unitLabel),
  ];
  return parts.map((p) => '${p.length}:$p').join('|');
}

String? _buildMetadataDiffSummary(
  PackItem existing,
  CalculatedPackItem calc,
) {
  final changes = <String>[];

  final prevTags = _normalizeComparableTags(existing.dietaryTags);
  final nextTags = _normalizeComparableTags(calc.dietaryTags);
  if (!_stringListEquals(prevTags, nextTags)) {
    final prevLabel =
        existing.dietaryTags.isEmpty ? 'None' : existing.dietaryTags.join(', ');
    final nextLabel =
        calc.dietaryTags.isEmpty ? 'None' : calc.dietaryTags.join(', ');
    changes.add('Dietary: $prevLabel → $nextLabel');
  }

  final prevInstructions = _normalizeComparableText(
    existing.lineSpecialInstructions,
  );
  final nextInstructions = _normalizeComparableText(
    calc.lineSpecialInstructions,
  );
  if (prevInstructions != nextInstructions) {
    final prevLabel = existing.lineSpecialInstructions ?? 'None';
    final nextLabel = calc.lineSpecialInstructions ?? 'None';
    changes.add('Instructions: $prevLabel → $nextLabel');
  }

  final prevLabelTemplate = _normalizeComparableText(existing.labelTemplate);
  final nextLabelTemplate = _normalizeComparableText(calc.labelTemplate);
  if (prevLabelTemplate != nextLabelTemplate) {
    changes.add('Label updated');
  }

  final prevPackNotes = _normalizeComparableText(existing.packNotes);
  final nextPackNotes = _normalizeComparableText(calc.packNotes);
  if (prevPackNotes != nextPackNotes) {
    changes.add('Pack notes updated');
  }

  return changes.isEmpty ? null : changes.join('; ');
}

List<String> _normalizeComparableTags(List<String> tags) {
  final normalized = tags
      .map(_normalizeBasePart)
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList(growable: false)
    ..sort();
  return normalized;
}

String _normalizeComparableText(String? value) {
  if (value == null) return '';
  return _normalizeBasePart(value);
}

double _roundQuantity(double value) => (value * 10000).round() / 10000;

bool _stringListEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
