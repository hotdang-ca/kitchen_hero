import 'package:kitchen_hero_shared/src/contracts/api_error.dart';
import 'package:kitchen_hero_shared/src/contracts/menu_catalog_contracts.dart';
import 'package:kitchen_hero_shared/src/domain/pack_rule_calculator.dart';
import 'package:meta/meta.dart';

/// Base REST path for Catering Order collection endpoints.
const String cateringOrdersPath = '/api/v1/catering/orders';

/// REST path for fetching a single Catering Order and its Pack List.
String cateringOrderPath(String orderId) =>
    '$cateringOrdersPath/${Uri.encodeComponent(orderId)}';

/// REST path for publishing a draft Catering Order to `scheduled`.
String cateringOrderPublishPath(String orderId) =>
    '${cateringOrderPath(orderId)}/publish';

/// REST path for cancelling an uncompleted Catering Order with a reason.
String cateringOrderCancelPath(String orderId) =>
    '${cateringOrderPath(orderId)}/cancel';

/// REST path for adding an ad-hoc Pack Item to a Catering Order's Pack List.
String cateringOrderPackItemsPath(String orderId) =>
    '${cateringOrderPath(orderId)}/pack_items';

/// REST path for targeting a single Pack Item on a Catering Order's Pack List.
String cateringOrderPackItemPath(String orderId, String packItemId) =>
    '${cateringOrderPackItemsPath(orderId)}/${Uri.encodeComponent(packItemId)}';

/// REST path for acknowledging a `removed` Pack Item on a Catering Order.
String cateringOrderPackItemAcknowledgeRemovalPath(
  String orderId,
  String packItemId,
) =>
    '${cateringOrderPackItemPath(orderId, packItemId)}/acknowledge_removal';

/// REST path for updating Kitchen Cold/Hot readiness or Delay ETA on a
/// Catering Order.
String cateringOrderKitchenReadinessPath(String orderId) =>
    '${cateringOrderPath(orderId)}/kitchen_readiness';

/// REST path for listing Variances on a Catering Order.
String cateringOrderVariancesPath(String orderId) =>
    '${cateringOrderPath(orderId)}/variances';

/// REST path for updating a single Variance on a Catering Order.
String cateringOrderVariancePath(String orderId, String varianceId) =>
    '${cateringOrderVariancesPath(orderId)}/${Uri.encodeComponent(varianceId)}';

/// REST path for marking a Catering Order as `packed` with container counts.
String cateringOrderPackPath(String orderId) =>
    '${cateringOrderPath(orderId)}/pack';

/// REST path for recording a client `Picked Up` Handoff on a `packed` pick-up
/// Catering Order.
String cateringOrderClientPickupPath(String orderId) =>
    '${cateringOrderPath(orderId)}/client_pickup';

/// Lifecycle state for a Catering Order across Sprint 2 (packaging) and
/// Sprint 3 (handoff and delivery).
enum CateringOrderStatus {
  draft(wireValue: 'draft', displayName: 'Draft'),
  scheduled(wireValue: 'scheduled', displayName: 'Scheduled'),
  inPrep(wireValue: 'in_prep', displayName: 'In Prep'),
  packed(wireValue: 'packed', displayName: 'Packed'),
  loaded(wireValue: 'loaded', displayName: 'Loaded'),
  delivered(wireValue: 'delivered', displayName: 'Delivered'),
  pickedUp(wireValue: 'picked_up', displayName: 'Picked Up'),
  cancelled(wireValue: 'cancelled', displayName: 'Cancelled');

  const CateringOrderStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  /// Whether this status is visible on active operational Kitchen/Packaging
  /// queues (excludes `draft`, `cancelled`, and post-handoff terminal states).
  bool get isOperationalActive =>
      this == CateringOrderStatus.scheduled ||
      this == CateringOrderStatus.inPrep ||
      this == CateringOrderStatus.packed;

  /// Whether an order in this status can still be cancelled by a Manager/Admin.
  bool get isCancellable =>
      this == CateringOrderStatus.draft ||
      this == CateringOrderStatus.scheduled ||
      this == CateringOrderStatus.inPrep ||
      this == CateringOrderStatus.packed;

  /// Whether an order in this status can still be edited by a Manager/Admin
  /// (editing `packed` requires explicit reopen confirmation).
  bool get isEditable =>
      this == CateringOrderStatus.draft ||
      this == CateringOrderStatus.scheduled ||
      this == CateringOrderStatus.inPrep ||
      this == CateringOrderStatus.packed;

  static CateringOrderStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in CateringOrderStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static CateringOrderStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown CateringOrderStatus wire value: $value');
    }
    return parsed;
  }
}

/// How a Catering Order is fulfilled.
enum FulfillmentType {
  delivery(wireValue: 'delivery', displayName: 'Delivery'),
  pickup(wireValue: 'pickup', displayName: 'Pickup');

  const FulfillmentType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static FulfillmentType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in FulfillmentType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    return null;
  }

  static FulfillmentType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown FulfillmentType wire value: $value');
    }
    return parsed;
  }
}

/// Resolution and diff state for a single Pack Item on a Pack List.
enum PackItemStatus {
  pending(wireValue: 'pending', displayName: 'Pending'),
  packed(wireValue: 'packed', displayName: 'Packed'),
  shorted(wireValue: 'shorted', displayName: 'Shorted'),
  substituted(wireValue: 'substituted', displayName: 'Substituted'),
  waived(wireValue: 'waived', displayName: 'Waived'),
  needsUpdate(wireValue: 'needs_update', displayName: 'Needs Update'),
  removed(wireValue: 'removed', displayName: 'Removed');

  const PackItemStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static PackItemStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in PackItemStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static PackItemStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown PackItemStatus wire value: $value');
    }
    return parsed;
  }
}

/// Food temperature zone controlled by Kitchen readiness signals.
enum KitchenReadinessZone {
  cold(wireValue: 'cold', displayName: 'Cold'),
  hot(wireValue: 'hot', displayName: 'Hot');

  const KitchenReadinessZone({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static KitchenReadinessZone? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final zone in KitchenReadinessZone.values) {
      if (zone.wireValue == normalized) {
        return zone;
      }
    }
    return null;
  }

  static KitchenReadinessZone fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown KitchenReadinessZone wire value: $value',
      );
    }
    return parsed;
  }
}

/// Kitchen readiness transition requested for a Cold or Hot zone.
enum KitchenReadinessAction {
  markReady(wireValue: 'mark_ready', displayName: 'Mark Ready'),
  undoReady(wireValue: 'undo_ready', displayName: 'Undo Ready'),
  delayEta(wireValue: 'delay_eta', displayName: 'Delay ETA');

  const KitchenReadinessAction({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static KitchenReadinessAction? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final action in KitchenReadinessAction.values) {
      if (action.wireValue == normalized) {
        return action;
      }
    }
    return null;
  }

  static KitchenReadinessAction fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown KitchenReadinessAction wire value: $value',
      );
    }
    return parsed;
  }
}

/// Date-window filter presets for browsing Catering Orders in bistro local
/// time.
enum CateringOrderDateWindow {
  today(wireValue: 'today', displayName: 'Today'),
  tomorrowPlus(wireValue: 'tomorrow_plus', displayName: 'Tomorrow+'),
  allUpcoming(wireValue: 'all_upcoming', displayName: 'All Upcoming'),
  all(wireValue: 'all', displayName: 'All');

  const CateringOrderDateWindow({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static CateringOrderDateWindow? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final window in CateringOrderDateWindow.values) {
      if (window.wireValue == normalized) {
        return window;
      }
    }
    return null;
  }

  static CateringOrderDateWindow fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown CateringOrderDateWindow wire value: $value',
      );
    }
    return parsed;
  }
}

/// Deviation type recorded when a Pack Item is resolved as non-`packed`.
enum VarianceType {
  shorted(wireValue: 'shorted', displayName: 'Shorted'),
  substituted(wireValue: 'substituted', displayName: 'Substituted'),
  waived(wireValue: 'waived', displayName: 'Waived');

  const VarianceType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  PackItemStatus toPackItemStatus() => switch (this) {
        VarianceType.shorted => PackItemStatus.shorted,
        VarianceType.substituted => PackItemStatus.substituted,
        VarianceType.waived => PackItemStatus.waived,
      };

  static VarianceType? fromPackItemStatus(PackItemStatus status) =>
      switch (status) {
        PackItemStatus.shorted => VarianceType.shorted,
        PackItemStatus.substituted => VarianceType.substituted,
        PackItemStatus.waived => VarianceType.waived,
        _ => null,
      };

  static VarianceType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in VarianceType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    return null;
  }

  static VarianceType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown VarianceType wire value: $value');
    }
    return parsed;
  }
}

/// Lifecycle state of a logged Variance reviewed by Managers/Admins.
enum VarianceStatus {
  open(wireValue: 'open', displayName: 'Open'),
  acknowledged(wireValue: 'acknowledged', displayName: 'Acknowledged'),
  resolved(wireValue: 'resolved', displayName: 'Resolved');

  const VarianceStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get isOpen => this == VarianceStatus.open;

  static VarianceStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in VarianceStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static VarianceStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown VarianceStatus wire value: $value');
    }
    return parsed;
  }
}

/// Type of custody transfer recorded as a first-class Handoff.
enum HandoffType {
  driverLoad(wireValue: 'driver_load', displayName: 'Driver Load'),
  clientPickup(wireValue: 'client_pickup', displayName: 'Client Pickup');

  const HandoffType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static HandoffType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in HandoffType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    return null;
  }

  static HandoffType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown HandoffType wire value: $value');
    }
    return parsed;
  }
}

/// Distinguishes whether a unified Variance belongs to a Pack Item or a
/// Handoff (mutually exclusive XOR invariant).
enum VarianceScope {
  packItem(wireValue: 'pack_item', displayName: 'Pack Item'),
  handoff(wireValue: 'handoff', displayName: 'Handoff');

  const VarianceScope({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static VarianceScope? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final scope in VarianceScope.values) {
      if (scope.wireValue == normalized) {
        return scope;
      }
    }
    return null;
  }

  static VarianceScope fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown VarianceScope wire value: $value');
    }
    return parsed;
  }
}

/// Computes default `coldReadyTargetAtUtc` and `hotReadyTargetAtUtc` from
/// [handoffAtUtc] minus the maximum applicable lead time across [lineLeadTimes]
/// (falling back to [bistroDefaultColdLeadMinutes] and
/// [bistroDefaultHotLeadMinutes] for lines without Menu Item overrides).
({DateTime coldReadyTargetAtUtc, DateTime hotReadyTargetAtUtc})
    computeDefaultReadyTargets({
  required DateTime handoffAtUtc,
  required int bistroDefaultColdLeadMinutes,
  required int bistroDefaultHotLeadMinutes,
  required Iterable<({int? defaultColdLeadMinutes, int? defaultHotLeadMinutes})>
      lineLeadTimes,
}) {
  final utcHandoff = handoffAtUtc.toUtc();
  var maxColdLead = 0;
  var maxHotLead = 0;
  var hasLine = false;

  for (final line in lineLeadTimes) {
    hasLine = true;
    final coldLead =
        line.defaultColdLeadMinutes ?? bistroDefaultColdLeadMinutes;
    final hotLead = line.defaultHotLeadMinutes ?? bistroDefaultHotLeadMinutes;
    if (coldLead > maxColdLead) {
      maxColdLead = coldLead;
    }
    if (hotLead > maxHotLead) {
      maxHotLead = hotLead;
    }
  }

  final effectiveColdLead =
      hasLine ? maxColdLead : bistroDefaultColdLeadMinutes;
  final effectiveHotLead = hasLine ? maxHotLead : bistroDefaultHotLeadMinutes;

  return (
    coldReadyTargetAtUtc: utcHandoff.subtract(
      Duration(minutes: effectiveColdLead),
    ),
    hotReadyTargetAtUtc: utcHandoff.subtract(
      Duration(minutes: effectiveHotLead),
    ),
  );
}

/// Validates a [CreateCateringOrderRequest] identically on API and Flutter
/// clients. Returns `null` when valid, or an error `(code, message)` record.
({String code, String message})? validateCreateCateringOrderRequest(
  CreateCateringOrderRequest request,
) {
  final baseError = _validateOrderCommonFields(
    clientName: request.clientName,
    fulfillmentType: request.fulfillmentType,
    deliveryAddress: request.deliveryAddress,
    lines: request.lines,
  );
  if (baseError != null) return baseError;

  if (request.status != CateringOrderStatus.draft &&
      request.status != CateringOrderStatus.scheduled) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'New Catering Orders must start as "draft" or "scheduled".',
    );
  }
  return null;
}

/// Validates an [UpdateCateringOrderRequest] identically on API and Flutter
/// clients, enforcing full create/update invariant parity.
({String code, String message})? validateUpdateCateringOrderRequest(
  UpdateCateringOrderRequest request,
) {
  return _validateOrderCommonFields(
    clientName: request.clientName,
    fulfillmentType: request.fulfillmentType,
    deliveryAddress: request.deliveryAddress,
    lines: request.lines,
  );
}

/// Validates a [CreateAdHocPackItemRequest] identically on API and Flutter
/// clients.
({String code, String message})? validateCreateAdHocPackItemRequest(
  CreateAdHocPackItemRequest request,
) {
  if (request.componentName.trim().isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Pack Item component name is required.',
    );
  }
  if (!request.quantity.isFinite || request.quantity <= 0) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Pack Item quantity must be greater than zero.',
    );
  }
  if (request.unitLabel.trim().isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Pack Item unit label is required.',
    );
  }
  return null;
}

/// Validates an [UpdateKitchenReadinessRequest] identically on API and Flutter
/// clients.
({String code, String message})? validateUpdateKitchenReadinessRequest(
  UpdateKitchenReadinessRequest request,
) {
  if (request.action == KitchenReadinessAction.delayEta &&
      request.etaAtUtc == null) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Field "etaAtUtc" is required when logging a Delay ETA.',
    );
  }
  return null;
}

/// Validates a [ResolvePackItemRequest] identically on API and Flutter clients.
({String code, String message})? validateResolvePackItemRequest(
  ResolvePackItemRequest request,
) {
  final isValidStatus = request.status == PackItemStatus.packed ||
      request.status == PackItemStatus.shorted ||
      request.status == PackItemStatus.substituted ||
      request.status == PackItemStatus.waived;
  if (!isValidStatus) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Pack Item resolution status must be one of: "packed", '
          '"shorted", "substituted", "waived".',
    );
  }
  if (request.status != PackItemStatus.packed &&
      (request.reason == null || request.reason!.trim().isEmpty)) {
    return (
      code: ApiErrorCodes.varianceReasonRequired,
      message: 'A non-empty reason is required when resolving a Pack Item as '
          '"${request.status.wireValue}".',
    );
  }
  return null;
}

/// Validates an [UpdateVarianceRequest] identically on API and Flutter clients.
({String code, String message})? validateUpdateVarianceRequest(
  UpdateVarianceRequest request,
) {
  if (request.status != VarianceStatus.acknowledged &&
      request.status != VarianceStatus.resolved) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Variance status update must be "acknowledged" or "resolved".',
    );
  }
  return null;
}

/// Validates the exclusive-XOR Variance scope invariant: exactly one of
/// [packItemId] or [handoffId] must be non-empty.
({String code, String message})? validateVarianceScope({
  String? packItemId,
  String? handoffId,
}) {
  final hasPackItem = packItemId != null && packItemId.trim().isNotEmpty;
  final hasHandoff = handoffId != null && handoffId.trim().isNotEmpty;
  if (hasPackItem == hasHandoff) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Variance must reference exactly one of packItemId or '
          'handoffId.',
    );
  }
  return null;
}

/// Validates a [MarkOrderPackedRequest] identically on API and Flutter clients.
({String code, String message})? validateMarkOrderPackedRequest(
  MarkOrderPackedRequest request,
) {
  if (request.containerCount < 1) {
    return (
      code: ApiErrorCodes.invalidContainerCount,
      message: 'Total container count must be at least 1.',
    );
  }
  if ((request.hotContainers != null && request.hotContainers! < 0) ||
      (request.coldContainers != null && request.coldContainers! < 0) ||
      (request.dryContainers != null && request.dryContainers! < 0)) {
    return (
      code: ApiErrorCodes.invalidContainerCount,
      message: 'Zone container counts must be zero or greater.',
    );
  }
  return null;
}

({String code, String message})? _validateOrderCommonFields({
  required String clientName,
  required FulfillmentType fulfillmentType,
  required String? deliveryAddress,
  required List<CateringOrderLineInput> lines,
}) {
  if (clientName.trim().isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Client name is required.',
    );
  }
  if (fulfillmentType == FulfillmentType.delivery &&
      (deliveryAddress == null || deliveryAddress.trim().isEmpty)) {
    return (
      code: ApiErrorCodes.deliveryAddressRequired,
      message: 'Delivery address is required for delivery orders.',
    );
  }
  if (lines.isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Catering Order requires at least one Menu Item line.',
    );
  }
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.menuItemId.trim().isEmpty) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Order line #${i + 1} requires a menuItemId.',
      );
    }
    if (line.quantity <= 0) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Order line #${i + 1} quantity must be greater than zero.',
      );
    }
  }
  return null;
}

/// Ordered Menu Item line supplied when creating a Catering Order.
@immutable
class CateringOrderLineInput {
  const CateringOrderLineInput({
    required this.menuItemId,
    required this.quantity,
    this.dietaryTags = const <String>[],
    this.specialInstructions,
  });

  factory CateringOrderLineInput.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    return CateringOrderLineInput(
      menuItemId: json['menuItemId']! as String,
      quantity: json['quantity']! as int,
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      specialInstructions: json['specialInstructions'] as String?,
    );
  }

  final String menuItemId;
  final int quantity;
  final List<String> dietaryTags;
  final String? specialInstructions;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'menuItemId': menuItemId,
      'quantity': quantity,
      if (dietaryTags.isNotEmpty) 'dietaryTags': dietaryTags,
      if (specialInstructions != null)
        'specialInstructions': specialInstructions,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringOrderLineInput &&
        other.menuItemId == menuItemId &&
        other.quantity == quantity &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.specialInstructions == specialInstructions;
  }

  @override
  int get hashCode => Object.hash(
        menuItemId,
        quantity,
        Object.hashAll(dietaryTags),
        specialInstructions,
      );
}

/// Persisted Catering Order line with snapshotted Menu Item name.
@immutable
class CateringOrderLine {
  const CateringOrderLine({
    required this.id,
    required this.sortOrder,
    required this.menuItemId,
    required this.menuItemName,
    required this.quantity,
    this.dietaryTags = const <String>[],
    this.specialInstructions,
  });

  factory CateringOrderLine.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    return CateringOrderLine(
      id: json['id']! as String,
      sortOrder: json['sortOrder']! as int,
      menuItemId: json['menuItemId']! as String,
      menuItemName: json['menuItemName']! as String,
      quantity: json['quantity']! as int,
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      specialInstructions: json['specialInstructions'] as String?,
    );
  }

  final String id;
  final int sortOrder;
  final String menuItemId;
  final String menuItemName;
  final int quantity;
  final List<String> dietaryTags;
  final String? specialInstructions;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'sortOrder': sortOrder,
      'menuItemId': menuItemId,
      'menuItemName': menuItemName,
      'quantity': quantity,
      'dietaryTags': dietaryTags,
      if (specialInstructions != null)
        'specialInstructions': specialInstructions,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringOrderLine &&
        other.id == id &&
        other.sortOrder == sortOrder &&
        other.menuItemId == menuItemId &&
        other.menuItemName == menuItemName &&
        other.quantity == quantity &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.specialInstructions == specialInstructions;
  }

  @override
  int get hashCode => Object.hash(
        id,
        sortOrder,
        menuItemId,
        menuItemName,
        quantity,
        Object.hashAll(dietaryTags),
        specialInstructions,
      );
}

/// Concrete Pack Item persisted on a Catering Order's Pack List.
@immutable
class PackItem {
  const PackItem({
    required this.id,
    required this.sortOrder,
    required this.componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantity,
    required this.unitLabel,
    required this.status,
    required this.isAdHoc,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.sourceKey,
    this.labelTemplate,
    this.packNotes,
    this.dietaryTags = const <String>[],
    this.lineSpecialInstructions,
    this.previousQuantity,
    this.deltaQuantity,
    this.previousSummary,
    this.isMidFlightAddition = false,
    this.removedAcknowledged = false,
    this.removedAcknowledgedAtUtc,
    this.removedAcknowledgedByStaffId,
    this.removedAcknowledgedByStationId,
    this.updatedByStaffId,
    this.updatedByStationId,
  });

  factory PackItem.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    return PackItem(
      id: json['id']! as String,
      sortOrder: json['sortOrder']! as int,
      sourceKey: json['sourceKey'] as String?,
      componentName: json['componentName']! as String,
      zone: PackZone.fromWireValue(json['zone']! as String),
      prepHorizon: PackPrepHorizon.fromWireValue(
        json['prepHorizon']! as String,
      ),
      quantity: (json['quantity']! as num).toDouble(),
      unitLabel: json['unitLabel']! as String,
      labelTemplate: json['labelTemplate'] as String?,
      packNotes: json['packNotes'] as String?,
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      lineSpecialInstructions: json['lineSpecialInstructions'] as String?,
      status: PackItemStatus.fromWireValue(json['status']! as String),
      isAdHoc: json['isAdHoc']! as bool,
      previousQuantity: (json['previousQuantity'] as num?)?.toDouble(),
      deltaQuantity: (json['deltaQuantity'] as num?)?.toDouble(),
      previousSummary: json['previousSummary'] as String?,
      isMidFlightAddition: json['isMidFlightAddition'] as bool? ?? false,
      removedAcknowledged: json['removedAcknowledged'] as bool? ?? false,
      removedAcknowledgedAtUtc: json['removedAcknowledgedAtUtc'] == null
          ? null
          : DateTime.parse(json['removedAcknowledgedAtUtc']! as String).toUtc(),
      removedAcknowledgedByStaffId:
          json['removedAcknowledgedByStaffId'] as String?,
      removedAcknowledgedByStationId:
          json['removedAcknowledgedByStationId'] as String?,
      updatedByStaffId: json['updatedByStaffId'] as String?,
      updatedByStationId: json['updatedByStationId'] as String?,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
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
  final bool isAdHoc;
  final double? previousQuantity;
  final double? deltaQuantity;
  final String? previousSummary;
  final bool isMidFlightAddition;
  final bool removedAcknowledged;
  final DateTime? removedAcknowledgedAtUtc;
  final String? removedAcknowledgedByStaffId;
  final String? removedAcknowledgedByStationId;
  final String? updatedByStaffId;
  final String? updatedByStationId;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  /// Human-readable quantity + unit label (e.g., `450g`, `2 tongs`).
  String get formattedQuantity => formatPackQuantity(quantity, unitLabel);

  /// Human-readable delta alert for a `needs_update` Pack Item (e.g.,
  /// `Was 450g → Now 630g (+180g)` or `Updated (Dietary: ...)`).
  String? get formattedDeltaBadge {
    if (status != PackItemStatus.needsUpdate) return null;
    final trimmedSummary = previousSummary?.trim();
    final hasSummary = trimmedSummary != null && trimmedSummary.isNotEmpty;
    if (previousQuantity != null &&
        deltaQuantity != null &&
        deltaQuantity!.abs() > 1e-9) {
      final previousText = formatPackQuantity(previousQuantity!, unitLabel);
      final sign = deltaQuantity! > 0 ? '+' : '-';
      final deltaText = formatPackQuantity(deltaQuantity!.abs(), unitLabel);
      final qtyDelta =
          'Was $previousText → Now $formattedQuantity ($sign$deltaText)';
      return hasSummary ? '$qtyDelta • $trimmedSummary' : qtyDelta;
    }
    if (hasSummary) {
      return 'Updated ($trimmedSummary)';
    }
    return 'Updated';
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'sortOrder': sortOrder,
      if (sourceKey != null) 'sourceKey': sourceKey,
      'componentName': componentName,
      'zone': zone.wireValue,
      'prepHorizon': prepHorizon.wireValue,
      'quantity': quantity,
      'unitLabel': unitLabel,
      if (labelTemplate != null) 'labelTemplate': labelTemplate,
      if (packNotes != null) 'packNotes': packNotes,
      'dietaryTags': dietaryTags,
      if (lineSpecialInstructions != null)
        'lineSpecialInstructions': lineSpecialInstructions,
      'status': status.wireValue,
      'isAdHoc': isAdHoc,
      if (previousQuantity != null) 'previousQuantity': previousQuantity,
      if (deltaQuantity != null) 'deltaQuantity': deltaQuantity,
      if (previousSummary != null) 'previousSummary': previousSummary,
      'isMidFlightAddition': isMidFlightAddition,
      'removedAcknowledged': removedAcknowledged,
      if (removedAcknowledgedAtUtc != null)
        'removedAcknowledgedAtUtc':
            removedAcknowledgedAtUtc!.toUtc().toIso8601String(),
      if (removedAcknowledgedByStaffId != null)
        'removedAcknowledgedByStaffId': removedAcknowledgedByStaffId,
      if (removedAcknowledgedByStationId != null)
        'removedAcknowledgedByStationId': removedAcknowledgedByStationId,
      if (updatedByStaffId != null) 'updatedByStaffId': updatedByStaffId,
      if (updatedByStationId != null) 'updatedByStationId': updatedByStationId,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PackItem &&
        other.id == id &&
        other.sortOrder == sortOrder &&
        other.sourceKey == sourceKey &&
        other.componentName == componentName &&
        other.zone == zone &&
        other.prepHorizon == prepHorizon &&
        other.quantity == quantity &&
        other.unitLabel == unitLabel &&
        other.labelTemplate == labelTemplate &&
        other.packNotes == packNotes &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.lineSpecialInstructions == lineSpecialInstructions &&
        other.status == status &&
        other.isAdHoc == isAdHoc &&
        other.previousQuantity == previousQuantity &&
        other.deltaQuantity == deltaQuantity &&
        other.previousSummary == previousSummary &&
        other.isMidFlightAddition == isMidFlightAddition &&
        other.removedAcknowledged == removedAcknowledged &&
        other.removedAcknowledgedAtUtc?.toUtc() ==
            removedAcknowledgedAtUtc?.toUtc() &&
        other.removedAcknowledgedByStaffId == removedAcknowledgedByStaffId &&
        other.removedAcknowledgedByStationId ==
            removedAcknowledgedByStationId &&
        other.updatedByStaffId == updatedByStaffId &&
        other.updatedByStationId == updatedByStationId &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        sortOrder,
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
        status,
        isAdHoc,
        previousQuantity,
        deltaQuantity,
        previousSummary,
        isMidFlightAddition,
        removedAcknowledged,
        removedAcknowledgedAtUtc?.toUtc(),
        removedAcknowledgedByStaffId,
        removedAcknowledgedByStationId,
        updatedByStaffId,
        updatedByStationId,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

/// Summary representation of a Catering Order returned in list views and
/// embedded inside [CateringOrderDetail]. Stores zero pricing/tax fields per
/// ADR-0001.
@immutable
class CateringOrderSummary {
  const CateringOrderSummary({
    required this.id,
    required this.orderNumber,
    required this.status,
    required this.clientName,
    required this.fulfillmentType,
    required this.handoffAtUtc,
    required this.coldReadyTargetAtUtc,
    required this.hotReadyTargetAtUtc,
    required this.lineCount,
    required this.packItemCount,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.clientContactName,
    this.clientPhone,
    this.deliveryAddress,
    this.externalInvoiceRef,
    this.invoicePdfMediaId,
    this.invoicePdfDownloadUrl,
    this.dietaryTags = const <String>[],
    this.specialInstructions,
    this.coldReadyAtUtc,
    this.coldReadyByStaffId,
    this.coldReadyByStationId,
    this.coldEtaAtUtc,
    this.coldDelayReason,
    this.hotReadyAtUtc,
    this.hotReadyByStaffId,
    this.hotReadyByStationId,
    this.hotEtaAtUtc,
    this.hotDelayReason,
    this.handoffLocalDate,
    this.packedAtUtc,
    this.packedByStaffId,
    this.packedStationId,
    this.packedContainerCount,
    this.packedHotContainers,
    this.packedColdContainers,
    this.packedDryContainers,
    this.openVarianceCount = 0,
    this.cancelledAtUtc,
    this.cancellationReason,
  });

  factory CateringOrderSummary.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    return CateringOrderSummary(
      id: json['id']! as String,
      orderNumber: json['orderNumber']! as String,
      status: CateringOrderStatus.fromWireValue(json['status']! as String),
      clientName: json['clientName']! as String,
      clientContactName: json['clientContactName'] as String?,
      clientPhone: json['clientPhone'] as String?,
      fulfillmentType: FulfillmentType.fromWireValue(
        json['fulfillmentType']! as String,
      ),
      deliveryAddress: json['deliveryAddress'] as String?,
      handoffAtUtc: DateTime.parse(json['handoffAtUtc']! as String).toUtc(),
      handoffLocalDate: json['handoffLocalDate'] as String?,
      coldReadyTargetAtUtc:
          DateTime.parse(json['coldReadyTargetAtUtc']! as String).toUtc(),
      hotReadyTargetAtUtc:
          DateTime.parse(json['hotReadyTargetAtUtc']! as String).toUtc(),
      coldReadyAtUtc: json['coldReadyAtUtc'] == null
          ? null
          : DateTime.parse(json['coldReadyAtUtc']! as String).toUtc(),
      coldReadyByStaffId: json['coldReadyByStaffId'] as String?,
      coldReadyByStationId: json['coldReadyByStationId'] as String?,
      coldEtaAtUtc: json['coldEtaAtUtc'] == null
          ? null
          : DateTime.parse(json['coldEtaAtUtc']! as String).toUtc(),
      coldDelayReason: json['coldDelayReason'] as String?,
      hotReadyAtUtc: json['hotReadyAtUtc'] == null
          ? null
          : DateTime.parse(json['hotReadyAtUtc']! as String).toUtc(),
      hotReadyByStaffId: json['hotReadyByStaffId'] as String?,
      hotReadyByStationId: json['hotReadyByStationId'] as String?,
      hotEtaAtUtc: json['hotEtaAtUtc'] == null
          ? null
          : DateTime.parse(json['hotEtaAtUtc']! as String).toUtc(),
      hotDelayReason: json['hotDelayReason'] as String?,
      packedAtUtc: json['packedAtUtc'] == null
          ? null
          : DateTime.parse(json['packedAtUtc']! as String).toUtc(),
      packedByStaffId: json['packedByStaffId'] as String?,
      packedStationId: json['packedStationId'] as String?,
      packedContainerCount: json['packedContainerCount'] as int?,
      packedHotContainers: json['packedHotContainers'] as int?,
      packedColdContainers: json['packedColdContainers'] as int?,
      packedDryContainers: json['packedDryContainers'] as int?,
      openVarianceCount: json['openVarianceCount'] as int? ?? 0,
      externalInvoiceRef: json['externalInvoiceRef'] as String?,
      invoicePdfMediaId: json['invoicePdfMediaId'] as String?,
      invoicePdfDownloadUrl: json['invoicePdfDownloadUrl'] as String?,
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      specialInstructions: json['specialInstructions'] as String?,
      lineCount: json['lineCount']! as int,
      packItemCount: json['packItemCount']! as int,
      cancelledAtUtc: json['cancelledAtUtc'] == null
          ? null
          : DateTime.parse(json['cancelledAtUtc']! as String).toUtc(),
      cancellationReason: json['cancellationReason'] as String?,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String orderNumber;
  final CateringOrderStatus status;
  final String clientName;
  final String? clientContactName;
  final String? clientPhone;
  final FulfillmentType fulfillmentType;
  final String? deliveryAddress;
  final DateTime handoffAtUtc;
  final String? handoffLocalDate;
  final DateTime coldReadyTargetAtUtc;
  final DateTime hotReadyTargetAtUtc;
  final DateTime? coldReadyAtUtc;
  final String? coldReadyByStaffId;
  final String? coldReadyByStationId;
  final DateTime? coldEtaAtUtc;
  final String? coldDelayReason;
  final DateTime? hotReadyAtUtc;
  final String? hotReadyByStaffId;
  final String? hotReadyByStationId;
  final DateTime? hotEtaAtUtc;
  final String? hotDelayReason;
  final DateTime? packedAtUtc;
  final String? packedByStaffId;
  final String? packedStationId;
  final int? packedContainerCount;
  final int? packedHotContainers;
  final int? packedColdContainers;
  final int? packedDryContainers;
  final int openVarianceCount;
  final String? externalInvoiceRef;
  final String? invoicePdfMediaId;
  final String? invoicePdfDownloadUrl;
  final List<String> dietaryTags;
  final String? specialInstructions;
  final int lineCount;
  final int packItemCount;
  final DateTime? cancelledAtUtc;
  final String? cancellationReason;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  bool get isColdReady => coldReadyAtUtc != null;

  bool get isHotReady => hotReadyAtUtc != null;

  /// Whether a client **Picked Up** **Handoff** can currently be recorded for
  /// this order (`packed` and `pickup`).
  bool get canRecordClientPickup =>
      status == CateringOrderStatus.packed &&
      fulfillmentType == FulfillmentType.pickup;

  /// Earliest target ready timestamp among zones not yet marked ready, or the
  /// earlier of Cold/Hot targets when both zones are already ready.
  DateTime get earliestPendingReadyTargetAtUtc {
    final cold = coldReadyTargetAtUtc.toUtc();
    final hot = hotReadyTargetAtUtc.toUtc();
    if (!isColdReady && !isHotReady) {
      return cold.isBefore(hot) ? cold : hot;
    }
    if (!isColdReady) return cold;
    if (!isHotReady) return hot;
    return cold.isBefore(hot) ? cold : hot;
  }

  CateringOrderSummary copyWith({
    CateringOrderStatus? status,
    String? clientName,
    Object? clientContactName = _unset,
    Object? clientPhone = _unset,
    FulfillmentType? fulfillmentType,
    Object? deliveryAddress = _unset,
    DateTime? handoffAtUtc,
    Object? handoffLocalDate = _unset,
    DateTime? coldReadyTargetAtUtc,
    DateTime? hotReadyTargetAtUtc,
    Object? coldReadyAtUtc = _unset,
    Object? coldReadyByStaffId = _unset,
    Object? coldReadyByStationId = _unset,
    Object? coldEtaAtUtc = _unset,
    Object? coldDelayReason = _unset,
    Object? hotReadyAtUtc = _unset,
    Object? hotReadyByStaffId = _unset,
    Object? hotReadyByStationId = _unset,
    Object? hotEtaAtUtc = _unset,
    Object? hotDelayReason = _unset,
    Object? packedAtUtc = _unset,
    Object? packedByStaffId = _unset,
    Object? packedStationId = _unset,
    Object? packedContainerCount = _unset,
    Object? packedHotContainers = _unset,
    Object? packedColdContainers = _unset,
    Object? packedDryContainers = _unset,
    int? openVarianceCount,
    Object? externalInvoiceRef = _unset,
    Object? invoicePdfMediaId = _unset,
    Object? invoicePdfDownloadUrl = _unset,
    List<String>? dietaryTags,
    Object? specialInstructions = _unset,
    int? lineCount,
    int? packItemCount,
    Object? cancelledAtUtc = _unset,
    Object? cancellationReason = _unset,
    DateTime? updatedAtUtc,
  }) {
    return CateringOrderSummary(
      id: id,
      orderNumber: orderNumber,
      status: status ?? this.status,
      clientName: clientName ?? this.clientName,
      clientContactName: identical(clientContactName, _unset)
          ? this.clientContactName
          : clientContactName as String?,
      clientPhone: identical(clientPhone, _unset)
          ? this.clientPhone
          : clientPhone as String?,
      fulfillmentType: fulfillmentType ?? this.fulfillmentType,
      deliveryAddress: identical(deliveryAddress, _unset)
          ? this.deliveryAddress
          : deliveryAddress as String?,
      handoffAtUtc: handoffAtUtc ?? this.handoffAtUtc,
      handoffLocalDate: identical(handoffLocalDate, _unset)
          ? this.handoffLocalDate
          : handoffLocalDate as String?,
      coldReadyTargetAtUtc: coldReadyTargetAtUtc ?? this.coldReadyTargetAtUtc,
      hotReadyTargetAtUtc: hotReadyTargetAtUtc ?? this.hotReadyTargetAtUtc,
      coldReadyAtUtc: identical(coldReadyAtUtc, _unset)
          ? this.coldReadyAtUtc
          : coldReadyAtUtc as DateTime?,
      coldReadyByStaffId: identical(coldReadyByStaffId, _unset)
          ? this.coldReadyByStaffId
          : coldReadyByStaffId as String?,
      coldReadyByStationId: identical(coldReadyByStationId, _unset)
          ? this.coldReadyByStationId
          : coldReadyByStationId as String?,
      coldEtaAtUtc: identical(coldEtaAtUtc, _unset)
          ? this.coldEtaAtUtc
          : coldEtaAtUtc as DateTime?,
      coldDelayReason: identical(coldDelayReason, _unset)
          ? this.coldDelayReason
          : coldDelayReason as String?,
      hotReadyAtUtc: identical(hotReadyAtUtc, _unset)
          ? this.hotReadyAtUtc
          : hotReadyAtUtc as DateTime?,
      hotReadyByStaffId: identical(hotReadyByStaffId, _unset)
          ? this.hotReadyByStaffId
          : hotReadyByStaffId as String?,
      hotReadyByStationId: identical(hotReadyByStationId, _unset)
          ? this.hotReadyByStationId
          : hotReadyByStationId as String?,
      hotEtaAtUtc: identical(hotEtaAtUtc, _unset)
          ? this.hotEtaAtUtc
          : hotEtaAtUtc as DateTime?,
      hotDelayReason: identical(hotDelayReason, _unset)
          ? this.hotDelayReason
          : hotDelayReason as String?,
      packedAtUtc: identical(packedAtUtc, _unset)
          ? this.packedAtUtc
          : packedAtUtc as DateTime?,
      packedByStaffId: identical(packedByStaffId, _unset)
          ? this.packedByStaffId
          : packedByStaffId as String?,
      packedStationId: identical(packedStationId, _unset)
          ? this.packedStationId
          : packedStationId as String?,
      packedContainerCount: identical(packedContainerCount, _unset)
          ? this.packedContainerCount
          : packedContainerCount as int?,
      packedHotContainers: identical(packedHotContainers, _unset)
          ? this.packedHotContainers
          : packedHotContainers as int?,
      packedColdContainers: identical(packedColdContainers, _unset)
          ? this.packedColdContainers
          : packedColdContainers as int?,
      packedDryContainers: identical(packedDryContainers, _unset)
          ? this.packedDryContainers
          : packedDryContainers as int?,
      openVarianceCount: openVarianceCount ?? this.openVarianceCount,
      externalInvoiceRef: identical(externalInvoiceRef, _unset)
          ? this.externalInvoiceRef
          : externalInvoiceRef as String?,
      invoicePdfMediaId: identical(invoicePdfMediaId, _unset)
          ? this.invoicePdfMediaId
          : invoicePdfMediaId as String?,
      invoicePdfDownloadUrl: identical(invoicePdfDownloadUrl, _unset)
          ? this.invoicePdfDownloadUrl
          : invoicePdfDownloadUrl as String?,
      dietaryTags: dietaryTags ?? this.dietaryTags,
      specialInstructions: identical(specialInstructions, _unset)
          ? this.specialInstructions
          : specialInstructions as String?,
      lineCount: lineCount ?? this.lineCount,
      packItemCount: packItemCount ?? this.packItemCount,
      cancelledAtUtc: identical(cancelledAtUtc, _unset)
          ? this.cancelledAtUtc
          : cancelledAtUtc as DateTime?,
      cancellationReason: identical(cancellationReason, _unset)
          ? this.cancellationReason
          : cancellationReason as String?,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'orderNumber': orderNumber,
      'status': status.wireValue,
      'clientName': clientName,
      if (clientContactName != null) 'clientContactName': clientContactName,
      if (clientPhone != null) 'clientPhone': clientPhone,
      'fulfillmentType': fulfillmentType.wireValue,
      if (deliveryAddress != null) 'deliveryAddress': deliveryAddress,
      'handoffAtUtc': handoffAtUtc.toUtc().toIso8601String(),
      if (handoffLocalDate != null) 'handoffLocalDate': handoffLocalDate,
      'coldReadyTargetAtUtc': coldReadyTargetAtUtc.toUtc().toIso8601String(),
      'hotReadyTargetAtUtc': hotReadyTargetAtUtc.toUtc().toIso8601String(),
      if (coldReadyAtUtc != null)
        'coldReadyAtUtc': coldReadyAtUtc!.toUtc().toIso8601String(),
      if (coldReadyByStaffId != null) 'coldReadyByStaffId': coldReadyByStaffId,
      if (coldReadyByStationId != null)
        'coldReadyByStationId': coldReadyByStationId,
      if (coldEtaAtUtc != null)
        'coldEtaAtUtc': coldEtaAtUtc!.toUtc().toIso8601String(),
      if (coldDelayReason != null) 'coldDelayReason': coldDelayReason,
      if (hotReadyAtUtc != null)
        'hotReadyAtUtc': hotReadyAtUtc!.toUtc().toIso8601String(),
      if (hotReadyByStaffId != null) 'hotReadyByStaffId': hotReadyByStaffId,
      if (hotReadyByStationId != null)
        'hotReadyByStationId': hotReadyByStationId,
      if (hotEtaAtUtc != null)
        'hotEtaAtUtc': hotEtaAtUtc!.toUtc().toIso8601String(),
      if (hotDelayReason != null) 'hotDelayReason': hotDelayReason,
      if (packedAtUtc != null)
        'packedAtUtc': packedAtUtc!.toUtc().toIso8601String(),
      if (packedByStaffId != null) 'packedByStaffId': packedByStaffId,
      if (packedStationId != null) 'packedStationId': packedStationId,
      if (packedContainerCount != null)
        'packedContainerCount': packedContainerCount,
      if (packedHotContainers != null)
        'packedHotContainers': packedHotContainers,
      if (packedColdContainers != null)
        'packedColdContainers': packedColdContainers,
      if (packedDryContainers != null)
        'packedDryContainers': packedDryContainers,
      'openVarianceCount': openVarianceCount,
      if (externalInvoiceRef != null) 'externalInvoiceRef': externalInvoiceRef,
      if (invoicePdfMediaId != null) 'invoicePdfMediaId': invoicePdfMediaId,
      if (invoicePdfDownloadUrl != null)
        'invoicePdfDownloadUrl': invoicePdfDownloadUrl,
      'dietaryTags': dietaryTags,
      if (specialInstructions != null)
        'specialInstructions': specialInstructions,
      'lineCount': lineCount,
      'packItemCount': packItemCount,
      if (cancelledAtUtc != null)
        'cancelledAtUtc': cancelledAtUtc!.toUtc().toIso8601String(),
      if (cancellationReason != null) 'cancellationReason': cancellationReason,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringOrderSummary &&
        other.id == id &&
        other.orderNumber == orderNumber &&
        other.status == status &&
        other.clientName == clientName &&
        other.clientContactName == clientContactName &&
        other.clientPhone == clientPhone &&
        other.fulfillmentType == fulfillmentType &&
        other.deliveryAddress == deliveryAddress &&
        other.handoffAtUtc.toUtc() == handoffAtUtc.toUtc() &&
        other.handoffLocalDate == handoffLocalDate &&
        other.coldReadyTargetAtUtc.toUtc() == coldReadyTargetAtUtc.toUtc() &&
        other.hotReadyTargetAtUtc.toUtc() == hotReadyTargetAtUtc.toUtc() &&
        other.coldReadyAtUtc?.toUtc() == coldReadyAtUtc?.toUtc() &&
        other.coldReadyByStaffId == coldReadyByStaffId &&
        other.coldReadyByStationId == coldReadyByStationId &&
        other.coldEtaAtUtc?.toUtc() == coldEtaAtUtc?.toUtc() &&
        other.coldDelayReason == coldDelayReason &&
        other.hotReadyAtUtc?.toUtc() == hotReadyAtUtc?.toUtc() &&
        other.hotReadyByStaffId == hotReadyByStaffId &&
        other.hotReadyByStationId == hotReadyByStationId &&
        other.hotEtaAtUtc?.toUtc() == hotEtaAtUtc?.toUtc() &&
        other.hotDelayReason == hotDelayReason &&
        other.packedAtUtc?.toUtc() == packedAtUtc?.toUtc() &&
        other.packedByStaffId == packedByStaffId &&
        other.packedStationId == packedStationId &&
        other.packedContainerCount == packedContainerCount &&
        other.packedHotContainers == packedHotContainers &&
        other.packedColdContainers == packedColdContainers &&
        other.packedDryContainers == packedDryContainers &&
        other.openVarianceCount == openVarianceCount &&
        other.externalInvoiceRef == externalInvoiceRef &&
        other.invoicePdfMediaId == invoicePdfMediaId &&
        other.invoicePdfDownloadUrl == invoicePdfDownloadUrl &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.specialInstructions == specialInstructions &&
        other.lineCount == lineCount &&
        other.packItemCount == packItemCount &&
        other.cancelledAtUtc?.toUtc() == cancelledAtUtc?.toUtc() &&
        other.cancellationReason == cancellationReason &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        orderNumber,
        status,
        clientName,
        clientContactName,
        clientPhone,
        fulfillmentType,
        deliveryAddress,
        handoffAtUtc.toUtc(),
        handoffLocalDate,
        coldReadyTargetAtUtc.toUtc(),
        hotReadyTargetAtUtc.toUtc(),
        coldReadyAtUtc?.toUtc(),
        coldReadyByStaffId,
        coldReadyByStationId,
        coldEtaAtUtc?.toUtc(),
        coldDelayReason,
        hotReadyAtUtc?.toUtc(),
        hotReadyByStaffId,
        hotReadyByStationId,
        hotEtaAtUtc?.toUtc(),
        hotDelayReason,
        packedAtUtc?.toUtc(),
        packedByStaffId,
        packedStationId,
        packedContainerCount,
        packedHotContainers,
        packedColdContainers,
        packedDryContainers,
        openVarianceCount,
        externalInvoiceRef,
        invoicePdfMediaId,
        invoicePdfDownloadUrl,
        Object.hashAll(dietaryTags),
        specialInstructions,
        lineCount,
        packItemCount,
        cancelledAtUtc?.toUtc(),
        cancellationReason,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

/// Full Catering Order detail including ordered Menu Item lines, generated
/// Pack List items, logged Variances, and recorded Handoffs.
@immutable
class CateringOrderDetail {
  const CateringOrderDetail({
    required this.order,
    required this.lines,
    required this.packItems,
    this.variances = const <CateringVariance>[],
    this.handoffs = const <Handoff>[],
  });

  factory CateringOrderDetail.fromJson(Map<String, Object?> json) {
    final rawLines = json['lines']! as List<Object?>;
    final rawPackItems = json['packItems']! as List<Object?>;
    final rawVariances =
        json['variances'] as List<Object?>? ?? const <Object?>[];
    final rawHandoffs = json['handoffs'] as List<Object?>? ?? const <Object?>[];
    return CateringOrderDetail(
      order: CateringOrderSummary.fromJson(
        Map<String, Object?>.from(json['order']! as Map<Object?, Object?>),
      ),
      lines: rawLines
          .map(
            (item) => CateringOrderLine.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      packItems: rawPackItems
          .map(
            (item) => PackItem.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      variances: rawVariances
          .map(
            (item) => CateringVariance.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      handoffs: rawHandoffs
          .map(
            (item) => Handoff.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final CateringOrderSummary order;
  final List<CateringOrderLine> lines;
  final List<PackItem> packItems;
  final List<CateringVariance> variances;
  final List<Handoff> handoffs;

  CateringOrderDetail copyWith({
    CateringOrderSummary? order,
    List<CateringOrderLine>? lines,
    List<PackItem>? packItems,
    List<CateringVariance>? variances,
    List<Handoff>? handoffs,
  }) {
    return CateringOrderDetail(
      order: order ?? this.order,
      lines: lines ?? this.lines,
      packItems: packItems ?? this.packItems,
      variances: variances ?? this.variances,
      handoffs: handoffs ?? this.handoffs,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'order': order.toJson(),
      'lines': lines.map((line) => line.toJson()).toList(growable: false),
      'packItems':
          packItems.map((item) => item.toJson()).toList(growable: false),
      'variances': variances
          .map((variance) => variance.toJson())
          .toList(growable: false),
      'handoffs':
          handoffs.map((handoff) => handoff.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringOrderDetail &&
        other.order == order &&
        _listEquals(other.lines, lines) &&
        _listEquals(other.packItems, packItems) &&
        _listEquals(other.variances, variances) &&
        _listEquals(other.handoffs, handoffs);
  }

  @override
  int get hashCode => Object.hash(
        order,
        Object.hashAll(lines),
        Object.hashAll(packItems),
        Object.hashAll(variances),
        Object.hashAll(handoffs),
      );
}

/// List response returned by `GET /api/v1/catering/orders`, including bistro
/// timezone and default lead-time offsets for client form defaults.
@immutable
class CateringOrderListResponse {
  const CateringOrderListResponse({
    required this.bistroTimezone,
    required this.bistroLocalDate,
    required this.defaultColdLeadMinutes,
    required this.defaultHotLeadMinutes,
    required this.orders,
  });

  factory CateringOrderListResponse.fromJson(Map<String, Object?> json) {
    final rawOrders = json['orders']! as List<Object?>;
    return CateringOrderListResponse(
      bistroTimezone: json['bistroTimezone']! as String,
      bistroLocalDate: json['bistroLocalDate']! as String,
      defaultColdLeadMinutes: json['defaultColdLeadMinutes']! as int,
      defaultHotLeadMinutes: json['defaultHotLeadMinutes']! as int,
      orders: rawOrders
          .map(
            (item) => CateringOrderSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String bistroTimezone;
  final String bistroLocalDate;
  final int defaultColdLeadMinutes;
  final int defaultHotLeadMinutes;
  final List<CateringOrderSummary> orders;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'bistroTimezone': bistroTimezone,
      'bistroLocalDate': bistroLocalDate,
      'defaultColdLeadMinutes': defaultColdLeadMinutes,
      'defaultHotLeadMinutes': defaultHotLeadMinutes,
      'orders': orders.map((order) => order.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringOrderListResponse &&
        other.bistroTimezone == bistroTimezone &&
        other.bistroLocalDate == bistroLocalDate &&
        other.defaultColdLeadMinutes == defaultColdLeadMinutes &&
        other.defaultHotLeadMinutes == defaultHotLeadMinutes &&
        _listEquals(other.orders, orders);
  }

  @override
  int get hashCode => Object.hash(
        bistroTimezone,
        bistroLocalDate,
        defaultColdLeadMinutes,
        defaultHotLeadMinutes,
        Object.hashAll(orders),
      );
}

/// Request payload for `POST /api/v1/catering/orders`.
@immutable
class CreateCateringOrderRequest {
  const CreateCateringOrderRequest({
    required this.clientName,
    required this.fulfillmentType,
    required this.handoffAtUtc,
    required this.lines,
    this.clientContactName,
    this.clientPhone,
    this.deliveryAddress,
    this.coldReadyTargetAtUtc,
    this.hotReadyTargetAtUtc,
    this.externalInvoiceRef,
    this.invoicePdfMediaId,
    this.dietaryTags = const <String>[],
    this.specialInstructions,
    this.status = CateringOrderStatus.scheduled,
  });

  factory CreateCateringOrderRequest.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    final rawLines = json['lines']! as List<Object?>;
    return CreateCateringOrderRequest(
      clientName: json['clientName']! as String,
      clientContactName: json['clientContactName'] as String?,
      clientPhone: json['clientPhone'] as String?,
      fulfillmentType: FulfillmentType.fromWireValue(
        json['fulfillmentType']! as String,
      ),
      deliveryAddress: json['deliveryAddress'] as String?,
      handoffAtUtc: DateTime.parse(json['handoffAtUtc']! as String).toUtc(),
      coldReadyTargetAtUtc: json['coldReadyTargetAtUtc'] == null
          ? null
          : DateTime.parse(json['coldReadyTargetAtUtc']! as String).toUtc(),
      hotReadyTargetAtUtc: json['hotReadyTargetAtUtc'] == null
          ? null
          : DateTime.parse(json['hotReadyTargetAtUtc']! as String).toUtc(),
      externalInvoiceRef: json['externalInvoiceRef'] as String?,
      invoicePdfMediaId: json['invoicePdfMediaId'] as String?,
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      specialInstructions: json['specialInstructions'] as String?,
      status: json['status'] == null
          ? CateringOrderStatus.scheduled
          : CateringOrderStatus.fromWireValue(json['status']! as String),
      lines: rawLines
          .map(
            (item) => CateringOrderLineInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String clientName;
  final String? clientContactName;
  final String? clientPhone;
  final FulfillmentType fulfillmentType;
  final String? deliveryAddress;
  final DateTime handoffAtUtc;
  final DateTime? coldReadyTargetAtUtc;
  final DateTime? hotReadyTargetAtUtc;
  final String? externalInvoiceRef;
  final String? invoicePdfMediaId;
  final List<String> dietaryTags;
  final String? specialInstructions;
  final CateringOrderStatus status;
  final List<CateringOrderLineInput> lines;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'clientName': clientName,
      if (clientContactName != null) 'clientContactName': clientContactName,
      if (clientPhone != null) 'clientPhone': clientPhone,
      'fulfillmentType': fulfillmentType.wireValue,
      if (deliveryAddress != null) 'deliveryAddress': deliveryAddress,
      'handoffAtUtc': handoffAtUtc.toUtc().toIso8601String(),
      if (coldReadyTargetAtUtc != null)
        'coldReadyTargetAtUtc': coldReadyTargetAtUtc!.toUtc().toIso8601String(),
      if (hotReadyTargetAtUtc != null)
        'hotReadyTargetAtUtc': hotReadyTargetAtUtc!.toUtc().toIso8601String(),
      if (externalInvoiceRef != null) 'externalInvoiceRef': externalInvoiceRef,
      if (invoicePdfMediaId != null) 'invoicePdfMediaId': invoicePdfMediaId,
      if (dietaryTags.isNotEmpty) 'dietaryTags': dietaryTags,
      if (specialInstructions != null)
        'specialInstructions': specialInstructions,
      'status': status.wireValue,
      'lines': lines.map((line) => line.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateCateringOrderRequest &&
        other.clientName == clientName &&
        other.clientContactName == clientContactName &&
        other.clientPhone == clientPhone &&
        other.fulfillmentType == fulfillmentType &&
        other.deliveryAddress == deliveryAddress &&
        other.handoffAtUtc.toUtc() == handoffAtUtc.toUtc() &&
        other.coldReadyTargetAtUtc?.toUtc() == coldReadyTargetAtUtc?.toUtc() &&
        other.hotReadyTargetAtUtc?.toUtc() == hotReadyTargetAtUtc?.toUtc() &&
        other.externalInvoiceRef == externalInvoiceRef &&
        other.invoicePdfMediaId == invoicePdfMediaId &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.specialInstructions == specialInstructions &&
        other.status == status &&
        _listEquals(other.lines, lines);
  }

  @override
  int get hashCode => Object.hash(
        clientName,
        clientContactName,
        clientPhone,
        fulfillmentType,
        deliveryAddress,
        handoffAtUtc.toUtc(),
        coldReadyTargetAtUtc?.toUtc(),
        hotReadyTargetAtUtc?.toUtc(),
        externalInvoiceRef,
        invoicePdfMediaId,
        Object.hashAll(dietaryTags),
        specialInstructions,
        status,
        Object.hashAll(lines),
      );
}

/// Request payload for `PUT /api/v1/catering/orders/:id`.
@immutable
class UpdateCateringOrderRequest {
  const UpdateCateringOrderRequest({
    required this.clientName,
    required this.fulfillmentType,
    required this.handoffAtUtc,
    required this.lines,
    this.clientContactName,
    this.clientPhone,
    this.deliveryAddress,
    this.coldReadyTargetAtUtc,
    this.hotReadyTargetAtUtc,
    this.externalInvoiceRef,
    this.invoicePdfMediaId,
    this.dietaryTags = const <String>[],
    this.specialInstructions,
    this.confirmReopenPacked = false,
  });

  factory UpdateCateringOrderRequest.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    final rawLines = json['lines']! as List<Object?>;
    return UpdateCateringOrderRequest(
      clientName: json['clientName']! as String,
      clientContactName: json['clientContactName'] as String?,
      clientPhone: json['clientPhone'] as String?,
      fulfillmentType: FulfillmentType.fromWireValue(
        json['fulfillmentType']! as String,
      ),
      deliveryAddress: json['deliveryAddress'] as String?,
      handoffAtUtc: DateTime.parse(json['handoffAtUtc']! as String).toUtc(),
      coldReadyTargetAtUtc: json['coldReadyTargetAtUtc'] == null
          ? null
          : DateTime.parse(json['coldReadyTargetAtUtc']! as String).toUtc(),
      hotReadyTargetAtUtc: json['hotReadyTargetAtUtc'] == null
          ? null
          : DateTime.parse(json['hotReadyTargetAtUtc']! as String).toUtc(),
      externalInvoiceRef: json['externalInvoiceRef'] as String?,
      invoicePdfMediaId: json['invoicePdfMediaId'] as String?,
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      specialInstructions: json['specialInstructions'] as String?,
      confirmReopenPacked: (json['confirmReopenPacked'] as bool?) ??
          (json['confirm_reopen_packed'] as bool?) ??
          false,
      lines: rawLines
          .map(
            (item) => CateringOrderLineInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String clientName;
  final String? clientContactName;
  final String? clientPhone;
  final FulfillmentType fulfillmentType;
  final String? deliveryAddress;
  final DateTime handoffAtUtc;
  final DateTime? coldReadyTargetAtUtc;
  final DateTime? hotReadyTargetAtUtc;
  final String? externalInvoiceRef;
  final String? invoicePdfMediaId;
  final List<String> dietaryTags;
  final String? specialInstructions;
  final bool confirmReopenPacked;
  final List<CateringOrderLineInput> lines;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'clientName': clientName,
      if (clientContactName != null) 'clientContactName': clientContactName,
      if (clientPhone != null) 'clientPhone': clientPhone,
      'fulfillmentType': fulfillmentType.wireValue,
      if (deliveryAddress != null) 'deliveryAddress': deliveryAddress,
      'handoffAtUtc': handoffAtUtc.toUtc().toIso8601String(),
      if (coldReadyTargetAtUtc != null)
        'coldReadyTargetAtUtc': coldReadyTargetAtUtc!.toUtc().toIso8601String(),
      if (hotReadyTargetAtUtc != null)
        'hotReadyTargetAtUtc': hotReadyTargetAtUtc!.toUtc().toIso8601String(),
      if (externalInvoiceRef != null) 'externalInvoiceRef': externalInvoiceRef,
      if (invoicePdfMediaId != null) 'invoicePdfMediaId': invoicePdfMediaId,
      if (dietaryTags.isNotEmpty) 'dietaryTags': dietaryTags,
      if (specialInstructions != null)
        'specialInstructions': specialInstructions,
      if (confirmReopenPacked) 'confirmReopenPacked': true,
      'lines': lines.map((line) => line.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateCateringOrderRequest &&
        other.clientName == clientName &&
        other.clientContactName == clientContactName &&
        other.clientPhone == clientPhone &&
        other.fulfillmentType == fulfillmentType &&
        other.deliveryAddress == deliveryAddress &&
        other.handoffAtUtc.toUtc() == handoffAtUtc.toUtc() &&
        other.coldReadyTargetAtUtc?.toUtc() == coldReadyTargetAtUtc?.toUtc() &&
        other.hotReadyTargetAtUtc?.toUtc() == hotReadyTargetAtUtc?.toUtc() &&
        other.externalInvoiceRef == externalInvoiceRef &&
        other.invoicePdfMediaId == invoicePdfMediaId &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.specialInstructions == specialInstructions &&
        other.confirmReopenPacked == confirmReopenPacked &&
        _listEquals(other.lines, lines);
  }

  @override
  int get hashCode => Object.hash(
        clientName,
        clientContactName,
        clientPhone,
        fulfillmentType,
        deliveryAddress,
        handoffAtUtc.toUtc(),
        coldReadyTargetAtUtc?.toUtc(),
        hotReadyTargetAtUtc?.toUtc(),
        externalInvoiceRef,
        invoicePdfMediaId,
        Object.hashAll(dietaryTags),
        specialInstructions,
        confirmReopenPacked,
        Object.hashAll(lines),
      );
}

/// Request payload for `POST /api/v1/catering/orders/:id/pack_items`.
@immutable
class CreateAdHocPackItemRequest {
  const CreateAdHocPackItemRequest({
    required this.componentName,
    required this.quantity,
    required this.unitLabel,
    required this.zone,
    required this.prepHorizon,
    this.dietaryTags = const <String>[],
    this.labelTemplate,
    this.packNotes,
  });

  factory CreateAdHocPackItemRequest.fromJson(Map<String, Object?> json) {
    final rawTags = json['dietaryTags'] as List<Object?>? ?? const <Object?>[];
    return CreateAdHocPackItemRequest(
      componentName: json['componentName']! as String,
      quantity: (json['quantity']! as num).toDouble(),
      unitLabel: json['unitLabel']! as String,
      zone: PackZone.fromWireValue(json['zone']! as String),
      prepHorizon: PackPrepHorizon.fromWireValue(
        json['prepHorizon']! as String,
      ),
      dietaryTags: rawTags.cast<String>().toList(growable: false),
      labelTemplate: json['labelTemplate'] as String?,
      packNotes: json['packNotes'] as String?,
    );
  }

  final String componentName;
  final double quantity;
  final String unitLabel;
  final PackZone zone;
  final PackPrepHorizon prepHorizon;
  final List<String> dietaryTags;
  final String? labelTemplate;
  final String? packNotes;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'componentName': componentName,
      'quantity': quantity,
      'unitLabel': unitLabel,
      'zone': zone.wireValue,
      'prepHorizon': prepHorizon.wireValue,
      if (dietaryTags.isNotEmpty) 'dietaryTags': dietaryTags,
      if (labelTemplate != null) 'labelTemplate': labelTemplate,
      if (packNotes != null) 'packNotes': packNotes,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateAdHocPackItemRequest &&
        other.componentName == componentName &&
        other.quantity == quantity &&
        other.unitLabel == unitLabel &&
        other.zone == zone &&
        other.prepHorizon == prepHorizon &&
        _listEquals(other.dietaryTags, dietaryTags) &&
        other.labelTemplate == labelTemplate &&
        other.packNotes == packNotes;
  }

  @override
  int get hashCode => Object.hash(
        componentName,
        quantity,
        unitLabel,
        zone,
        prepHorizon,
        Object.hashAll(dietaryTags),
        labelTemplate,
        packNotes,
      );
}

/// Request payload for `POST /api/v1/catering/orders/:id/cancel`.
@immutable
class CancelCateringOrderRequest {
  const CancelCateringOrderRequest({required this.reason});

  factory CancelCateringOrderRequest.fromJson(Map<String, Object?> json) {
    return CancelCateringOrderRequest(reason: json['reason']! as String);
  }

  final String reason;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'reason': reason,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CancelCateringOrderRequest && other.reason == reason;
  }

  @override
  int get hashCode => reason.hashCode;
}

/// Request payload for `POST /api/v1/catering/orders/:id/kitchen_readiness`.
@immutable
class UpdateKitchenReadinessRequest {
  const UpdateKitchenReadinessRequest({
    required this.zone,
    required this.action,
    this.etaAtUtc,
    this.delayReason,
  });

  factory UpdateKitchenReadinessRequest.fromJson(Map<String, Object?> json) {
    return UpdateKitchenReadinessRequest(
      zone: KitchenReadinessZone.fromWireValue(json['zone']! as String),
      action: KitchenReadinessAction.fromWireValue(json['action']! as String),
      etaAtUtc: json['etaAtUtc'] == null
          ? null
          : DateTime.parse(json['etaAtUtc']! as String).toUtc(),
      delayReason: json['delayReason'] as String?,
    );
  }

  final KitchenReadinessZone zone;
  final KitchenReadinessAction action;
  final DateTime? etaAtUtc;
  final String? delayReason;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'zone': zone.wireValue,
      'action': action.wireValue,
      if (etaAtUtc != null) 'etaAtUtc': etaAtUtc!.toUtc().toIso8601String(),
      if (delayReason != null) 'delayReason': delayReason,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateKitchenReadinessRequest &&
        other.zone == zone &&
        other.action == action &&
        other.etaAtUtc?.toUtc() == etaAtUtc?.toUtc() &&
        other.delayReason == delayReason;
  }

  @override
  int get hashCode => Object.hash(
        zone,
        action,
        etaAtUtc?.toUtc(),
        delayReason,
      );
}

/// Persisted Variance recorded on either a Catering Order's Pack Item or a
/// Handoff (exclusive XOR between [packItemId] and [handoffId]).
@immutable
class CateringVariance {
  const CateringVariance({
    required this.id,
    required this.cateringOrderId,
    required this.varianceType,
    required this.reason,
    required this.status,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.packItemId,
    this.handoffId,
    this.packItemComponentName,
    this.substitutionNote,
    this.staffMemberId,
    this.staffMemberName,
    this.stationId,
    this.resolvedByStaffId,
    this.resolvedByStaffName,
    this.resolvedAtUtc,
    this.resolutionNote,
  }) : assert(
          (packItemId != null) != (handoffId != null),
          'CateringVariance requires exactly one of packItemId or handoffId.',
        );

  factory CateringVariance.fromJson(Map<String, Object?> json) {
    final packItemId = json['packItemId'] as String?;
    final handoffId = json['handoffId'] as String?;
    final scopeError = validateVarianceScope(
      packItemId: packItemId,
      handoffId: handoffId,
    );
    if (scopeError != null) {
      throw FormatException(scopeError.message);
    }
    return CateringVariance(
      id: json['id']! as String,
      cateringOrderId: json['cateringOrderId']! as String,
      packItemId: packItemId,
      handoffId: handoffId,
      packItemComponentName: json['packItemComponentName'] as String?,
      varianceType: VarianceType.fromWireValue(json['varianceType']! as String),
      reason: json['reason']! as String,
      substitutionNote: json['substitutionNote'] as String?,
      staffMemberId: json['staffMemberId'] as String?,
      staffMemberName: json['staffMemberName'] as String?,
      stationId: json['stationId'] as String?,
      status: VarianceStatus.fromWireValue(json['status']! as String),
      resolvedByStaffId: json['resolvedByStaffId'] as String?,
      resolvedByStaffName: json['resolvedByStaffName'] as String?,
      resolvedAtUtc: json['resolvedAtUtc'] == null
          ? null
          : DateTime.parse(json['resolvedAtUtc']! as String).toUtc(),
      resolutionNote: json['resolutionNote'] as String?,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String cateringOrderId;
  final String? packItemId;
  final String? handoffId;
  final String? packItemComponentName;
  final VarianceType varianceType;
  final String reason;
  final String? substitutionNote;
  final String? staffMemberId;
  final String? staffMemberName;
  final String? stationId;
  final VarianceStatus status;
  final String? resolvedByStaffId;
  final String? resolvedByStaffName;
  final DateTime? resolvedAtUtc;
  final String? resolutionNote;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  /// Scope of this unified Variance (`pack_item` or `handoff`).
  VarianceScope get scope =>
      handoffId != null ? VarianceScope.handoff : VarianceScope.packItem;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'cateringOrderId': cateringOrderId,
      'scope': scope.wireValue,
      if (packItemId != null) 'packItemId': packItemId,
      if (handoffId != null) 'handoffId': handoffId,
      if (packItemComponentName != null)
        'packItemComponentName': packItemComponentName,
      'varianceType': varianceType.wireValue,
      'reason': reason,
      if (substitutionNote != null) 'substitutionNote': substitutionNote,
      if (staffMemberId != null) 'staffMemberId': staffMemberId,
      if (staffMemberName != null) 'staffMemberName': staffMemberName,
      if (stationId != null) 'stationId': stationId,
      'status': status.wireValue,
      if (resolvedByStaffId != null) 'resolvedByStaffId': resolvedByStaffId,
      if (resolvedByStaffName != null)
        'resolvedByStaffName': resolvedByStaffName,
      if (resolvedAtUtc != null)
        'resolvedAtUtc': resolvedAtUtc!.toUtc().toIso8601String(),
      if (resolutionNote != null) 'resolutionNote': resolutionNote,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringVariance &&
        other.id == id &&
        other.cateringOrderId == cateringOrderId &&
        other.packItemId == packItemId &&
        other.handoffId == handoffId &&
        other.packItemComponentName == packItemComponentName &&
        other.varianceType == varianceType &&
        other.reason == reason &&
        other.substitutionNote == substitutionNote &&
        other.staffMemberId == staffMemberId &&
        other.staffMemberName == staffMemberName &&
        other.stationId == stationId &&
        other.status == status &&
        other.resolvedByStaffId == resolvedByStaffId &&
        other.resolvedByStaffName == resolvedByStaffName &&
        other.resolvedAtUtc?.toUtc() == resolvedAtUtc?.toUtc() &&
        other.resolutionNote == resolutionNote &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        cateringOrderId,
        packItemId,
        handoffId,
        packItemComponentName,
        varianceType,
        reason,
        substitutionNote,
        staffMemberId,
        staffMemberName,
        stationId,
        status,
        resolvedByStaffId,
        resolvedByStaffName,
        resolvedAtUtc?.toUtc(),
        resolutionNote,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

/// First-class custody transfer record (`driver_load` or `client_pickup`) for
/// a Catering Order.
@immutable
class Handoff {
  const Handoff({
    required this.id,
    required this.cateringOrderId,
    required this.handoffType,
    required this.expectedContainerCount,
    required this.actualContainerCount,
    required this.staffMemberId,
    required this.occurredAtUtc,
    this.tripId,
    this.recipientName,
    this.note,
    this.staffMemberName,
    this.stationId,
  });

  factory Handoff.fromJson(Map<String, Object?> json) {
    return Handoff(
      id: json['id']! as String,
      cateringOrderId: json['cateringOrderId']! as String,
      tripId: json['tripId'] as String?,
      handoffType: HandoffType.fromWireValue(json['handoffType']! as String),
      expectedContainerCount: json['expectedContainerCount']! as int,
      actualContainerCount: json['actualContainerCount']! as int,
      recipientName: json['recipientName'] as String?,
      note: json['note'] as String?,
      staffMemberId: json['staffMemberId']! as String,
      staffMemberName: json['staffMemberName'] as String?,
      stationId: json['stationId'] as String?,
      occurredAtUtc: DateTime.parse(json['occurredAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String cateringOrderId;
  final String? tripId;
  final HandoffType handoffType;
  final int expectedContainerCount;
  final int actualContainerCount;
  final String? recipientName;
  final String? note;
  final String staffMemberId;
  final String? staffMemberName;
  final String? stationId;
  final DateTime occurredAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'cateringOrderId': cateringOrderId,
      if (tripId != null) 'tripId': tripId,
      'handoffType': handoffType.wireValue,
      'expectedContainerCount': expectedContainerCount,
      'actualContainerCount': actualContainerCount,
      if (recipientName != null) 'recipientName': recipientName,
      if (note != null) 'note': note,
      'staffMemberId': staffMemberId,
      if (staffMemberName != null) 'staffMemberName': staffMemberName,
      if (stationId != null) 'stationId': stationId,
      'occurredAtUtc': occurredAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Handoff &&
        other.id == id &&
        other.cateringOrderId == cateringOrderId &&
        other.tripId == tripId &&
        other.handoffType == handoffType &&
        other.expectedContainerCount == expectedContainerCount &&
        other.actualContainerCount == actualContainerCount &&
        other.recipientName == recipientName &&
        other.note == note &&
        other.staffMemberId == staffMemberId &&
        other.staffMemberName == staffMemberName &&
        other.stationId == stationId &&
        other.occurredAtUtc.toUtc() == occurredAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        cateringOrderId,
        tripId,
        handoffType,
        expectedContainerCount,
        actualContainerCount,
        recipientName,
        note,
        staffMemberId,
        staffMemberName,
        stationId,
        occurredAtUtc.toUtc(),
      );
}

/// Request payload for `POST /api/v1/catering/orders/:id/client_pickup`.
@immutable
class RecordClientPickupRequest {
  const RecordClientPickupRequest({
    this.recipientName,
    this.note,
  });

  factory RecordClientPickupRequest.fromJson(Map<String, Object?> json) {
    return RecordClientPickupRequest(
      recipientName: json['recipientName'] as String?,
      note: json['note'] as String?,
    );
  }

  final String? recipientName;
  final String? note;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      if (recipientName != null) 'recipientName': recipientName,
      if (note != null) 'note': note,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RecordClientPickupRequest &&
        other.recipientName == recipientName &&
        other.note == note;
  }

  @override
  int get hashCode => Object.hash(recipientName, note);
}

/// Request payload for `PATCH /api/v1/catering/orders/:id/pack_items/:item_id`.
@immutable
class ResolvePackItemRequest {
  const ResolvePackItemRequest({
    required this.status,
    this.reason,
    this.substitutionNote,
  });

  factory ResolvePackItemRequest.fromJson(Map<String, Object?> json) {
    return ResolvePackItemRequest(
      status: PackItemStatus.fromWireValue(json['status']! as String),
      reason: json['reason'] as String?,
      substitutionNote: json['substitutionNote'] as String?,
    );
  }

  final PackItemStatus status;
  final String? reason;
  final String? substitutionNote;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status.wireValue,
      if (reason != null) 'reason': reason,
      if (substitutionNote != null) 'substitutionNote': substitutionNote,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ResolvePackItemRequest &&
        other.status == status &&
        other.reason == reason &&
        other.substitutionNote == substitutionNote;
  }

  @override
  int get hashCode => Object.hash(status, reason, substitutionNote);
}

/// Request payload for
/// `PATCH /api/v1/catering/orders/:id/variances/:variance_id`.
@immutable
class UpdateVarianceRequest {
  const UpdateVarianceRequest({
    required this.status,
    this.resolutionNote,
  });

  factory UpdateVarianceRequest.fromJson(Map<String, Object?> json) {
    return UpdateVarianceRequest(
      status: VarianceStatus.fromWireValue(json['status']! as String),
      resolutionNote: json['resolutionNote'] as String?,
    );
  }

  final VarianceStatus status;
  final String? resolutionNote;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status.wireValue,
      if (resolutionNote != null) 'resolutionNote': resolutionNote,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateVarianceRequest &&
        other.status == status &&
        other.resolutionNote == resolutionNote;
  }

  @override
  int get hashCode => Object.hash(status, resolutionNote);
}

/// Request payload for `POST /api/v1/catering/orders/:id/pack`.
@immutable
class MarkOrderPackedRequest {
  const MarkOrderPackedRequest({
    required this.containerCount,
    this.hotContainers,
    this.coldContainers,
    this.dryContainers,
  });

  factory MarkOrderPackedRequest.fromJson(Map<String, Object?> json) {
    return MarkOrderPackedRequest(
      containerCount: json['containerCount']! as int,
      hotContainers: json['hotContainers'] as int?,
      coldContainers: json['coldContainers'] as int?,
      dryContainers: json['dryContainers'] as int?,
    );
  }

  final int containerCount;
  final int? hotContainers;
  final int? coldContainers;
  final int? dryContainers;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'containerCount': containerCount,
      if (hotContainers != null) 'hotContainers': hotContainers,
      if (coldContainers != null) 'coldContainers': coldContainers,
      if (dryContainers != null) 'dryContainers': dryContainers,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MarkOrderPackedRequest &&
        other.containerCount == containerCount &&
        other.hotContainers == hotContainers &&
        other.coldContainers == coldContainers &&
        other.dryContainers == dryContainers;
  }

  @override
  int get hashCode => Object.hash(
        containerCount,
        hotContainers,
        coldContainers,
        dryContainers,
      );
}

const Object _unset = Object();

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
