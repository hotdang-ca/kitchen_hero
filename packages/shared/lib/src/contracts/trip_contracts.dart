import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/fleet_contracts.dart';
import 'package:meta/meta.dart';

/// Base REST path for **Trip** collection endpoints.
const String tripsPath = '/api/v1/trips';

/// REST path for starting an authorized non-delivery **Trip**.
const String tripNonDeliveryPath = '$tripsPath/non_delivery';

/// REST path for fetching or updating a single **Trip**.
String tripPath(String tripId) => '$tripsPath/${Uri.encodeComponent(tripId)}';

/// REST path for cancelling an `assigned` **Trip**.
String tripCancelPath(String tripId) => '${tripPath(tripId)}/cancel';

/// REST path for parking an active (`returning` or `on_non_delivery_trip`)
/// **Trip**.
String tripParkPath(String tripId) => '${tripPath(tripId)}/park';

/// Authorized purpose of a **Vehicle** **Trip**.
enum TripPurpose {
  cateringDelivery(
    wireValue: 'catering_delivery',
    displayName: 'Catering Delivery',
  ),
  supplyRun(wireValue: 'supply_run', displayName: 'Supply Run'),
  vehicleMaintenance(
    wireValue: 'vehicle_maintenance',
    displayName: 'Vehicle Maintenance',
  ),
  otherAuthorized(
    wireValue: 'other_authorized',
    displayName: 'Other Authorized',
  );

  const TripPurpose({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get isNonDelivery => this != TripPurpose.cateringDelivery;

  static TripPurpose? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final purpose in TripPurpose.values) {
      if (purpose.wireValue == normalized) {
        return purpose;
      }
    }
    return null;
  }

  static TripPurpose fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown TripPurpose wire value: $value');
    }
    return parsed;
  }
}

/// Lifecycle stage of a **Trip**.
enum TripStage {
  assigned(wireValue: 'assigned', displayName: 'Assigned'),
  enRoute(wireValue: 'en_route', displayName: 'En Route'),
  onNonDeliveryTrip(
    wireValue: 'on_non_delivery_trip',
    displayName: 'On Non-Delivery Trip',
  ),
  returning(wireValue: 'returning', displayName: 'Returning'),
  parked(wireValue: 'parked', displayName: 'Parked'),
  forceClosed(wireValue: 'force_closed', displayName: 'Force-Closed'),
  cancelled(wireValue: 'cancelled', displayName: 'Cancelled');

  const TripStage({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get isActive =>
      this == TripStage.enRoute ||
      this == TripStage.onNonDeliveryTrip ||
      this == TripStage.returning;

  bool get isTerminal =>
      this == TripStage.parked ||
      this == TripStage.forceClosed ||
      this == TripStage.cancelled;

  static TripStage? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final stage in TripStage.values) {
      if (stage.wireValue == normalized) {
        return stage;
      }
    }
    return null;
  }

  static TripStage fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown TripStage wire value: $value');
    }
    return parsed;
  }
}

/// Lifecycle stage of a single **Trip Stop** on a catering delivery **Trip**.
enum TripStopStage {
  pending(wireValue: 'pending', displayName: 'Pending'),
  enRoute(wireValue: 'en_route', displayName: 'En Route'),
  arrived(wireValue: 'arrived', displayName: 'Arrived'),
  completed(wireValue: 'completed', displayName: 'Completed'),
  skipped(wireValue: 'skipped', displayName: 'Skipped');

  const TripStopStage({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get isTerminal =>
      this == TripStopStage.completed || this == TripStopStage.skipped;

  static TripStopStage? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final stage in TripStopStage.values) {
      if (stage.wireValue == normalized) {
        return stage;
      }
    }
    return null;
  }

  static TripStopStage fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown TripStopStage wire value: $value');
    }
    return parsed;
  }
}

/// Inline **Vehicle** condition check submitted on **Trip** departure or park.
@immutable
class TripConditionCheckInput {
  const TripConditionCheckInput({
    required this.passed,
    this.severity,
    this.description,
    this.photoMediaId,
  });

  const TripConditionCheckInput.passed()
      : passed = true,
        severity = null,
        description = null,
        photoMediaId = null;

  const TripConditionCheckInput.issue({
    required ConditionReportSeverity this.severity,
    required String this.description,
    this.photoMediaId,
  }) : passed = false;

  factory TripConditionCheckInput.fromJson(Map<String, Object?> json) {
    return TripConditionCheckInput(
      passed: json['passed']! as bool,
      severity: json['severity'] == null
          ? null
          : ConditionReportSeverity.fromWireValue(json['severity']! as String),
      description: json['description'] as String?,
      photoMediaId: json['photoMediaId'] as String?,
    );
  }

  final bool passed;
  final ConditionReportSeverity? severity;
  final String? description;
  final String? photoMediaId;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'passed': passed,
      if (severity != null) 'severity': severity!.wireValue,
      if (description != null) 'description': description,
      if (photoMediaId != null) 'photoMediaId': photoMediaId,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TripConditionCheckInput &&
        other.passed == passed &&
        other.severity == severity &&
        other.description == description &&
        other.photoMediaId == photoMediaId;
  }

  @override
  int get hashCode => Object.hash(passed, severity, description, photoMediaId);
}

/// Summary of a **Catering Order** attached to a **Trip Stop**.
@immutable
class TripStopOrderSummary {
  const TripStopOrderSummary({
    required this.cateringOrderId,
    required this.clientName,
    required this.orderStatus,
    required this.deliveryOrPickupAtUtc,
    this.deliveryAddress,
    this.packedContainerCount,
    this.hotContainerCount,
    this.coldContainerCount,
    this.dryContainerCount,
    this.dietaryFlags = const <String>[],
  });

  factory TripStopOrderSummary.fromJson(Map<String, Object?> json) {
    final rawFlags = json['dietaryFlags'];
    return TripStopOrderSummary(
      cateringOrderId: json['cateringOrderId']! as String,
      clientName: json['clientName']! as String,
      orderStatus:
          CateringOrderStatus.fromWireValue(json['orderStatus']! as String),
      deliveryOrPickupAtUtc:
          DateTime.parse(json['deliveryOrPickupAtUtc']! as String).toUtc(),
      deliveryAddress: json['deliveryAddress'] as String?,
      packedContainerCount: (json['packedContainerCount'] as num?)?.toInt(),
      hotContainerCount: (json['hotContainerCount'] as num?)?.toInt(),
      coldContainerCount: (json['coldContainerCount'] as num?)?.toInt(),
      dryContainerCount: (json['dryContainerCount'] as num?)?.toInt(),
      dietaryFlags: rawFlags is List<Object?>
          ? rawFlags.cast<String>().toList(growable: false)
          : const <String>[],
    );
  }

  final String cateringOrderId;
  final String clientName;
  final CateringOrderStatus orderStatus;
  final DateTime deliveryOrPickupAtUtc;
  final String? deliveryAddress;
  final int? packedContainerCount;
  final int? hotContainerCount;
  final int? coldContainerCount;
  final int? dryContainerCount;
  final List<String> dietaryFlags;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'cateringOrderId': cateringOrderId,
      'clientName': clientName,
      'orderStatus': orderStatus.wireValue,
      'deliveryOrPickupAtUtc': deliveryOrPickupAtUtc.toUtc().toIso8601String(),
      if (deliveryAddress != null) 'deliveryAddress': deliveryAddress,
      if (packedContainerCount != null)
        'packedContainerCount': packedContainerCount,
      if (hotContainerCount != null) 'hotContainerCount': hotContainerCount,
      if (coldContainerCount != null) 'coldContainerCount': coldContainerCount,
      if (dryContainerCount != null) 'dryContainerCount': dryContainerCount,
      'dietaryFlags': dietaryFlags,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TripStopOrderSummary &&
        other.cateringOrderId == cateringOrderId &&
        other.clientName == clientName &&
        other.orderStatus == orderStatus &&
        other.deliveryOrPickupAtUtc.toUtc() == deliveryOrPickupAtUtc.toUtc() &&
        other.deliveryAddress == deliveryAddress &&
        other.packedContainerCount == packedContainerCount &&
        other.hotContainerCount == hotContainerCount &&
        other.coldContainerCount == coldContainerCount &&
        other.dryContainerCount == dryContainerCount &&
        _listEquals(other.dietaryFlags, dietaryFlags);
  }

  @override
  int get hashCode => Object.hash(
        cateringOrderId,
        clientName,
        orderStatus,
        deliveryOrPickupAtUtc.toUtc(),
        deliveryAddress,
        packedContainerCount,
        hotContainerCount,
        coldContainerCount,
        dryContainerCount,
        Object.hashAll(dietaryFlags),
      );
}

/// Immutable representation of a **Trip Stop** on a catering delivery **Trip**.
@immutable
class TripStop {
  const TripStop({
    required this.id,
    required this.tripId,
    required this.sequence,
    required this.destinationLabel,
    required this.address,
    required this.stage,
    required this.orders,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.arrivalOdometer,
    this.arrivedAtUtc,
    this.completedAtUtc,
    this.gpsLat,
    this.gpsLng,
    this.deliveryNote,
    this.deliveryPhotoMediaId,
    this.deliveryPhotoDownloadUrl,
  });

  factory TripStop.fromJson(Map<String, Object?> json) {
    final rawOrders = json['orders'];
    if (rawOrders is! List<Object?>) {
      throw const FormatException('Field "orders" must be a JSON array.');
    }
    return TripStop(
      id: json['id']! as String,
      tripId: json['tripId']! as String,
      sequence: (json['sequence']! as num).toInt(),
      destinationLabel: json['destinationLabel']! as String,
      address: json['address']! as String,
      stage: TripStopStage.fromWireValue(json['stage']! as String),
      arrivalOdometer: (json['arrivalOdometer'] as num?)?.toInt(),
      arrivedAtUtc: json['arrivedAtUtc'] == null
          ? null
          : DateTime.parse(json['arrivedAtUtc']! as String).toUtc(),
      completedAtUtc: json['completedAtUtc'] == null
          ? null
          : DateTime.parse(json['completedAtUtc']! as String).toUtc(),
      gpsLat: (json['gpsLat'] as num?)?.toDouble(),
      gpsLng: (json['gpsLng'] as num?)?.toDouble(),
      deliveryNote: json['deliveryNote'] as String?,
      deliveryPhotoMediaId: json['deliveryPhotoMediaId'] as String?,
      deliveryPhotoDownloadUrl: json['deliveryPhotoDownloadUrl'] as String?,
      orders: rawOrders
          .map(
            (item) => TripStopOrderSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String tripId;
  final int sequence;
  final String destinationLabel;
  final String address;
  final TripStopStage stage;
  final int? arrivalOdometer;
  final DateTime? arrivedAtUtc;
  final DateTime? completedAtUtc;
  final double? gpsLat;
  final double? gpsLng;
  final String? deliveryNote;
  final String? deliveryPhotoMediaId;
  final String? deliveryPhotoDownloadUrl;
  final List<TripStopOrderSummary> orders;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'tripId': tripId,
      'sequence': sequence,
      'destinationLabel': destinationLabel,
      'address': address,
      'stage': stage.wireValue,
      if (arrivalOdometer != null) 'arrivalOdometer': arrivalOdometer,
      if (arrivedAtUtc != null)
        'arrivedAtUtc': arrivedAtUtc!.toUtc().toIso8601String(),
      if (completedAtUtc != null)
        'completedAtUtc': completedAtUtc!.toUtc().toIso8601String(),
      if (gpsLat != null) 'gpsLat': gpsLat,
      if (gpsLng != null) 'gpsLng': gpsLng,
      if (deliveryNote != null) 'deliveryNote': deliveryNote,
      if (deliveryPhotoMediaId != null)
        'deliveryPhotoMediaId': deliveryPhotoMediaId,
      if (deliveryPhotoDownloadUrl != null)
        'deliveryPhotoDownloadUrl': deliveryPhotoDownloadUrl,
      'orders': orders.map((order) => order.toJson()).toList(growable: false),
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TripStop &&
        other.id == id &&
        other.tripId == tripId &&
        other.sequence == sequence &&
        other.destinationLabel == destinationLabel &&
        other.address == address &&
        other.stage == stage &&
        other.arrivalOdometer == arrivalOdometer &&
        other.arrivedAtUtc?.toUtc() == arrivedAtUtc?.toUtc() &&
        other.completedAtUtc?.toUtc() == completedAtUtc?.toUtc() &&
        other.gpsLat == gpsLat &&
        other.gpsLng == gpsLng &&
        other.deliveryNote == deliveryNote &&
        other.deliveryPhotoMediaId == deliveryPhotoMediaId &&
        other.deliveryPhotoDownloadUrl == deliveryPhotoDownloadUrl &&
        _listEquals(other.orders, orders) &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        tripId,
        sequence,
        destinationLabel,
        address,
        stage,
        arrivalOdometer,
        arrivedAtUtc?.toUtc(),
        completedAtUtc?.toUtc(),
        gpsLat,
        gpsLng,
        deliveryNote,
        deliveryPhotoMediaId,
        deliveryPhotoDownloadUrl,
        Object.hashAll(orders),
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

/// Immutable representation of a bistro **Vehicle** **Trip**.
@immutable
class Trip {
  const Trip({
    required this.id,
    required this.vehicleId,
    required this.vehicleName,
    required this.vehicleLicensePlate,
    required this.vehicleStatus,
    required this.vehicleCurrentOdometer,
    required this.driverStaffId,
    required this.driverName,
    required this.purpose,
    required this.stage,
    required this.stops,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.purposeNote,
    this.startOdometer,
    this.endOdometer,
    this.lastRecordedOdometer,
    this.startConditionPassed,
    this.endConditionPassed,
    this.startedAtUtc,
    this.returnedAtUtc,
    this.parkedAtUtc,
    this.forceClosedAtUtc,
    this.forceClosedByStaffId,
    this.forceClosedByStaffName,
    this.forceCloseNote,
    this.createdByStaffId,
  });

  factory Trip.fromJson(Map<String, Object?> json) {
    final rawStops = json['stops'];
    if (rawStops is! List<Object?>) {
      throw const FormatException('Field "stops" must be a JSON array.');
    }
    return Trip(
      id: json['id']! as String,
      vehicleId: json['vehicleId']! as String,
      vehicleName: json['vehicleName']! as String,
      vehicleLicensePlate: json['vehicleLicensePlate']! as String,
      vehicleStatus:
          VehicleStatus.fromWireValue(json['vehicleStatus']! as String),
      vehicleCurrentOdometer: (json['vehicleCurrentOdometer']! as num).toInt(),
      driverStaffId: json['driverStaffId']! as String,
      driverName: json['driverName']! as String,
      purpose: TripPurpose.fromWireValue(json['purpose']! as String),
      purposeNote: json['purposeNote'] as String?,
      stage: TripStage.fromWireValue(json['stage']! as String),
      startOdometer: (json['startOdometer'] as num?)?.toInt(),
      endOdometer: (json['endOdometer'] as num?)?.toInt(),
      lastRecordedOdometer: (json['lastRecordedOdometer'] as num?)?.toInt(),
      startConditionPassed: json['startConditionPassed'] as bool?,
      endConditionPassed: json['endConditionPassed'] as bool?,
      startedAtUtc: json['startedAtUtc'] == null
          ? null
          : DateTime.parse(json['startedAtUtc']! as String).toUtc(),
      returnedAtUtc: json['returnedAtUtc'] == null
          ? null
          : DateTime.parse(json['returnedAtUtc']! as String).toUtc(),
      parkedAtUtc: json['parkedAtUtc'] == null
          ? null
          : DateTime.parse(json['parkedAtUtc']! as String).toUtc(),
      forceClosedAtUtc: json['forceClosedAtUtc'] == null
          ? null
          : DateTime.parse(json['forceClosedAtUtc']! as String).toUtc(),
      forceClosedByStaffId: json['forceClosedByStaffId'] as String?,
      forceClosedByStaffName: json['forceClosedByStaffName'] as String?,
      forceCloseNote: json['forceCloseNote'] as String?,
      createdByStaffId: json['createdByStaffId'] as String?,
      stops: rawStops
          .map(
            (item) => TripStop.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String vehicleId;
  final String vehicleName;
  final String vehicleLicensePlate;
  final VehicleStatus vehicleStatus;
  final int vehicleCurrentOdometer;
  final String driverStaffId;
  final String driverName;
  final TripPurpose purpose;
  final String? purposeNote;
  final TripStage stage;
  final int? startOdometer;
  final int? endOdometer;
  final int? lastRecordedOdometer;
  final bool? startConditionPassed;
  final bool? endConditionPassed;
  final DateTime? startedAtUtc;
  final DateTime? returnedAtUtc;
  final DateTime? parkedAtUtc;
  final DateTime? forceClosedAtUtc;
  final String? forceClosedByStaffId;
  final String? forceClosedByStaffName;
  final String? forceCloseNote;
  final String? createdByStaffId;
  final List<TripStop> stops;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'vehicleId': vehicleId,
      'vehicleName': vehicleName,
      'vehicleLicensePlate': vehicleLicensePlate,
      'vehicleStatus': vehicleStatus.wireValue,
      'vehicleCurrentOdometer': vehicleCurrentOdometer,
      'driverStaffId': driverStaffId,
      'driverName': driverName,
      'purpose': purpose.wireValue,
      if (purposeNote != null) 'purposeNote': purposeNote,
      'stage': stage.wireValue,
      if (startOdometer != null) 'startOdometer': startOdometer,
      if (endOdometer != null) 'endOdometer': endOdometer,
      if (lastRecordedOdometer != null)
        'lastRecordedOdometer': lastRecordedOdometer,
      if (startConditionPassed != null)
        'startConditionPassed': startConditionPassed,
      if (endConditionPassed != null) 'endConditionPassed': endConditionPassed,
      if (startedAtUtc != null)
        'startedAtUtc': startedAtUtc!.toUtc().toIso8601String(),
      if (returnedAtUtc != null)
        'returnedAtUtc': returnedAtUtc!.toUtc().toIso8601String(),
      if (parkedAtUtc != null)
        'parkedAtUtc': parkedAtUtc!.toUtc().toIso8601String(),
      if (forceClosedAtUtc != null)
        'forceClosedAtUtc': forceClosedAtUtc!.toUtc().toIso8601String(),
      if (forceClosedByStaffId != null)
        'forceClosedByStaffId': forceClosedByStaffId,
      if (forceClosedByStaffName != null)
        'forceClosedByStaffName': forceClosedByStaffName,
      if (forceCloseNote != null) 'forceCloseNote': forceCloseNote,
      if (createdByStaffId != null) 'createdByStaffId': createdByStaffId,
      'stops': stops.map((stop) => stop.toJson()).toList(growable: false),
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Trip &&
        other.id == id &&
        other.vehicleId == vehicleId &&
        other.vehicleName == vehicleName &&
        other.vehicleLicensePlate == vehicleLicensePlate &&
        other.vehicleStatus == vehicleStatus &&
        other.vehicleCurrentOdometer == vehicleCurrentOdometer &&
        other.driverStaffId == driverStaffId &&
        other.driverName == driverName &&
        other.purpose == purpose &&
        other.purposeNote == purposeNote &&
        other.stage == stage &&
        other.startOdometer == startOdometer &&
        other.endOdometer == endOdometer &&
        other.lastRecordedOdometer == lastRecordedOdometer &&
        other.startConditionPassed == startConditionPassed &&
        other.endConditionPassed == endConditionPassed &&
        other.startedAtUtc?.toUtc() == startedAtUtc?.toUtc() &&
        other.returnedAtUtc?.toUtc() == returnedAtUtc?.toUtc() &&
        other.parkedAtUtc?.toUtc() == parkedAtUtc?.toUtc() &&
        other.forceClosedAtUtc?.toUtc() == forceClosedAtUtc?.toUtc() &&
        other.forceClosedByStaffId == forceClosedByStaffId &&
        other.forceClosedByStaffName == forceClosedByStaffName &&
        other.forceCloseNote == forceCloseNote &&
        other.createdByStaffId == createdByStaffId &&
        _listEquals(other.stops, stops) &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        vehicleId,
        vehicleName,
        vehicleLicensePlate,
        vehicleStatus,
        vehicleCurrentOdometer,
        driverStaffId,
        driverName,
        purpose,
        purposeNote,
        stage,
        startOdometer,
        endOdometer,
        lastRecordedOdometer,
        startConditionPassed,
        endConditionPassed,
        startedAtUtc?.toUtc(),
        returnedAtUtc?.toUtc(),
        parkedAtUtc?.toUtc(),
        forceClosedAtUtc?.toUtc(),
        forceClosedByStaffId,
        forceClosedByStaffName,
        forceCloseNote,
        createdByStaffId,
        Object.hashAll(stops),
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

@immutable
class TripListResponse {
  const TripListResponse({required this.trips});

  factory TripListResponse.fromJson(Map<String, Object?> json) {
    final raw = json['trips'];
    if (raw is! List<Object?>) {
      throw const FormatException('Field "trips" must be a JSON array.');
    }
    return TripListResponse(
      trips: raw
          .map(
            (item) => Trip.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<Trip> trips;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'trips': trips.map((t) => t.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TripListResponse && _listEquals(other.trips, trips);
  }

  @override
  int get hashCode => Object.hashAll(trips);
}

/// Ordered **Trip Stop** input used when creating or editing a delivery
/// **Trip**.
@immutable
class TripStopInput {
  const TripStopInput({
    required this.destinationLabel,
    required this.address,
    required this.cateringOrderIds,
  });

  factory TripStopInput.fromJson(Map<String, Object?> json) {
    final rawOrderIds = json['cateringOrderIds'];
    if (rawOrderIds is! List<Object?>) {
      throw const FormatException(
        'Field "cateringOrderIds" must be a JSON array.',
      );
    }
    return TripStopInput(
      destinationLabel: json['destinationLabel']! as String,
      address: json['address']! as String,
      cateringOrderIds: rawOrderIds.cast<String>().toList(growable: false),
    );
  }

  final String destinationLabel;
  final String address;
  final List<String> cateringOrderIds;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'destinationLabel': destinationLabel,
      'address': address,
      'cateringOrderIds': cateringOrderIds,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TripStopInput &&
        other.destinationLabel == destinationLabel &&
        other.address == address &&
        _listEquals(other.cateringOrderIds, cateringOrderIds);
  }

  @override
  int get hashCode => Object.hash(
        destinationLabel,
        address,
        Object.hashAll(cateringOrderIds),
      );
}

@immutable
class CreateAssignedTripRequest {
  const CreateAssignedTripRequest({
    required this.vehicleId,
    required this.driverStaffId,
    required this.stops,
  });

  factory CreateAssignedTripRequest.fromJson(Map<String, Object?> json) {
    final rawStops = json['stops'];
    if (rawStops is! List<Object?>) {
      throw const FormatException('Field "stops" must be a JSON array.');
    }
    return CreateAssignedTripRequest(
      vehicleId: json['vehicleId']! as String,
      driverStaffId: json['driverStaffId']! as String,
      stops: rawStops
          .map(
            (item) => TripStopInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String vehicleId;
  final String driverStaffId;
  final List<TripStopInput> stops;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'vehicleId': vehicleId,
      'driverStaffId': driverStaffId,
      'stops': stops.map((s) => s.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateAssignedTripRequest &&
        other.vehicleId == vehicleId &&
        other.driverStaffId == driverStaffId &&
        _listEquals(other.stops, stops);
  }

  @override
  int get hashCode => Object.hash(
        vehicleId,
        driverStaffId,
        Object.hashAll(stops),
      );
}

@immutable
class UpdateAssignedTripRequest {
  const UpdateAssignedTripRequest({
    required this.vehicleId,
    required this.driverStaffId,
    required this.stops,
  });

  factory UpdateAssignedTripRequest.fromJson(Map<String, Object?> json) {
    final rawStops = json['stops'];
    if (rawStops is! List<Object?>) {
      throw const FormatException('Field "stops" must be a JSON array.');
    }
    return UpdateAssignedTripRequest(
      vehicleId: json['vehicleId']! as String,
      driverStaffId: json['driverStaffId']! as String,
      stops: rawStops
          .map(
            (item) => TripStopInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String vehicleId;
  final String driverStaffId;
  final List<TripStopInput> stops;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'vehicleId': vehicleId,
      'driverStaffId': driverStaffId,
      'stops': stops.map((s) => s.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateAssignedTripRequest &&
        other.vehicleId == vehicleId &&
        other.driverStaffId == driverStaffId &&
        _listEquals(other.stops, stops);
  }

  @override
  int get hashCode => Object.hash(
        vehicleId,
        driverStaffId,
        Object.hashAll(stops),
      );
}

@immutable
class StartNonDeliveryTripRequest {
  const StartNonDeliveryTripRequest({
    required this.vehicleId,
    required this.purpose,
    required this.purposeNote,
    required this.startOdometer,
    required this.conditionCheck,
  });

  factory StartNonDeliveryTripRequest.fromJson(Map<String, Object?> json) {
    return StartNonDeliveryTripRequest(
      vehicleId: json['vehicleId']! as String,
      purpose: TripPurpose.fromWireValue(json['purpose']! as String),
      purposeNote: json['purposeNote']! as String,
      startOdometer: (json['startOdometer']! as num).toInt(),
      conditionCheck: TripConditionCheckInput.fromJson(
        Map<String, Object?>.from(
          json['conditionCheck']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final String vehicleId;
  final TripPurpose purpose;
  final String purposeNote;
  final int startOdometer;
  final TripConditionCheckInput conditionCheck;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'vehicleId': vehicleId,
      'purpose': purpose.wireValue,
      'purposeNote': purposeNote,
      'startOdometer': startOdometer,
      'conditionCheck': conditionCheck.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StartNonDeliveryTripRequest &&
        other.vehicleId == vehicleId &&
        other.purpose == purpose &&
        other.purposeNote == purposeNote &&
        other.startOdometer == startOdometer &&
        other.conditionCheck == conditionCheck;
  }

  @override
  int get hashCode => Object.hash(
        vehicleId,
        purpose,
        purposeNote,
        startOdometer,
        conditionCheck,
      );
}

@immutable
class ParkTripRequest {
  const ParkTripRequest({
    required this.endOdometer,
    required this.conditionCheck,
  });

  factory ParkTripRequest.fromJson(Map<String, Object?> json) {
    return ParkTripRequest(
      endOdometer: (json['endOdometer']! as num).toInt(),
      conditionCheck: TripConditionCheckInput.fromJson(
        Map<String, Object?>.from(
          json['conditionCheck']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final int endOdometer;
  final TripConditionCheckInput conditionCheck;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'endOdometer': endOdometer,
      'conditionCheck': conditionCheck.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ParkTripRequest &&
        other.endOdometer == endOdometer &&
        other.conditionCheck == conditionCheck;
  }

  @override
  int get hashCode => Object.hash(endOdometer, conditionCheck);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
