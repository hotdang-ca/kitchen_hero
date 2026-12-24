import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/checklist_run_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/trip_contracts.dart';
import 'package:meta/meta.dart';

/// Canonical REST paths for Manager/Admin History tables and CSV exports.
const String historyChecklistsPath = '/api/v1/history/checklists';
const String historyChecklistsExportPath = '/api/v1/history/checklists/export';
const String historyTripsPath = '/api/v1/history/trips';
const String historyTripsExportPath = '/api/v1/history/trips/export';
const String historyFulfillmentPath = '/api/v1/history/fulfillment';
const String historyFulfillmentExportPath =
    '/api/v1/history/fulfillment/export';

/// Pagination and CSV export guardrails for History endpoints.
const int defaultHistoryPageSize = 50;
const int maxHistoryPageSize = 100;
const int defaultHistoryWindowDays = 30;
const int maxHistoryCsvRows = 5000;
const String historyCsvContentType = 'text/csv; charset=utf-8';

/// Historical terminal **Trip** stages eligible for the Trips & Mileage
/// History view.
const Set<TripStage> historicalTripStages = <TripStage>{
  TripStage.parked,
  TripStage.forceClosed,
  TripStage.cancelled,
};

/// Server-generated UTF-8 CSV export payload returned by History export
/// endpoints.
@immutable
class CsvExportResult {
  const CsvExportResult({
    required this.filename,
    required this.csvContent,
    this.contentType = historyCsvContentType,
  });

  final String filename;
  final String csvContent;
  final String contentType;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CsvExportResult &&
        other.filename == filename &&
        other.csvContent == csvContent &&
        other.contentType == contentType;
  }

  @override
  int get hashCode => Object.hash(filename, csvContent, contentType);
}

/// Paginated response envelope shared by all three History views.
@immutable
class PaginatedHistoryResponse<T> {
  const PaginatedHistoryResponse({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.totalCount,
    required this.hasNextPage,
    required this.fromDate,
    required this.toDate,
    required this.bistroTimezone,
  });

  factory PaginatedHistoryResponse.fromJson(
    Map<String, Object?> json,
    T Function(Map<String, Object?>) itemFromJson,
  ) {
    final rawItems = json['items'];
    if (rawItems is! List<Object?>) {
      throw const FormatException('Field "items" must be a JSON array.');
    }
    return PaginatedHistoryResponse<T>(
      items: rawItems
          .map(
            (item) => itemFromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      page: (json['page']! as num).toInt(),
      pageSize: (json['pageSize']! as num).toInt(),
      totalCount: (json['totalCount']! as num).toInt(),
      hasNextPage: json['hasNextPage']! as bool,
      fromDate: json['fromDate']! as String,
      toDate: json['toDate']! as String,
      bistroTimezone: json['bistroTimezone']! as String,
    );
  }

  final List<T> items;
  final int page;
  final int pageSize;
  final int totalCount;
  final bool hasNextPage;
  final String fromDate;
  final String toDate;
  final String bistroTimezone;

  Map<String, Object?> toJson(Map<String, Object?> Function(T) itemToJson) {
    return <String, Object?>{
      'items': items.map(itemToJson).toList(growable: false),
      'page': page,
      'pageSize': pageSize,
      'totalCount': totalCount,
      'hasNextPage': hasNextPage,
      'fromDate': fromDate,
      'toDate': toDate,
      'bistroTimezone': bistroTimezone,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PaginatedHistoryResponse<T> &&
        other.page == page &&
        other.pageSize == pageSize &&
        other.totalCount == totalCount &&
        other.hasNextPage == hasNextPage &&
        other.fromDate == fromDate &&
        other.toDate == toDate &&
        other.bistroTimezone == bistroTimezone &&
        _listEquals(other.items, items);
  }

  @override
  int get hashCode => Object.hash(
        page,
        pageSize,
        totalCount,
        hasNextPage,
        fromDate,
        toDate,
        bistroTimezone,
        Object.hashAll(items),
      );
}

/// Filter parameters for **Checklists** History and CSV export.
@immutable
class ChecklistHistoryFilter {
  const ChecklistHistoryFilter({
    this.fromDate,
    this.toDate,
    this.templateId,
    this.status,
    this.page = 1,
    this.pageSize = defaultHistoryPageSize,
  });

  final String? fromDate;
  final String? toDate;
  final String? templateId;
  final ChecklistRunStatus? status;
  final int page;
  final int pageSize;

  Map<String, String> toQueryParameters({bool includePagination = true}) {
    return <String, String>{
      if (fromDate != null && fromDate!.trim().isNotEmpty)
        'from': fromDate!.trim(),
      if (toDate != null && toDate!.trim().isNotEmpty) 'to': toDate!.trim(),
      if (templateId != null && templateId!.trim().isNotEmpty)
        'templateId': templateId!.trim(),
      if (status != null) 'status': status!.wireValue,
      if (includePagination) 'page': page.toString(),
      if (includePagination) 'pageSize': pageSize.toString(),
    };
  }
}

/// Single row in the **Checklists** History table.
@immutable
class ChecklistHistoryRow {
  const ChecklistHistoryRow({
    required this.runId,
    required this.scheduledDate,
    required this.templateId,
    required this.templateTitle,
    required this.status,
    required this.completedItemCount,
    required this.totalItemCount,
    required this.contributingStaffNames,
    required this.outOfRangeCount,
    this.dueAtUtc,
    this.completedAtUtc,
    this.latenessMinutes,
  });

  factory ChecklistHistoryRow.fromJson(Map<String, Object?> json) {
    final rawStaff = json['contributingStaffNames'];
    if (rawStaff is! List<Object?>) {
      throw const FormatException(
        'Field "contributingStaffNames" must be a JSON array.',
      );
    }
    return ChecklistHistoryRow(
      runId: json['runId']! as String,
      scheduledDate: json['scheduledDate']! as String,
      templateId: json['templateId']! as String,
      templateTitle: json['templateTitle']! as String,
      status: ChecklistRunStatus.fromWireValue(json['status']! as String),
      dueAtUtc: json['dueAtUtc'] == null
          ? null
          : DateTime.parse(json['dueAtUtc']! as String).toUtc(),
      completedAtUtc: json['completedAtUtc'] == null
          ? null
          : DateTime.parse(json['completedAtUtc']! as String).toUtc(),
      latenessMinutes: (json['latenessMinutes'] as num?)?.toInt(),
      completedItemCount: (json['completedItemCount']! as num).toInt(),
      totalItemCount: (json['totalItemCount']! as num).toInt(),
      contributingStaffNames: rawStaff.cast<String>().toList(growable: false),
      outOfRangeCount: (json['outOfRangeCount']! as num).toInt(),
    );
  }

  final String runId;
  final String scheduledDate;
  final String templateId;
  final String templateTitle;
  final ChecklistRunStatus status;
  final DateTime? dueAtUtc;
  final DateTime? completedAtUtc;
  final int? latenessMinutes;
  final int completedItemCount;
  final int totalItemCount;
  final List<String> contributingStaffNames;
  final int outOfRangeCount;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'runId': runId,
      'scheduledDate': scheduledDate,
      'templateId': templateId,
      'templateTitle': templateTitle,
      'status': status.wireValue,
      if (dueAtUtc != null) 'dueAtUtc': dueAtUtc!.toUtc().toIso8601String(),
      if (completedAtUtc != null)
        'completedAtUtc': completedAtUtc!.toUtc().toIso8601String(),
      if (latenessMinutes != null) 'latenessMinutes': latenessMinutes,
      'completedItemCount': completedItemCount,
      'totalItemCount': totalItemCount,
      'contributingStaffNames': contributingStaffNames,
      'outOfRangeCount': outOfRangeCount,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistHistoryRow &&
        other.runId == runId &&
        other.scheduledDate == scheduledDate &&
        other.templateId == templateId &&
        other.templateTitle == templateTitle &&
        other.status == status &&
        other.dueAtUtc?.toUtc() == dueAtUtc?.toUtc() &&
        other.completedAtUtc?.toUtc() == completedAtUtc?.toUtc() &&
        other.latenessMinutes == latenessMinutes &&
        other.completedItemCount == completedItemCount &&
        other.totalItemCount == totalItemCount &&
        _listEquals(other.contributingStaffNames, contributingStaffNames) &&
        other.outOfRangeCount == outOfRangeCount;
  }

  @override
  int get hashCode => Object.hash(
        runId,
        scheduledDate,
        templateId,
        templateTitle,
        status,
        dueAtUtc?.toUtc(),
        completedAtUtc?.toUtc(),
        latenessMinutes,
        completedItemCount,
        totalItemCount,
        Object.hashAll(contributingStaffNames),
        outOfRangeCount,
      );
}

/// Filter parameters for **Trips & Mileage** History and CSV export.
@immutable
class TripHistoryFilter {
  const TripHistoryFilter({
    this.fromDate,
    this.toDate,
    this.vehicleId,
    this.driverStaffId,
    this.purpose,
    this.stage,
    this.page = 1,
    this.pageSize = defaultHistoryPageSize,
  });

  final String? fromDate;
  final String? toDate;
  final String? vehicleId;
  final String? driverStaffId;
  final TripPurpose? purpose;
  final TripStage? stage;
  final int page;
  final int pageSize;

  Map<String, String> toQueryParameters({bool includePagination = true}) {
    return <String, String>{
      if (fromDate != null && fromDate!.trim().isNotEmpty)
        'from': fromDate!.trim(),
      if (toDate != null && toDate!.trim().isNotEmpty) 'to': toDate!.trim(),
      if (vehicleId != null && vehicleId!.trim().isNotEmpty)
        'vehicleId': vehicleId!.trim(),
      if (driverStaffId != null && driverStaffId!.trim().isNotEmpty)
        'driverStaffId': driverStaffId!.trim(),
      if (purpose != null) 'purpose': purpose!.wireValue,
      if (stage != null) 'stage': stage!.wireValue,
      if (includePagination) 'page': page.toString(),
      if (includePagination) 'pageSize': pageSize.toString(),
    };
  }
}

/// Single row in the **Trips & Mileage** History table.
@immutable
class TripHistoryRow {
  const TripHistoryRow({
    required this.tripId,
    required this.tripDate,
    required this.vehicleId,
    required this.vehicleName,
    required this.vehicleLicensePlate,
    required this.driverStaffId,
    required this.driverName,
    required this.purpose,
    required this.stage,
    required this.stopCount,
    required this.linkedOrderNumbers,
    required this.conditionFlagCount,
    this.purposeNote,
    this.startOdometer,
    this.endOdometer,
    this.totalDistanceKm,
    this.forceCloseNote,
    this.startedAtUtc,
    this.endedAtUtc,
  });

  factory TripHistoryRow.fromJson(Map<String, Object?> json) {
    final rawOrders = json['linkedOrderNumbers'];
    if (rawOrders is! List<Object?>) {
      throw const FormatException(
        'Field "linkedOrderNumbers" must be a JSON array.',
      );
    }
    return TripHistoryRow(
      tripId: json['tripId']! as String,
      tripDate: json['tripDate']! as String,
      vehicleId: json['vehicleId']! as String,
      vehicleName: json['vehicleName']! as String,
      vehicleLicensePlate: json['vehicleLicensePlate']! as String,
      driverStaffId: json['driverStaffId']! as String,
      driverName: json['driverName']! as String,
      purpose: TripPurpose.fromWireValue(json['purpose']! as String),
      purposeNote: json['purposeNote'] as String?,
      stage: TripStage.fromWireValue(json['stage']! as String),
      startOdometer: (json['startOdometer'] as num?)?.toInt(),
      endOdometer: (json['endOdometer'] as num?)?.toInt(),
      totalDistanceKm: (json['totalDistanceKm'] as num?)?.toInt(),
      stopCount: (json['stopCount']! as num).toInt(),
      linkedOrderNumbers: rawOrders.cast<String>().toList(growable: false),
      conditionFlagCount: (json['conditionFlagCount']! as num).toInt(),
      forceCloseNote: json['forceCloseNote'] as String?,
      startedAtUtc: json['startedAtUtc'] == null
          ? null
          : DateTime.parse(json['startedAtUtc']! as String).toUtc(),
      endedAtUtc: json['endedAtUtc'] == null
          ? null
          : DateTime.parse(json['endedAtUtc']! as String).toUtc(),
    );
  }

  final String tripId;
  final String tripDate;
  final String vehicleId;
  final String vehicleName;
  final String vehicleLicensePlate;
  final String driverStaffId;
  final String driverName;
  final TripPurpose purpose;
  final String? purposeNote;
  final TripStage stage;
  final int? startOdometer;
  final int? endOdometer;
  final int? totalDistanceKm;
  final int stopCount;
  final List<String> linkedOrderNumbers;
  final int conditionFlagCount;
  final String? forceCloseNote;
  final DateTime? startedAtUtc;
  final DateTime? endedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'tripId': tripId,
      'tripDate': tripDate,
      'vehicleId': vehicleId,
      'vehicleName': vehicleName,
      'vehicleLicensePlate': vehicleLicensePlate,
      'driverStaffId': driverStaffId,
      'driverName': driverName,
      'purpose': purpose.wireValue,
      if (purposeNote != null) 'purposeNote': purposeNote,
      'stage': stage.wireValue,
      if (startOdometer != null) 'startOdometer': startOdometer,
      if (endOdometer != null) 'endOdometer': endOdometer,
      if (totalDistanceKm != null) 'totalDistanceKm': totalDistanceKm,
      'stopCount': stopCount,
      'linkedOrderNumbers': linkedOrderNumbers,
      'conditionFlagCount': conditionFlagCount,
      if (forceCloseNote != null) 'forceCloseNote': forceCloseNote,
      if (startedAtUtc != null)
        'startedAtUtc': startedAtUtc!.toUtc().toIso8601String(),
      if (endedAtUtc != null)
        'endedAtUtc': endedAtUtc!.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TripHistoryRow &&
        other.tripId == tripId &&
        other.tripDate == tripDate &&
        other.vehicleId == vehicleId &&
        other.vehicleName == vehicleName &&
        other.vehicleLicensePlate == vehicleLicensePlate &&
        other.driverStaffId == driverStaffId &&
        other.driverName == driverName &&
        other.purpose == purpose &&
        other.purposeNote == purposeNote &&
        other.stage == stage &&
        other.startOdometer == startOdometer &&
        other.endOdometer == endOdometer &&
        other.totalDistanceKm == totalDistanceKm &&
        other.stopCount == stopCount &&
        _listEquals(other.linkedOrderNumbers, linkedOrderNumbers) &&
        other.conditionFlagCount == conditionFlagCount &&
        other.forceCloseNote == forceCloseNote &&
        other.startedAtUtc?.toUtc() == startedAtUtc?.toUtc() &&
        other.endedAtUtc?.toUtc() == endedAtUtc?.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        tripId,
        tripDate,
        vehicleId,
        vehicleName,
        vehicleLicensePlate,
        driverStaffId,
        driverName,
        purpose,
        purposeNote,
        stage,
        startOdometer,
        endOdometer,
        totalDistanceKm,
        stopCount,
        Object.hashAll(linkedOrderNumbers),
        conditionFlagCount,
        forceCloseNote,
        startedAtUtc?.toUtc(),
        endedAtUtc?.toUtc(),
      );
}

/// Filter parameters for **Fulfillment & Variances** History and CSV export.
@immutable
class FulfillmentHistoryFilter {
  const FulfillmentHistoryFilter({
    this.fromDate,
    this.toDate,
    this.search,
    this.status,
    this.hasVariancesOnly = false,
    this.page = 1,
    this.pageSize = defaultHistoryPageSize,
  });

  final String? fromDate;
  final String? toDate;
  final String? search;
  final CateringOrderStatus? status;
  final bool hasVariancesOnly;
  final int page;
  final int pageSize;

  Map<String, String> toQueryParameters({bool includePagination = true}) {
    return <String, String>{
      if (fromDate != null && fromDate!.trim().isNotEmpty)
        'from': fromDate!.trim(),
      if (toDate != null && toDate!.trim().isNotEmpty) 'to': toDate!.trim(),
      if (search != null && search!.trim().isNotEmpty) 'search': search!.trim(),
      if (status != null) 'status': status!.wireValue,
      if (hasVariancesOnly) 'hasVariancesOnly': 'true',
      if (includePagination) 'page': page.toString(),
      if (includePagination) 'pageSize': pageSize.toString(),
    };
  }
}

/// Single row in the **Fulfillment & Variances** History table.
@immutable
class FulfillmentHistoryRow {
  const FulfillmentHistoryRow({
    required this.orderId,
    required this.orderNumber,
    required this.clientName,
    required this.fulfillmentType,
    required this.status,
    required this.handoffAtUtc,
    required this.varianceCount,
    required this.openVarianceCount,
    this.packedAtUtc,
    this.loadedAtUtc,
    this.deliveredAtUtc,
    this.pickedUpAtUtc,
    this.fulfillmentDeltaMinutes,
    this.varianceSummary,
  });

  factory FulfillmentHistoryRow.fromJson(Map<String, Object?> json) {
    return FulfillmentHistoryRow(
      orderId: json['orderId']! as String,
      orderNumber: json['orderNumber']! as String,
      clientName: json['clientName']! as String,
      fulfillmentType: FulfillmentType.fromWireValue(
        json['fulfillmentType']! as String,
      ),
      status: CateringOrderStatus.fromWireValue(json['status']! as String),
      handoffAtUtc: DateTime.parse(json['handoffAtUtc']! as String).toUtc(),
      packedAtUtc: json['packedAtUtc'] == null
          ? null
          : DateTime.parse(json['packedAtUtc']! as String).toUtc(),
      loadedAtUtc: json['loadedAtUtc'] == null
          ? null
          : DateTime.parse(json['loadedAtUtc']! as String).toUtc(),
      deliveredAtUtc: json['deliveredAtUtc'] == null
          ? null
          : DateTime.parse(json['deliveredAtUtc']! as String).toUtc(),
      pickedUpAtUtc: json['pickedUpAtUtc'] == null
          ? null
          : DateTime.parse(json['pickedUpAtUtc']! as String).toUtc(),
      fulfillmentDeltaMinutes:
          (json['fulfillmentDeltaMinutes'] as num?)?.toInt(),
      varianceCount: (json['varianceCount']! as num).toInt(),
      openVarianceCount: (json['openVarianceCount']! as num).toInt(),
      varianceSummary: json['varianceSummary'] as String?,
    );
  }

  final String orderId;
  final String orderNumber;
  final String clientName;
  final FulfillmentType fulfillmentType;
  final CateringOrderStatus status;
  final DateTime handoffAtUtc;
  final DateTime? packedAtUtc;
  final DateTime? loadedAtUtc;
  final DateTime? deliveredAtUtc;
  final DateTime? pickedUpAtUtc;
  final int? fulfillmentDeltaMinutes;
  final int varianceCount;
  final int openVarianceCount;
  final String? varianceSummary;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'orderId': orderId,
      'orderNumber': orderNumber,
      'clientName': clientName,
      'fulfillmentType': fulfillmentType.wireValue,
      'status': status.wireValue,
      'handoffAtUtc': handoffAtUtc.toUtc().toIso8601String(),
      if (packedAtUtc != null)
        'packedAtUtc': packedAtUtc!.toUtc().toIso8601String(),
      if (loadedAtUtc != null)
        'loadedAtUtc': loadedAtUtc!.toUtc().toIso8601String(),
      if (deliveredAtUtc != null)
        'deliveredAtUtc': deliveredAtUtc!.toUtc().toIso8601String(),
      if (pickedUpAtUtc != null)
        'pickedUpAtUtc': pickedUpAtUtc!.toUtc().toIso8601String(),
      if (fulfillmentDeltaMinutes != null)
        'fulfillmentDeltaMinutes': fulfillmentDeltaMinutes,
      'varianceCount': varianceCount,
      'openVarianceCount': openVarianceCount,
      if (varianceSummary != null) 'varianceSummary': varianceSummary,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FulfillmentHistoryRow &&
        other.orderId == orderId &&
        other.orderNumber == orderNumber &&
        other.clientName == clientName &&
        other.fulfillmentType == fulfillmentType &&
        other.status == status &&
        other.handoffAtUtc.toUtc() == handoffAtUtc.toUtc() &&
        other.packedAtUtc?.toUtc() == packedAtUtc?.toUtc() &&
        other.loadedAtUtc?.toUtc() == loadedAtUtc?.toUtc() &&
        other.deliveredAtUtc?.toUtc() == deliveredAtUtc?.toUtc() &&
        other.pickedUpAtUtc?.toUtc() == pickedUpAtUtc?.toUtc() &&
        other.fulfillmentDeltaMinutes == fulfillmentDeltaMinutes &&
        other.varianceCount == varianceCount &&
        other.openVarianceCount == openVarianceCount &&
        other.varianceSummary == varianceSummary;
  }

  @override
  int get hashCode => Object.hash(
        orderId,
        orderNumber,
        clientName,
        fulfillmentType,
        status,
        handoffAtUtc.toUtc(),
        packedAtUtc?.toUtc(),
        loadedAtUtc?.toUtc(),
        deliveredAtUtc?.toUtc(),
        pickedUpAtUtc?.toUtc(),
        fulfillmentDeltaMinutes,
        varianceCount,
        openVarianceCount,
        varianceSummary,
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
