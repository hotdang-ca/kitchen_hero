import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/fleet_contracts.dart';
import 'package:meta/meta.dart';

/// Base REST path for **Trip** collection endpoints.
const String tripsPath = '/api/v1/trips';

/// REST path for listing `packed` unassigned delivery **Catering Orders**
/// ready for a **Driver** to load or add to a **Trip**.
const String tripReadyOrdersPath = '$tripsPath/ready_orders';

/// REST path for a **Driver** self-starting a catering delivery **Trip**.
const String tripDeliveryPath = '$tripsPath/delivery';

/// REST path for starting an authorized non-delivery **Trip**.
const String tripNonDeliveryPath = '$tripsPath/non_delivery';

/// REST path for fetching or updating a single **Trip**.
String tripPath(String tripId) => '$tripsPath/${Uri.encodeComponent(tripId)}';

/// REST path for a **Driver** adjusting **Trip Stops** / attached orders on an
/// `assigned` **Trip** pre-departure.
String tripStopsPath(String tripId) => '${tripPath(tripId)}/stops';

/// REST path for updating a single **Trip Stop** during delivery progression.
String tripStopPath(String tripId, String stopId) =>
    '${tripStopsPath(tripId)}/${Uri.encodeComponent(stopId)}';

/// REST path for a **Driver** confirming **Loaded** **Handoffs** and
/// departing an `assigned` catering delivery **Trip**.
String tripStartPath(String tripId) => '${tripPath(tripId)}/start';

/// REST path for cancelling an `assigned` **Trip**.
String tripCancelPath(String tripId) => '${tripPath(tripId)}/cancel';

/// REST path for parking an active (`returning` or `on_non_delivery_trip`)
/// **Trip**.
String tripParkPath(String tripId) => '${tripPath(tripId)}/park';

/// REST path for a **Manager** or **Admin** force-closing an active **Trip**.
String tripForceClosePath(String tripId) => '${tripPath(tripId)}/force_close';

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

/// Response wrapper for `GET /api/v1/trips/ready_orders`.
@immutable
class ReadyDeliveryOrdersResponse {
  const ReadyDeliveryOrdersResponse({required this.orders});

  factory ReadyDeliveryOrdersResponse.fromJson(Map<String, Object?> json) {
    final raw = json['orders'];
    if (raw is! List<Object?>) {
      throw const FormatException('Field "orders" must be a JSON array.');
    }
    return ReadyDeliveryOrdersResponse(
      orders: raw
          .map(
            (item) => TripStopOrderSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<TripStopOrderSummary> orders;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'orders': orders.map((order) => order.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReadyDeliveryOrdersResponse &&
        _listEquals(other.orders, orders);
  }

  @override
  int get hashCode => Object.hashAll(orders);
}

/// Pre-departure **Driver** adjustment of **Trip Stops** and attached orders
/// on an `assigned` delivery **Trip**.
@immutable
class AdjustAssignedTripStopsRequest {
  const AdjustAssignedTripStopsRequest({required this.stops});

  factory AdjustAssignedTripStopsRequest.fromJson(Map<String, Object?> json) {
    final rawStops = json['stops'];
    if (rawStops is! List<Object?>) {
      throw const FormatException('Field "stops" must be a JSON array.');
    }
    return AdjustAssignedTripStopsRequest(
      stops: rawStops
          .map(
            (item) => TripStopInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<TripStopInput> stops;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'stops': stops.map((s) => s.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AdjustAssignedTripStopsRequest &&
        _listEquals(other.stops, stops);
  }

  @override
  int get hashCode => Object.hashAll(stops);
}

/// Per-order **Loaded** **Handoff** confirmation submitted by a **Driver** on
/// delivery **Trip** departure.
@immutable
class DriverOrderLoadInput {
  const DriverOrderLoadInput({
    required this.cateringOrderId,
    required this.actualContainerCount,
    this.varianceType,
    this.varianceReason,
    this.note,
  });

  factory DriverOrderLoadInput.fromJson(Map<String, Object?> json) {
    return DriverOrderLoadInput(
      cateringOrderId: json['cateringOrderId']! as String,
      actualContainerCount: (json['actualContainerCount']! as num).toInt(),
      varianceType: json['varianceType'] == null
          ? null
          : VarianceType.fromWireValue(json['varianceType']! as String),
      varianceReason: json['varianceReason'] as String?,
      note: json['note'] as String?,
    );
  }

  final String cateringOrderId;
  final int actualContainerCount;
  final VarianceType? varianceType;
  final String? varianceReason;
  final String? note;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'cateringOrderId': cateringOrderId,
      'actualContainerCount': actualContainerCount,
      if (varianceType != null) 'varianceType': varianceType!.wireValue,
      if (varianceReason != null) 'varianceReason': varianceReason,
      if (note != null) 'note': note,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DriverOrderLoadInput &&
        other.cateringOrderId == cateringOrderId &&
        other.actualContainerCount == actualContainerCount &&
        other.varianceType == varianceType &&
        other.varianceReason == varianceReason &&
        other.note == note;
  }

  @override
  int get hashCode => Object.hash(
        cateringOrderId,
        actualContainerCount,
        varianceType,
        varianceReason,
        note,
      );
}

/// Request payload for a **Driver** self-starting a catering delivery **Trip**
/// (`POST /api/v1/trips/delivery`).
@immutable
class StartDeliveryTripRequest {
  const StartDeliveryTripRequest({
    required this.vehicleId,
    required this.stops,
    required this.orderLoads,
    required this.startOdometer,
    required this.conditionCheck,
  });

  factory StartDeliveryTripRequest.fromJson(Map<String, Object?> json) {
    final rawStops = json['stops'];
    if (rawStops is! List<Object?>) {
      throw const FormatException('Field "stops" must be a JSON array.');
    }
    final rawLoads = json['orderLoads'];
    if (rawLoads is! List<Object?>) {
      throw const FormatException('Field "orderLoads" must be a JSON array.');
    }
    return StartDeliveryTripRequest(
      vehicleId: json['vehicleId']! as String,
      stops: rawStops
          .map(
            (item) => TripStopInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      orderLoads: rawLoads
          .map(
            (item) => DriverOrderLoadInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      startOdometer: (json['startOdometer']! as num).toInt(),
      conditionCheck: TripConditionCheckInput.fromJson(
        Map<String, Object?>.from(
          json['conditionCheck']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final String vehicleId;
  final List<TripStopInput> stops;
  final List<DriverOrderLoadInput> orderLoads;
  final int startOdometer;
  final TripConditionCheckInput conditionCheck;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'vehicleId': vehicleId,
      'stops': stops.map((s) => s.toJson()).toList(growable: false),
      'orderLoads': orderLoads.map((l) => l.toJson()).toList(growable: false),
      'startOdometer': startOdometer,
      'conditionCheck': conditionCheck.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StartDeliveryTripRequest &&
        other.vehicleId == vehicleId &&
        _listEquals(other.stops, stops) &&
        _listEquals(other.orderLoads, orderLoads) &&
        other.startOdometer == startOdometer &&
        other.conditionCheck == conditionCheck;
  }

  @override
  int get hashCode => Object.hash(
        vehicleId,
        Object.hashAll(stops),
        Object.hashAll(orderLoads),
        startOdometer,
        conditionCheck,
      );
}

/// Request payload for a **Driver** departing an `assigned` catering delivery
/// **Trip** (`POST /api/v1/trips/<id>/start`).
@immutable
class StartAssignedTripRequest {
  const StartAssignedTripRequest({
    required this.orderLoads,
    required this.startOdometer,
    required this.conditionCheck,
  });

  factory StartAssignedTripRequest.fromJson(Map<String, Object?> json) {
    final rawLoads = json['orderLoads'];
    if (rawLoads is! List<Object?>) {
      throw const FormatException('Field "orderLoads" must be a JSON array.');
    }
    return StartAssignedTripRequest(
      orderLoads: rawLoads
          .map(
            (item) => DriverOrderLoadInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      startOdometer: (json['startOdometer']! as num).toInt(),
      conditionCheck: TripConditionCheckInput.fromJson(
        Map<String, Object?>.from(
          json['conditionCheck']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final List<DriverOrderLoadInput> orderLoads;
  final int startOdometer;
  final TripConditionCheckInput conditionCheck;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'orderLoads': orderLoads.map((l) => l.toJson()).toList(growable: false),
      'startOdometer': startOdometer,
      'conditionCheck': conditionCheck.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StartAssignedTripRequest &&
        _listEquals(other.orderLoads, orderLoads) &&
        other.startOdometer == startOdometer &&
        other.conditionCheck == conditionCheck;
  }

  @override
  int get hashCode => Object.hash(
        Object.hashAll(orderLoads),
        startOdometer,
        conditionCheck,
      );
}

/// Request payload for progressing a **Trip Stop** (`en_route`, `arrived`, or
/// `completed`) via `PATCH /api/v1/trips/<id>/stops/<stop_id>`.
@immutable
class UpdateTripStopRequest {
  const UpdateTripStopRequest({
    required this.stage,
    this.arrivalOdometer,
    this.gpsLat,
    this.gpsLng,
    this.deliveryNote,
    this.deliveryPhotoMediaId,
  });

  factory UpdateTripStopRequest.fromJson(Map<String, Object?> json) {
    return UpdateTripStopRequest(
      stage: TripStopStage.fromWireValue(json['stage']! as String),
      arrivalOdometer: (json['arrivalOdometer'] as num?)?.toInt(),
      gpsLat: (json['gpsLat'] as num?)?.toDouble(),
      gpsLng: (json['gpsLng'] as num?)?.toDouble(),
      deliveryNote: json['deliveryNote'] as String?,
      deliveryPhotoMediaId: json['deliveryPhotoMediaId'] as String?,
    );
  }

  final TripStopStage stage;
  final int? arrivalOdometer;
  final double? gpsLat;
  final double? gpsLng;
  final String? deliveryNote;
  final String? deliveryPhotoMediaId;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'stage': stage.wireValue,
      if (arrivalOdometer != null) 'arrivalOdometer': arrivalOdometer,
      if (gpsLat != null) 'gpsLat': gpsLat,
      if (gpsLng != null) 'gpsLng': gpsLng,
      if (deliveryNote != null) 'deliveryNote': deliveryNote,
      if (deliveryPhotoMediaId != null)
        'deliveryPhotoMediaId': deliveryPhotoMediaId,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateTripStopRequest &&
        other.stage == stage &&
        other.arrivalOdometer == arrivalOdometer &&
        other.gpsLat == gpsLat &&
        other.gpsLng == gpsLng &&
        other.deliveryNote == deliveryNote &&
        other.deliveryPhotoMediaId == deliveryPhotoMediaId;
  }

  @override
  int get hashCode => Object.hash(
        stage,
        arrivalOdometer,
        gpsLat,
        gpsLng,
        deliveryNote,
        deliveryPhotoMediaId,
      );
}

/// Explicit disposition selected by a **Manager** or **Admin** for each
/// non-completed **Trip Stop** during **Trip** Force-Close reconciliation.
enum ForceCloseStopDisposition {
  markDelivered(
    wireValue: 'mark_delivered',
    displayName: 'Mark Delivered',
  ),
  returnToPacked(
    wireValue: 'return_to_packed',
    displayName: 'Return to Packed',
  );

  const ForceCloseStopDisposition({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ForceCloseStopDisposition? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final disposition in ForceCloseStopDisposition.values) {
      if (disposition.wireValue == normalized) {
        return disposition;
      }
    }
    return null;
  }

  static ForceCloseStopDisposition fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown ForceCloseStopDisposition wire value: $value',
      );
    }
    return parsed;
  }
}

/// Per-stop disposition entry submitted inside [ForceCloseTripRequest].
@immutable
class ForceCloseStopDispositionInput {
  const ForceCloseStopDispositionInput({
    required this.stopId,
    required this.disposition,
  });

  factory ForceCloseStopDispositionInput.fromJson(Map<String, Object?> json) {
    return ForceCloseStopDispositionInput(
      stopId: json['stopId']! as String,
      disposition: ForceCloseStopDisposition.fromWireValue(
        json['disposition']! as String,
      ),
    );
  }

  final String stopId;
  final ForceCloseStopDisposition disposition;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'stopId': stopId,
      'disposition': disposition.wireValue,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ForceCloseStopDispositionInput &&
        other.stopId == stopId &&
        other.disposition == disposition;
  }

  @override
  int get hashCode => Object.hash(stopId, disposition);
}

/// Request payload for a **Manager** or **Admin** force-closing an active
/// **Trip** (`POST /api/v1/trips/<id>/force_close`).
@immutable
class ForceCloseTripRequest {
  const ForceCloseTripRequest({
    required this.forceCloseNote,
    this.endOdometer,
    this.stopDispositions = const <ForceCloseStopDispositionInput>[],
  });

  factory ForceCloseTripRequest.fromJson(Map<String, Object?> json) {
    final rawDispositions = json['stopDispositions'];
    final dispositions = rawDispositions == null
        ? const <ForceCloseStopDispositionInput>[]
        : (rawDispositions is List<Object?>
            ? rawDispositions
                .map(
                  (item) => ForceCloseStopDispositionInput.fromJson(
                    Map<String, Object?>.from(item! as Map<Object?, Object?>),
                  ),
                )
                .toList(growable: false)
            : throw const FormatException(
                'Field "stopDispositions" must be a JSON array.',
              ));
    return ForceCloseTripRequest(
      forceCloseNote: json['forceCloseNote']! as String,
      endOdometer: (json['endOdometer'] as num?)?.toInt(),
      stopDispositions: dispositions,
    );
  }

  final String forceCloseNote;
  final int? endOdometer;
  final List<ForceCloseStopDispositionInput> stopDispositions;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'forceCloseNote': forceCloseNote,
      if (endOdometer != null) 'endOdometer': endOdometer,
      'stopDispositions':
          stopDispositions.map((d) => d.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ForceCloseTripRequest &&
        other.forceCloseNote == forceCloseNote &&
        other.endOdometer == endOdometer &&
        _listEquals(other.stopDispositions, stopDispositions);
  }

  @override
  int get hashCode => Object.hash(
        forceCloseNote,
        endOdometer,
        Object.hashAll(stopDispositions),
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
