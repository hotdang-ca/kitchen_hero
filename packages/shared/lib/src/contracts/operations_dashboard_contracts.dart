import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/checklist_run_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/fleet_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/trip_contracts.dart';
import 'package:meta/meta.dart';

/// Canonical REST path for the Manager/Admin Live Operations Dashboard
/// snapshot.
const String operationsDashboardPath = '/api/v1/operations/dashboard';

/// Discriminator for unified attention-queue entries on the Operations
/// Dashboard.
enum DashboardAttentionKind {
  variance(wireValue: 'variance', displayName: 'Variance'),
  conditionReport(
    wireValue: 'condition_report',
    displayName: 'Condition Report',
  );

  const DashboardAttentionKind({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static DashboardAttentionKind? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final kind in DashboardAttentionKind.values) {
      if (kind.wireValue == normalized) {
        return kind;
      }
    }
    return null;
  }

  static DashboardAttentionKind fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown DashboardAttentionKind: $value');
    }
    return parsed;
  }
}

/// Aggregated **Checklist Run** metrics and highlighted runs (today's runs plus
/// any still-uncompleted `overdue` runs carried over from earlier days).
@immutable
class DashboardChecklistsSection {
  const DashboardChecklistsSection({
    required this.openCount,
    required this.overdueCount,
    required this.completedCount,
    required this.completedLateCount,
    required this.carryoverOverdueCount,
    required this.runs,
  });

  factory DashboardChecklistsSection.fromJson(Map<String, Object?> json) {
    final rawRuns = json['runs'];
    if (rawRuns is! List<Object?>) {
      throw const FormatException('Field "runs" must be a JSON array.');
    }
    return DashboardChecklistsSection(
      openCount: (json['openCount']! as num).toInt(),
      overdueCount: (json['overdueCount']! as num).toInt(),
      completedCount: (json['completedCount']! as num).toInt(),
      completedLateCount: (json['completedLateCount']! as num).toInt(),
      carryoverOverdueCount: (json['carryoverOverdueCount']! as num).toInt(),
      runs: rawRuns
          .map(
            (item) => ChecklistRunSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final int openCount;
  final int overdueCount;
  final int completedCount;
  final int completedLateCount;
  final int carryoverOverdueCount;
  final List<ChecklistRunSummary> runs;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'openCount': openCount,
      'overdueCount': overdueCount,
      'completedCount': completedCount,
      'completedLateCount': completedLateCount,
      'carryoverOverdueCount': carryoverOverdueCount,
      'runs': runs.map((r) => r.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardChecklistsSection &&
        other.openCount == openCount &&
        other.overdueCount == overdueCount &&
        other.completedCount == completedCount &&
        other.completedLateCount == completedLateCount &&
        other.carryoverOverdueCount == carryoverOverdueCount &&
        _listEquals(other.runs, runs);
  }

  @override
  int get hashCode => Object.hash(
        openCount,
        overdueCount,
        completedCount,
        completedLateCount,
        carryoverOverdueCount,
        Object.hashAll(runs),
      );
}

/// Aggregated today **Catering Order** pipeline buckets plus secondary
/// `cancelled` count and **Tomorrow Advance Prep** count.
@immutable
class DashboardCateringPipelineSection {
  const DashboardCateringPipelineSection({
    required this.preppingCount,
    required this.packedCount,
    required this.loadedCount,
    required this.completedCount,
    required this.cancelledCount,
    required this.tomorrowAdvancePrepCount,
  });

  factory DashboardCateringPipelineSection.fromJson(Map<String, Object?> json) {
    return DashboardCateringPipelineSection(
      preppingCount: (json['preppingCount']! as num).toInt(),
      packedCount: (json['packedCount']! as num).toInt(),
      loadedCount: (json['loadedCount']! as num).toInt(),
      completedCount: (json['completedCount']! as num).toInt(),
      cancelledCount: (json['cancelledCount']! as num).toInt(),
      tomorrowAdvancePrepCount:
          (json['tomorrowAdvancePrepCount']! as num).toInt(),
    );
  }

  /// Today's orders in `scheduled` or `in_prep` status.
  final int preppingCount;

  /// Today's orders in `packed` status.
  final int packedCount;

  /// Today's orders in `loaded` status.
  final int loadedCount;

  /// Today's orders in `delivered` or `picked_up` status.
  final int completedCount;

  /// Secondary count of today's `cancelled` orders.
  final int cancelledCount;

  /// Active (non-draft, non-cancelled) orders scheduled for tomorrow's bistro
  /// date.
  final int tomorrowAdvancePrepCount;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'preppingCount': preppingCount,
      'packedCount': packedCount,
      'loadedCount': loadedCount,
      'completedCount': completedCount,
      'cancelledCount': cancelledCount,
      'tomorrowAdvancePrepCount': tomorrowAdvancePrepCount,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardCateringPipelineSection &&
        other.preppingCount == preppingCount &&
        other.packedCount == packedCount &&
        other.loadedCount == loadedCount &&
        other.completedCount == completedCount &&
        other.cancelledCount == cancelledCount &&
        other.tomorrowAdvancePrepCount == tomorrowAdvancePrepCount;
  }

  @override
  int get hashCode => Object.hash(
        preppingCount,
        packedCount,
        loadedCount,
        completedCount,
        cancelledCount,
        tomorrowAdvancePrepCount,
      );
}

/// Compact summary of a **Vehicle**'s currently active **Trip** displayed on
/// the Operations Dashboard.
@immutable
class DashboardActiveTripSummary {
  const DashboardActiveTripSummary({
    required this.tripId,
    required this.stage,
    required this.purpose,
    required this.driverStaffId,
    required this.driverName,
    required this.completedStopCount,
    required this.totalStopCount,
    required this.lastCheckInAtUtc,
    this.purposeNote,
  });

  factory DashboardActiveTripSummary.fromJson(Map<String, Object?> json) {
    return DashboardActiveTripSummary(
      tripId: json['tripId']! as String,
      stage: TripStage.fromWireValue(json['stage']! as String),
      purpose: TripPurpose.fromWireValue(json['purpose']! as String),
      purposeNote: json['purposeNote'] as String?,
      driverStaffId: json['driverStaffId']! as String,
      driverName: json['driverName']! as String,
      completedStopCount: (json['completedStopCount']! as num).toInt(),
      totalStopCount: (json['totalStopCount']! as num).toInt(),
      lastCheckInAtUtc:
          DateTime.parse(json['lastCheckInAtUtc']! as String).toUtc(),
    );
  }

  final String tripId;
  final TripStage stage;
  final TripPurpose purpose;
  final String? purposeNote;
  final String driverStaffId;
  final String driverName;
  final int completedStopCount;
  final int totalStopCount;
  final DateTime lastCheckInAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'tripId': tripId,
      'stage': stage.wireValue,
      'purpose': purpose.wireValue,
      if (purposeNote != null) 'purposeNote': purposeNote,
      'driverStaffId': driverStaffId,
      'driverName': driverName,
      'completedStopCount': completedStopCount,
      'totalStopCount': totalStopCount,
      'lastCheckInAtUtc': lastCheckInAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardActiveTripSummary &&
        other.tripId == tripId &&
        other.stage == stage &&
        other.purpose == purpose &&
        other.purposeNote == purposeNote &&
        other.driverStaffId == driverStaffId &&
        other.driverName == driverName &&
        other.completedStopCount == completedStopCount &&
        other.totalStopCount == totalStopCount &&
        other.lastCheckInAtUtc.toUtc() == lastCheckInAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        tripId,
        stage,
        purpose,
        purposeNote,
        driverStaffId,
        driverName,
        completedStopCount,
        totalStopCount,
        lastCheckInAtUtc.toUtc(),
      );
}

/// Active **Vehicle** card data on the Operations Dashboard, including embedded
/// live **Trip** summary when `in_transit`.
@immutable
class DashboardVehicleStatus {
  const DashboardVehicleStatus({
    required this.vehicleId,
    required this.name,
    required this.licensePlate,
    required this.status,
    required this.currentOdometer,
    this.openUnsafeReportCount = 0,
    this.activeTrip,
  });

  factory DashboardVehicleStatus.fromJson(Map<String, Object?> json) {
    final rawTrip = json['activeTrip'];
    return DashboardVehicleStatus(
      vehicleId: json['vehicleId']! as String,
      name: json['name']! as String,
      licensePlate: json['licensePlate']! as String,
      status: VehicleStatus.fromWireValue(json['status']! as String),
      currentOdometer: (json['currentOdometer']! as num).toInt(),
      openUnsafeReportCount:
          (json['openUnsafeReportCount'] as num?)?.toInt() ?? 0,
      activeTrip: rawTrip == null
          ? null
          : DashboardActiveTripSummary.fromJson(
              Map<String, Object?>.from(rawTrip as Map<Object?, Object?>),
            ),
    );
  }

  final String vehicleId;
  final String name;
  final String licensePlate;
  final VehicleStatus status;
  final int currentOdometer;
  final int openUnsafeReportCount;
  final DashboardActiveTripSummary? activeTrip;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'vehicleId': vehicleId,
      'name': name,
      'licensePlate': licensePlate,
      'status': status.wireValue,
      'currentOdometer': currentOdometer,
      'openUnsafeReportCount': openUnsafeReportCount,
      if (activeTrip != null) 'activeTrip': activeTrip!.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardVehicleStatus &&
        other.vehicleId == vehicleId &&
        other.name == name &&
        other.licensePlate == licensePlate &&
        other.status == status &&
        other.currentOdometer == currentOdometer &&
        other.openUnsafeReportCount == openUnsafeReportCount &&
        other.activeTrip == activeTrip;
  }

  @override
  int get hashCode => Object.hash(
        vehicleId,
        name,
        licensePlate,
        status,
        currentOdometer,
        openUnsafeReportCount,
        activeTrip,
      );
}

/// Deterministic comparator ordering attention-queue items by severity/urgency
/// first (lowest [DashboardAttentionItem.urgencyRank]), then oldest first
/// ([DashboardAttentionItem.createdAtUtc]), then ID.
int compareDashboardAttentionItems(
  DashboardAttentionItem a,
  DashboardAttentionItem b,
) {
  final rankComparison = a.urgencyRank.compareTo(b.urgencyRank);
  if (rankComparison != 0) return rankComparison;
  final timeComparison =
      a.createdAtUtc.toUtc().compareTo(b.createdAtUtc.toUtc());
  if (timeComparison != 0) return timeComparison;
  return a.id.compareTo(b.id);
}

/// Unified entry in the Operations Dashboard attention queue representing an
/// `open` or `acknowledged` **Variance** or **Condition Report**.
@immutable
sealed class DashboardAttentionItem {
  const DashboardAttentionItem();

  factory DashboardAttentionItem.fromJson(Map<String, Object?> json) {
    final kind = DashboardAttentionKind.fromWireValue(json['kind']! as String);
    return switch (kind) {
      DashboardAttentionKind.variance =>
        DashboardVarianceAttentionItem.fromJson(json),
      DashboardAttentionKind.conditionReport =>
        DashboardConditionReportAttentionItem.fromJson(json),
    };
  }

  DashboardAttentionKind get kind;
  String get id;
  DateTime get createdAtUtc;

  /// Lower values indicate higher operational urgency:
  /// - `0`: `unsafe_do_not_use` Condition Report
  /// - `1`: `needs_attention` Condition Report or `shorted` Variance
  /// - `2`: `substituted` or `waived` Variance
  /// - `3`: `minor` Condition Report
  int get urgencyRank;

  Map<String, Object?> toJson();
}

/// Unresolved **Variance** attention item on the Operations Dashboard.
@immutable
final class DashboardVarianceAttentionItem extends DashboardAttentionItem {
  const DashboardVarianceAttentionItem({
    required this.cateringOrderId,
    required this.orderNumber,
    required this.clientName,
    required this.variance,
  });

  factory DashboardVarianceAttentionItem.fromJson(Map<String, Object?> json) {
    return DashboardVarianceAttentionItem(
      cateringOrderId: json['cateringOrderId']! as String,
      orderNumber: json['orderNumber']! as String,
      clientName: json['clientName']! as String,
      variance: CateringVariance.fromJson(
        Map<String, Object?>.from(
          json['variance']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final String cateringOrderId;
  final String orderNumber;
  final String clientName;
  final CateringVariance variance;

  @override
  DashboardAttentionKind get kind => DashboardAttentionKind.variance;

  @override
  String get id => variance.id;

  @override
  DateTime get createdAtUtc => variance.createdAtUtc;

  @override
  int get urgencyRank => switch (variance.varianceType) {
        VarianceType.shorted => 1,
        VarianceType.substituted => 2,
        VarianceType.waived => 2,
      };

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'kind': kind.wireValue,
      'cateringOrderId': cateringOrderId,
      'orderNumber': orderNumber,
      'clientName': clientName,
      'variance': variance.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardVarianceAttentionItem &&
        other.cateringOrderId == cateringOrderId &&
        other.orderNumber == orderNumber &&
        other.clientName == clientName &&
        other.variance == variance;
  }

  @override
  int get hashCode => Object.hash(
        kind,
        cateringOrderId,
        orderNumber,
        clientName,
        variance,
      );
}

/// Unresolved **Condition Report** attention item on the Operations Dashboard.
@immutable
final class DashboardConditionReportAttentionItem
    extends DashboardAttentionItem {
  const DashboardConditionReportAttentionItem({
    required this.conditionReport,
    this.vehicleStatus,
    this.vehicleOpenUnsafeReportCount = 0,
  });

  factory DashboardConditionReportAttentionItem.fromJson(
    Map<String, Object?> json,
  ) {
    return DashboardConditionReportAttentionItem(
      conditionReport: ConditionReport.fromJson(
        Map<String, Object?>.from(
          json['conditionReport']! as Map<Object?, Object?>,
        ),
      ),
      vehicleStatus: json['vehicleStatus'] == null
          ? null
          : VehicleStatus.fromWireValue(json['vehicleStatus']! as String),
      vehicleOpenUnsafeReportCount:
          (json['vehicleOpenUnsafeReportCount'] as num?)?.toInt() ?? 0,
    );
  }

  final ConditionReport conditionReport;
  final VehicleStatus? vehicleStatus;
  final int vehicleOpenUnsafeReportCount;

  /// True when resolving this report clears the final open `unsafe_do_not_use`
  /// **Condition Report** keeping its **Vehicle** `out_of_service`.
  bool get offerReturnVehicleToParked =>
      conditionReport.assetType == ConditionReportAssetType.vehicle &&
      conditionReport.severity == ConditionReportSeverity.unsafeDoNotUse &&
      conditionReport.status != ConditionReportStatus.resolved &&
      vehicleStatus == VehicleStatus.outOfService &&
      vehicleOpenUnsafeReportCount <= 1;

  @override
  DashboardAttentionKind get kind => DashboardAttentionKind.conditionReport;

  @override
  String get id => conditionReport.id;

  @override
  DateTime get createdAtUtc => conditionReport.createdAtUtc;

  @override
  int get urgencyRank => switch (conditionReport.severity) {
        ConditionReportSeverity.unsafeDoNotUse => 0,
        ConditionReportSeverity.needsAttention => 1,
        ConditionReportSeverity.minor => 3,
      };

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'kind': kind.wireValue,
      'conditionReport': conditionReport.toJson(),
      if (vehicleStatus != null) 'vehicleStatus': vehicleStatus!.wireValue,
      'vehicleOpenUnsafeReportCount': vehicleOpenUnsafeReportCount,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DashboardConditionReportAttentionItem &&
        other.conditionReport == conditionReport &&
        other.vehicleStatus == vehicleStatus &&
        other.vehicleOpenUnsafeReportCount == vehicleOpenUnsafeReportCount;
  }

  @override
  int get hashCode => Object.hash(
        kind,
        conditionReport,
        vehicleStatus,
        vehicleOpenUnsafeReportCount,
      );
}

/// Complete aggregated Manager/Admin Live Operations Dashboard snapshot.
@immutable
class OperationsDashboardSnapshot {
  const OperationsDashboardSnapshot({
    required this.bistroTimezone,
    required this.todayDate,
    required this.tomorrowDate,
    required this.generatedAtUtc,
    required this.checklists,
    required this.cateringPipeline,
    required this.fleet,
    required this.attentionQueue,
  });

  factory OperationsDashboardSnapshot.fromJson(Map<String, Object?> json) {
    final rawFleet = json['fleet'];
    if (rawFleet is! List<Object?>) {
      throw const FormatException('Field "fleet" must be a JSON array.');
    }
    final rawAttention = json['attentionQueue'];
    if (rawAttention is! List<Object?>) {
      throw const FormatException(
        'Field "attentionQueue" must be a JSON array.',
      );
    }
    return OperationsDashboardSnapshot(
      bistroTimezone: json['bistroTimezone']! as String,
      todayDate: json['todayDate']! as String,
      tomorrowDate: json['tomorrowDate']! as String,
      generatedAtUtc: DateTime.parse(json['generatedAtUtc']! as String).toUtc(),
      checklists: DashboardChecklistsSection.fromJson(
        Map<String, Object?>.from(
          json['checklists']! as Map<Object?, Object?>,
        ),
      ),
      cateringPipeline: DashboardCateringPipelineSection.fromJson(
        Map<String, Object?>.from(
          json['cateringPipeline']! as Map<Object?, Object?>,
        ),
      ),
      fleet: rawFleet
          .map(
            (item) => DashboardVehicleStatus.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      attentionQueue: rawAttention
          .map(
            (item) => DashboardAttentionItem.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String bistroTimezone;
  final String todayDate;
  final String tomorrowDate;
  final DateTime generatedAtUtc;
  final DashboardChecklistsSection checklists;
  final DashboardCateringPipelineSection cateringPipeline;
  final List<DashboardVehicleStatus> fleet;
  final List<DashboardAttentionItem> attentionQueue;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'bistroTimezone': bistroTimezone,
      'todayDate': todayDate,
      'tomorrowDate': tomorrowDate,
      'generatedAtUtc': generatedAtUtc.toUtc().toIso8601String(),
      'checklists': checklists.toJson(),
      'cateringPipeline': cateringPipeline.toJson(),
      'fleet': fleet.map((v) => v.toJson()).toList(growable: false),
      'attentionQueue':
          attentionQueue.map((item) => item.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is OperationsDashboardSnapshot &&
        other.bistroTimezone == bistroTimezone &&
        other.todayDate == todayDate &&
        other.tomorrowDate == tomorrowDate &&
        other.generatedAtUtc.toUtc() == generatedAtUtc.toUtc() &&
        other.checklists == checklists &&
        other.cateringPipeline == cateringPipeline &&
        _listEquals(other.fleet, fleet) &&
        _listEquals(other.attentionQueue, attentionQueue);
  }

  @override
  int get hashCode => Object.hash(
        bistroTimezone,
        todayDate,
        tomorrowDate,
        generatedAtUtc.toUtc(),
        checklists,
        cateringPipeline,
        Object.hashAll(fleet),
        Object.hashAll(attentionQueue),
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
