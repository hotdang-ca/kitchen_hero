import 'package:meta/meta.dart';

/// Base REST path for Menu Item catalog collection endpoints.
const String menuItemsPath = '/api/v1/catering/menu_items';

/// REST path for fetching or updating a single Menu Item.
String menuItemPath(String menuItemId) =>
    '$menuItemsPath/${Uri.encodeComponent(menuItemId)}';

/// REST path for deactivating (archiving) a Menu Item.
String menuItemDeactivatePath(String menuItemId) =>
    '${menuItemPath(menuItemId)}/deactivate';

/// REST path for reactivating a previously archived Menu Item.
String menuItemReactivatePath(String menuItemId) =>
    '${menuItemPath(menuItemId)}/reactivate';

/// Temperature zone for a Pack Rule or Pack Item.
enum PackZone {
  dry(wireValue: 'dry', displayName: 'Dry'),
  cold(wireValue: 'cold', displayName: 'Cold'),
  hot(wireValue: 'hot', displayName: 'Hot');

  const PackZone({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static PackZone? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final zone in PackZone.values) {
      if (zone.wireValue == normalized) {
        return zone;
      }
    }
    return null;
  }

  static PackZone fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown PackZone wire value: $value');
    }
    return parsed;
  }
}

/// Preparation horizon indicating whether a Pack Item can be prepped in
/// advance or must be prepped day-of.
enum PackPrepHorizon {
  advance(wireValue: 'advance', displayName: 'Advance'),
  dayOf(wireValue: 'day_of', displayName: 'Day-of');

  const PackPrepHorizon({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static PackPrepHorizon? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final horizon in PackPrepHorizon.values) {
      if (horizon.wireValue == normalized) {
        return horizon;
      }
    }
    return null;
  }

  static PackPrepHorizon fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown PackPrepHorizon wire value: $value');
    }
    return parsed;
  }
}

/// Quantity expansion mode for a Pack Rule attached to a Menu Item.
enum PackQuantityMode {
  fixed(wireValue: 'fixed', displayName: 'Fixed'),
  perUnit(wireValue: 'per_unit', displayName: 'Per unit'),
  ratio(wireValue: 'ratio', displayName: 'Ratio (1 per N)'),
  weightPerUnit(wireValue: 'weight_per_unit', displayName: 'Weight per unit');

  const PackQuantityMode({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static PackQuantityMode? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final mode in PackQuantityMode.values) {
      if (mode.wireValue == normalized) {
        return mode;
      }
    }
    return null;
  }

  static PackQuantityMode fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown PackQuantityMode wire value: $value');
    }
    return parsed;
  }
}

/// Validates a single [PackRuleInput] against its `quantityMode` invariants.
/// Returns a human-readable validation message or `null` when valid.
String? validatePackRuleInput(PackRuleInput rule, {int? position}) {
  final prefix = position == null ? 'Pack Rule' : 'Pack Rule #$position';

  if (rule.componentName.trim().isEmpty) {
    return '$prefix requires a componentName.';
  }
  if (rule.unitLabel.trim().isEmpty) {
    return '$prefix requires a unitLabel.';
  }

  switch (rule.quantityMode) {
    case PackQuantityMode.fixed:
    case PackQuantityMode.perUnit:
      final quantity = rule.quantity;
      if (quantity == null || !quantity.isFinite || quantity <= 0) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" requires a '
            'positive finite quantity.';
      }
      if (rule.ratioDivisor != null) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" must not '
            'specify ratioDivisor.';
      }
      if (rule.weightPerUnit != null) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" must not '
            'specify weightPerUnit.';
      }
    case PackQuantityMode.ratio:
      final quantity = rule.quantity;
      if (quantity == null || !quantity.isFinite || quantity <= 0) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" requires a '
            'positive finite quantity.';
      }
      final ratioDivisor = rule.ratioDivisor;
      if (ratioDivisor == null || ratioDivisor <= 0) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" requires a '
            'positive integer ratioDivisor.';
      }
      if (rule.weightPerUnit != null) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" must not '
            'specify weightPerUnit.';
      }
    case PackQuantityMode.weightPerUnit:
      final weightPerUnit = rule.weightPerUnit;
      if (weightPerUnit == null ||
          !weightPerUnit.isFinite ||
          weightPerUnit <= 0) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" requires a '
            'positive finite weightPerUnit.';
      }
      if (rule.quantity != null) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" must not '
            'specify quantity.';
      }
      if (rule.ratioDivisor != null) {
        return '$prefix with mode "${rule.quantityMode.wireValue}" must not '
            'specify ratioDivisor.';
      }
  }

  return null;
}

/// Validates a Menu Item payload (name, optional lead-time overrides, and
/// attached Pack Rules) identically on API and Flutter clients.
///
/// Returns `null` when valid, or a structured record indicating whether the
/// error is a Pack Rule invariant violation (`isPackRuleError: true`) so the
/// API can surface `ApiErrorCodes.invalidPackRule`.
({String message, bool isPackRuleError})? validateMenuItemInputDetailed({
  required String name,
  required List<PackRuleInput> packRules,
  int? defaultColdLeadMinutes,
  int? defaultHotLeadMinutes,
}) {
  if (name.trim().isEmpty) {
    return (
      message: 'Menu Item name is required.',
      isPackRuleError: false,
    );
  }
  if (defaultColdLeadMinutes != null && defaultColdLeadMinutes <= 0) {
    return (
      message: 'Field "defaultColdLeadMinutes" must be a positive integer.',
      isPackRuleError: false,
    );
  }
  if (defaultHotLeadMinutes != null && defaultHotLeadMinutes <= 0) {
    return (
      message: 'Field "defaultHotLeadMinutes" must be a positive integer.',
      isPackRuleError: false,
    );
  }
  if (packRules.isEmpty) {
    return (
      message: 'Menu Item requires at least one Pack Rule.',
      isPackRuleError: true,
    );
  }

  for (var i = 0; i < packRules.length; i++) {
    final ruleError = validatePackRuleInput(packRules[i], position: i + 1);
    if (ruleError != null) {
      return (message: ruleError, isPackRuleError: true);
    }
  }

  return null;
}

/// Validates a Menu Item payload and returns a human-readable error message or
/// `null` when valid.
String? validateMenuItemInput({
  required String name,
  required List<PackRuleInput> packRules,
  int? defaultColdLeadMinutes,
  int? defaultHotLeadMinutes,
}) {
  return validateMenuItemInputDetailed(
    name: name,
    packRules: packRules,
    defaultColdLeadMinutes: defaultColdLeadMinutes,
    defaultHotLeadMinutes: defaultHotLeadMinutes,
  )?.message;
}

/// Ordered Pack Rule definition supplied when creating or editing a Menu Item.
@immutable
class PackRuleInput {
  const PackRuleInput({
    required this.componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantityMode,
    required this.unitLabel,
    this.quantity,
    this.ratioDivisor,
    this.weightPerUnit,
    this.labelTemplate,
    this.packNotes,
  });

  factory PackRuleInput.fromJson(Map<String, Object?> json) {
    return PackRuleInput(
      componentName: json['componentName']! as String,
      zone: PackZone.fromWireValue(json['zone']! as String),
      prepHorizon: PackPrepHorizon.fromWireValue(
        json['prepHorizon']! as String,
      ),
      quantityMode: PackQuantityMode.fromWireValue(
        json['quantityMode']! as String,
      ),
      quantity: (json['quantity'] as num?)?.toDouble(),
      ratioDivisor: json['ratioDivisor'] as int?,
      weightPerUnit: (json['weightPerUnit'] as num?)?.toDouble(),
      unitLabel: json['unitLabel']! as String,
      labelTemplate: json['labelTemplate'] as String?,
      packNotes: json['packNotes'] as String?,
    );
  }

  final String componentName;
  final PackZone zone;
  final PackPrepHorizon prepHorizon;
  final PackQuantityMode quantityMode;
  final double? quantity;
  final int? ratioDivisor;
  final double? weightPerUnit;
  final String unitLabel;
  final String? labelTemplate;
  final String? packNotes;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'componentName': componentName,
      'zone': zone.wireValue,
      'prepHorizon': prepHorizon.wireValue,
      'quantityMode': quantityMode.wireValue,
      if (quantity != null) 'quantity': quantity,
      if (ratioDivisor != null) 'ratioDivisor': ratioDivisor,
      if (weightPerUnit != null) 'weightPerUnit': weightPerUnit,
      'unitLabel': unitLabel,
      if (labelTemplate != null) 'labelTemplate': labelTemplate,
      if (packNotes != null) 'packNotes': packNotes,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PackRuleInput &&
        other.componentName == componentName &&
        other.zone == zone &&
        other.prepHorizon == prepHorizon &&
        other.quantityMode == quantityMode &&
        other.quantity == quantity &&
        other.ratioDivisor == ratioDivisor &&
        other.weightPerUnit == weightPerUnit &&
        other.unitLabel == unitLabel &&
        other.labelTemplate == labelTemplate &&
        other.packNotes == packNotes;
  }

  @override
  int get hashCode => Object.hash(
        componentName,
        zone,
        prepHorizon,
        quantityMode,
        quantity,
        ratioDivisor,
        weightPerUnit,
        unitLabel,
        labelTemplate,
        packNotes,
      );
}

/// Persisted Pack Rule attached to a Menu Item.
@immutable
class PackRule {
  const PackRule({
    required this.id,
    required this.sortOrder,
    required this.componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantityMode,
    required this.unitLabel,
    this.quantity,
    this.ratioDivisor,
    this.weightPerUnit,
    this.labelTemplate,
    this.packNotes,
  });

  factory PackRule.fromJson(Map<String, Object?> json) {
    return PackRule(
      id: json['id']! as String,
      sortOrder: json['sortOrder']! as int,
      componentName: json['componentName']! as String,
      zone: PackZone.fromWireValue(json['zone']! as String),
      prepHorizon: PackPrepHorizon.fromWireValue(
        json['prepHorizon']! as String,
      ),
      quantityMode: PackQuantityMode.fromWireValue(
        json['quantityMode']! as String,
      ),
      quantity: (json['quantity'] as num?)?.toDouble(),
      ratioDivisor: json['ratioDivisor'] as int?,
      weightPerUnit: (json['weightPerUnit'] as num?)?.toDouble(),
      unitLabel: json['unitLabel']! as String,
      labelTemplate: json['labelTemplate'] as String?,
      packNotes: json['packNotes'] as String?,
    );
  }

  final String id;
  final int sortOrder;
  final String componentName;
  final PackZone zone;
  final PackPrepHorizon prepHorizon;
  final PackQuantityMode quantityMode;
  final double? quantity;
  final int? ratioDivisor;
  final double? weightPerUnit;
  final String unitLabel;
  final String? labelTemplate;
  final String? packNotes;

  PackRuleInput toInput() {
    return PackRuleInput(
      componentName: componentName,
      zone: zone,
      prepHorizon: prepHorizon,
      quantityMode: quantityMode,
      quantity: quantity,
      ratioDivisor: ratioDivisor,
      weightPerUnit: weightPerUnit,
      unitLabel: unitLabel,
      labelTemplate: labelTemplate,
      packNotes: packNotes,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'sortOrder': sortOrder,
      'componentName': componentName,
      'zone': zone.wireValue,
      'prepHorizon': prepHorizon.wireValue,
      'quantityMode': quantityMode.wireValue,
      if (quantity != null) 'quantity': quantity,
      if (ratioDivisor != null) 'ratioDivisor': ratioDivisor,
      if (weightPerUnit != null) 'weightPerUnit': weightPerUnit,
      'unitLabel': unitLabel,
      if (labelTemplate != null) 'labelTemplate': labelTemplate,
      if (packNotes != null) 'packNotes': packNotes,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PackRule &&
        other.id == id &&
        other.sortOrder == sortOrder &&
        other.componentName == componentName &&
        other.zone == zone &&
        other.prepHorizon == prepHorizon &&
        other.quantityMode == quantityMode &&
        other.quantity == quantity &&
        other.ratioDivisor == ratioDivisor &&
        other.weightPerUnit == weightPerUnit &&
        other.unitLabel == unitLabel &&
        other.labelTemplate == labelTemplate &&
        other.packNotes == packNotes;
  }

  @override
  int get hashCode => Object.hash(
        id,
        sortOrder,
        componentName,
        zone,
        prepHorizon,
        quantityMode,
        quantity,
        ratioDivisor,
        weightPerUnit,
        unitLabel,
        labelTemplate,
        packNotes,
      );
}

/// Catering Menu Item maintained by Admins, mapped to one or more Pack Rules.
///
/// Stores zero pricing or tax fields per ADR-0001.
@immutable
class MenuItem {
  const MenuItem({
    required this.id,
    required this.name,
    required this.isActive,
    required this.packRules,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.skuOrInvoiceCode,
    this.category,
    this.defaultColdLeadMinutes,
    this.defaultHotLeadMinutes,
  });

  factory MenuItem.fromJson(Map<String, Object?> json) {
    final rawRules = json['packRules']! as List<Object?>;
    return MenuItem(
      id: json['id']! as String,
      name: json['name']! as String,
      skuOrInvoiceCode: json['skuOrInvoiceCode'] as String?,
      category: json['category'] as String?,
      defaultColdLeadMinutes: json['defaultColdLeadMinutes'] as int?,
      defaultHotLeadMinutes: json['defaultHotLeadMinutes'] as int?,
      isActive: json['isActive']! as bool,
      packRules: rawRules
          .map(
            (item) => PackRule.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String name;
  final String? skuOrInvoiceCode;
  final String? category;
  final int? defaultColdLeadMinutes;
  final int? defaultHotLeadMinutes;
  final bool isActive;
  final List<PackRule> packRules;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      if (skuOrInvoiceCode != null) 'skuOrInvoiceCode': skuOrInvoiceCode,
      if (category != null) 'category': category,
      if (defaultColdLeadMinutes != null)
        'defaultColdLeadMinutes': defaultColdLeadMinutes,
      if (defaultHotLeadMinutes != null)
        'defaultHotLeadMinutes': defaultHotLeadMinutes,
      'isActive': isActive,
      'packRules':
          packRules.map((rule) => rule.toJson()).toList(growable: false),
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MenuItem &&
        other.id == id &&
        other.name == name &&
        other.skuOrInvoiceCode == skuOrInvoiceCode &&
        other.category == category &&
        other.defaultColdLeadMinutes == defaultColdLeadMinutes &&
        other.defaultHotLeadMinutes == defaultHotLeadMinutes &&
        other.isActive == isActive &&
        _listEquals(other.packRules, packRules) &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        skuOrInvoiceCode,
        category,
        defaultColdLeadMinutes,
        defaultHotLeadMinutes,
        isActive,
        Object.hashAll(packRules),
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      );
}

@immutable
class MenuItemListResponse {
  const MenuItemListResponse({required this.menuItems});

  factory MenuItemListResponse.fromJson(Map<String, Object?> json) {
    final rawItems = json['menuItems']! as List<Object?>;
    return MenuItemListResponse(
      menuItems: rawItems
          .map(
            (item) => MenuItem.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<MenuItem> menuItems;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'menuItems':
          menuItems.map((item) => item.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MenuItemListResponse &&
        _listEquals(other.menuItems, menuItems);
  }

  @override
  int get hashCode => Object.hashAll(menuItems);
}

@immutable
class CreateMenuItemRequest {
  const CreateMenuItemRequest({
    required this.name,
    required this.packRules,
    this.skuOrInvoiceCode,
    this.category,
    this.defaultColdLeadMinutes,
    this.defaultHotLeadMinutes,
  });

  factory CreateMenuItemRequest.fromJson(Map<String, Object?> json) {
    final rawRules = json['packRules']! as List<Object?>;
    return CreateMenuItemRequest(
      name: json['name']! as String,
      skuOrInvoiceCode: json['skuOrInvoiceCode'] as String?,
      category: json['category'] as String?,
      defaultColdLeadMinutes: json['defaultColdLeadMinutes'] as int?,
      defaultHotLeadMinutes: json['defaultHotLeadMinutes'] as int?,
      packRules: rawRules
          .map(
            (item) => PackRuleInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String name;
  final String? skuOrInvoiceCode;
  final String? category;
  final int? defaultColdLeadMinutes;
  final int? defaultHotLeadMinutes;
  final List<PackRuleInput> packRules;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      if (skuOrInvoiceCode != null) 'skuOrInvoiceCode': skuOrInvoiceCode,
      if (category != null) 'category': category,
      if (defaultColdLeadMinutes != null)
        'defaultColdLeadMinutes': defaultColdLeadMinutes,
      if (defaultHotLeadMinutes != null)
        'defaultHotLeadMinutes': defaultHotLeadMinutes,
      'packRules':
          packRules.map((rule) => rule.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateMenuItemRequest &&
        other.name == name &&
        other.skuOrInvoiceCode == skuOrInvoiceCode &&
        other.category == category &&
        other.defaultColdLeadMinutes == defaultColdLeadMinutes &&
        other.defaultHotLeadMinutes == defaultHotLeadMinutes &&
        _listEquals(other.packRules, packRules);
  }

  @override
  int get hashCode => Object.hash(
        name,
        skuOrInvoiceCode,
        category,
        defaultColdLeadMinutes,
        defaultHotLeadMinutes,
        Object.hashAll(packRules),
      );
}

@immutable
class UpdateMenuItemRequest {
  const UpdateMenuItemRequest({
    required this.name,
    required this.packRules,
    this.skuOrInvoiceCode,
    this.category,
    this.defaultColdLeadMinutes,
    this.defaultHotLeadMinutes,
  });

  factory UpdateMenuItemRequest.fromJson(Map<String, Object?> json) {
    final rawRules = json['packRules']! as List<Object?>;
    return UpdateMenuItemRequest(
      name: json['name']! as String,
      skuOrInvoiceCode: json['skuOrInvoiceCode'] as String?,
      category: json['category'] as String?,
      defaultColdLeadMinutes: json['defaultColdLeadMinutes'] as int?,
      defaultHotLeadMinutes: json['defaultHotLeadMinutes'] as int?,
      packRules: rawRules
          .map(
            (item) => PackRuleInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String name;
  final String? skuOrInvoiceCode;
  final String? category;
  final int? defaultColdLeadMinutes;
  final int? defaultHotLeadMinutes;
  final List<PackRuleInput> packRules;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      if (skuOrInvoiceCode != null) 'skuOrInvoiceCode': skuOrInvoiceCode,
      if (category != null) 'category': category,
      if (defaultColdLeadMinutes != null)
        'defaultColdLeadMinutes': defaultColdLeadMinutes,
      if (defaultHotLeadMinutes != null)
        'defaultHotLeadMinutes': defaultHotLeadMinutes,
      'packRules':
          packRules.map((rule) => rule.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateMenuItemRequest &&
        other.name == name &&
        other.skuOrInvoiceCode == skuOrInvoiceCode &&
        other.category == category &&
        other.defaultColdLeadMinutes == defaultColdLeadMinutes &&
        other.defaultHotLeadMinutes == defaultHotLeadMinutes &&
        _listEquals(other.packRules, packRules);
  }

  @override
  int get hashCode => Object.hash(
        name,
        skuOrInvoiceCode,
        category,
        defaultColdLeadMinutes,
        defaultHotLeadMinutes,
        Object.hashAll(packRules),
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
