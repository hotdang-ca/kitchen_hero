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
  if (request.clientName.trim().isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Client name is required.',
    );
  }
  if (request.fulfillmentType == FulfillmentType.delivery &&
      (request.deliveryAddress == null ||
          request.deliveryAddress!.trim().isEmpty)) {
    return (
      code: ApiErrorCodes.deliveryAddressRequired,
      message: 'Delivery address is required for delivery orders.',
    );
  }
  if (request.status != CateringOrderStatus.draft &&
      request.status != CateringOrderStatus.scheduled) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'New Catering Orders must start as "draft" or "scheduled".',
    );
  }
  if (request.lines.isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Catering Order requires at least one Menu Item line.',
    );
  }
  for (var i = 0; i < request.lines.length; i++) {
    final line = request.lines[i];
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
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  /// Human-readable quantity + unit label (e.g., `450g`, `2 tongs`).
  String get formattedQuantity => formatPackQuantity(quantity, unitLabel);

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
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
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
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      );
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
      coldReadyTargetAtUtc:
          DateTime.parse(json['coldReadyTargetAtUtc']! as String).toUtc(),
      hotReadyTargetAtUtc:
          DateTime.parse(json['hotReadyTargetAtUtc']! as String).toUtc(),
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
  final DateTime coldReadyTargetAtUtc;
  final DateTime hotReadyTargetAtUtc;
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
      'coldReadyTargetAtUtc': coldReadyTargetAtUtc.toUtc().toIso8601String(),
      'hotReadyTargetAtUtc': hotReadyTargetAtUtc.toUtc().toIso8601String(),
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
        other.coldReadyTargetAtUtc.toUtc() == coldReadyTargetAtUtc.toUtc() &&
        other.hotReadyTargetAtUtc.toUtc() == hotReadyTargetAtUtc.toUtc() &&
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
        coldReadyTargetAtUtc.toUtc(),
        hotReadyTargetAtUtc.toUtc(),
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

/// Full Catering Order detail including ordered Menu Item lines and generated
/// Pack List items.
@immutable
class CateringOrderDetail {
  const CateringOrderDetail({
    required this.order,
    required this.lines,
    required this.packItems,
  });

  factory CateringOrderDetail.fromJson(Map<String, Object?> json) {
    final rawLines = json['lines']! as List<Object?>;
    final rawPackItems = json['packItems']! as List<Object?>;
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
    );
  }

  final CateringOrderSummary order;
  final List<CateringOrderLine> lines;
  final List<PackItem> packItems;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'order': order.toJson(),
      'lines': lines.map((line) => line.toJson()).toList(growable: false),
      'packItems':
          packItems.map((item) => item.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CateringOrderDetail &&
        other.order == order &&
        _listEquals(other.lines, lines) &&
        _listEquals(other.packItems, packItems);
  }

  @override
  int get hashCode => Object.hash(
        order,
        Object.hashAll(lines),
        Object.hashAll(packItems),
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

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
