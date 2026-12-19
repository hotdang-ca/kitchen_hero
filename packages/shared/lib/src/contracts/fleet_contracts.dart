import 'package:kitchen_hero_shared/src/contracts/api_error.dart';
import 'package:meta/meta.dart';

/// Base REST path for bistro **Vehicle** collection endpoints.
const String vehiclesPath = '/api/v1/vehicles';

/// REST path for fetching or updating a single **Vehicle**.
String vehiclePath(String vehicleId) =>
    '$vehiclesPath/${Uri.encodeComponent(vehicleId)}';

/// REST path for deactivating (archiving) a **Vehicle**.
String vehicleDeactivatePath(String vehicleId) =>
    '${vehiclePath(vehicleId)}/deactivate';

/// REST path for reactivating a previously archived **Vehicle**.
String vehicleReactivatePath(String vehicleId) =>
    '${vehiclePath(vehicleId)}/reactivate';

/// Base REST path for polymorphic **Condition Report** collection endpoints.
const String conditionReportsPath = '/api/v1/condition_reports';

/// REST path for fetching, acknowledging, or resolving a single
/// **Condition Report**.
String conditionReportPath(String reportId) =>
    '$conditionReportsPath/${Uri.encodeComponent(reportId)}';

/// Operational availability status of a bistro **Vehicle**.
enum VehicleStatus {
  parked(wireValue: 'parked', displayName: 'Parked'),
  inTransit(wireValue: 'in_transit', displayName: 'In Transit'),
  outOfService(wireValue: 'out_of_service', displayName: 'Out of Service');

  const VehicleStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static VehicleStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in VehicleStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static VehicleStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown VehicleStatus wire value: $value');
    }
    return parsed;
  }
}

/// Polymorphic asset discriminator for a **Condition Report**.
enum ConditionReportAssetType {
  vehicle(wireValue: 'vehicle', displayName: 'Vehicle');

  const ConditionReportAssetType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ConditionReportAssetType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final assetType in ConditionReportAssetType.values) {
      if (assetType.wireValue == normalized) {
        return assetType;
      }
    }
    return null;
  }

  static ConditionReportAssetType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown ConditionReportAssetType wire value: $value',
      );
    }
    return parsed;
  }
}

/// Lifecycle phase during which a **Condition Report** was recorded.
enum ConditionReportCheckPhase {
  preTrip(wireValue: 'pre_trip', displayName: 'Pre-Trip'),
  postTrip(wireValue: 'post_trip', displayName: 'Post-Trip'),
  standalone(wireValue: 'standalone', displayName: 'Standalone');

  const ConditionReportCheckPhase({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ConditionReportCheckPhase? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final phase in ConditionReportCheckPhase.values) {
      if (phase.wireValue == normalized) {
        return phase;
      }
    }
    return null;
  }

  static ConditionReportCheckPhase fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown ConditionReportCheckPhase wire value: $value',
      );
    }
    return parsed;
  }
}

/// Severity level of a **Condition Report**.
enum ConditionReportSeverity {
  minor(wireValue: 'minor', displayName: 'Minor'),
  needsAttention(wireValue: 'needs_attention', displayName: 'Needs Attention'),
  unsafeDoNotUse(
    wireValue: 'unsafe_do_not_use',
    displayName: 'Unsafe — Do Not Use',
  );

  const ConditionReportSeverity({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ConditionReportSeverity? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final severity in ConditionReportSeverity.values) {
      if (severity.wireValue == normalized) {
        return severity;
      }
    }
    return null;
  }

  static ConditionReportSeverity fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown ConditionReportSeverity wire value: $value',
      );
    }
    return parsed;
  }
}

/// Triage and resolution lifecycle status of a **Condition Report**.
enum ConditionReportStatus {
  open(wireValue: 'open', displayName: 'Open'),
  acknowledged(wireValue: 'acknowledged', displayName: 'Acknowledged'),
  resolved(wireValue: 'resolved', displayName: 'Resolved');

  const ConditionReportStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ConditionReportStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in ConditionReportStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static ConditionReportStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown ConditionReportStatus wire value: $value',
      );
    }
    return parsed;
  }
}

/// Validates an [UpdateConditionReportRequest] identically on API and Flutter
/// clients.
({String code, String message})? validateUpdateConditionReportRequest(
  UpdateConditionReportRequest request,
) {
  if (request.status != ConditionReportStatus.acknowledged &&
      request.status != ConditionReportStatus.resolved) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Condition Report status update must be "acknowledged" or '
          '"resolved".',
    );
  }
  if (request.status == ConditionReportStatus.resolved &&
      (request.resolutionNote == null ||
          request.resolutionNote!.trim().isEmpty)) {
    return (
      code: ApiErrorCodes.resolutionNoteRequired,
      message: 'A resolution note is required when resolving a Condition '
          'Report.',
    );
  }
  return null;
}

/// Immutable representation of a bistro **Vehicle**.
@immutable
class Vehicle {
  const Vehicle({
    required this.id,
    required this.name,
    required this.licensePlate,
    required this.currentOdometer,
    required this.status,
    required this.isActive,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.openUnsafeReportCount = 0,
    this.createdByStaffId,
    this.updatedByStaffId,
  });

  factory Vehicle.fromJson(Map<String, Object?> json) {
    return Vehicle(
      id: json['id']! as String,
      name: json['name']! as String,
      licensePlate: json['licensePlate']! as String,
      currentOdometer: (json['currentOdometer']! as num).toInt(),
      status: VehicleStatus.fromWireValue(json['status']! as String),
      isActive: json['isActive']! as bool,
      openUnsafeReportCount:
          (json['openUnsafeReportCount'] as num?)?.toInt() ?? 0,
      createdByStaffId: json['createdByStaffId'] as String?,
      updatedByStaffId: json['updatedByStaffId'] as String?,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String name;
  final String licensePlate;
  final int currentOdometer;
  final VehicleStatus status;
  final bool isActive;
  final int openUnsafeReportCount;
  final String? createdByStaffId;
  final String? updatedByStaffId;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Vehicle copyWith({
    String? id,
    String? name,
    String? licensePlate,
    int? currentOdometer,
    VehicleStatus? status,
    bool? isActive,
    int? openUnsafeReportCount,
    String? createdByStaffId,
    String? updatedByStaffId,
    DateTime? createdAtUtc,
    DateTime? updatedAtUtc,
  }) {
    return Vehicle(
      id: id ?? this.id,
      name: name ?? this.name,
      licensePlate: licensePlate ?? this.licensePlate,
      currentOdometer: currentOdometer ?? this.currentOdometer,
      status: status ?? this.status,
      isActive: isActive ?? this.isActive,
      openUnsafeReportCount:
          openUnsafeReportCount ?? this.openUnsafeReportCount,
      createdByStaffId: createdByStaffId ?? this.createdByStaffId,
      updatedByStaffId: updatedByStaffId ?? this.updatedByStaffId,
      createdAtUtc: createdAtUtc ?? this.createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'licensePlate': licensePlate,
      'currentOdometer': currentOdometer,
      'status': status.wireValue,
      'isActive': isActive,
      'openUnsafeReportCount': openUnsafeReportCount,
      if (createdByStaffId != null) 'createdByStaffId': createdByStaffId,
      if (updatedByStaffId != null) 'updatedByStaffId': updatedByStaffId,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Vehicle &&
        other.id == id &&
        other.name == name &&
        other.licensePlate == licensePlate &&
        other.currentOdometer == currentOdometer &&
        other.status == status &&
        other.isActive == isActive &&
        other.openUnsafeReportCount == openUnsafeReportCount &&
        other.createdByStaffId == createdByStaffId &&
        other.updatedByStaffId == updatedByStaffId &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        licensePlate,
        currentOdometer,
        status,
        isActive,
        openUnsafeReportCount,
        createdByStaffId,
        updatedByStaffId,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      );
}

@immutable
class VehicleListResponse {
  const VehicleListResponse({required this.vehicles});

  factory VehicleListResponse.fromJson(Map<String, Object?> json) {
    final raw = json['vehicles'];
    if (raw is! List<Object?>) {
      throw const FormatException('Field "vehicles" must be a JSON array.');
    }
    return VehicleListResponse(
      vehicles: raw
          .map(
            (item) => Vehicle.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<Vehicle> vehicles;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'vehicles': vehicles.map((v) => v.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VehicleListResponse &&
        _listEquals(other.vehicles, vehicles);
  }

  @override
  int get hashCode => Object.hashAll(vehicles);
}

@immutable
class CreateVehicleRequest {
  const CreateVehicleRequest({
    required this.name,
    required this.licensePlate,
    required this.currentOdometer,
  });

  factory CreateVehicleRequest.fromJson(Map<String, Object?> json) {
    return CreateVehicleRequest(
      name: json['name']! as String,
      licensePlate: json['licensePlate']! as String,
      currentOdometer: (json['currentOdometer']! as num).toInt(),
    );
  }

  final String name;
  final String licensePlate;
  final int currentOdometer;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'licensePlate': licensePlate,
      'currentOdometer': currentOdometer,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateVehicleRequest &&
        other.name == name &&
        other.licensePlate == licensePlate &&
        other.currentOdometer == currentOdometer;
  }

  @override
  int get hashCode => Object.hash(name, licensePlate, currentOdometer);
}

@immutable
class UpdateVehicleRequest {
  const UpdateVehicleRequest({
    required this.name,
    required this.licensePlate,
    this.currentOdometer,
    this.status,
  });

  factory UpdateVehicleRequest.fromJson(Map<String, Object?> json) {
    return UpdateVehicleRequest(
      name: json['name']! as String,
      licensePlate: json['licensePlate']! as String,
      currentOdometer: (json['currentOdometer'] as num?)?.toInt(),
      status: json['status'] == null
          ? null
          : VehicleStatus.fromWireValue(json['status']! as String),
    );
  }

  final String name;
  final String licensePlate;
  final int? currentOdometer;
  final VehicleStatus? status;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'licensePlate': licensePlate,
      if (currentOdometer != null) 'currentOdometer': currentOdometer,
      if (status != null) 'status': status!.wireValue,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateVehicleRequest &&
        other.name == name &&
        other.licensePlate == licensePlate &&
        other.currentOdometer == currentOdometer &&
        other.status == status;
  }

  @override
  int get hashCode => Object.hash(name, licensePlate, currentOdometer, status);
}

/// Immutable representation of a polymorphic **Condition Report**.
@immutable
class ConditionReport {
  const ConditionReport({
    required this.id,
    required this.assetType,
    required this.assetId,
    required this.checkPhase,
    required this.reportedByStaffId,
    required this.severity,
    required this.description,
    required this.status,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.assetLabel,
    this.tripId,
    this.reportedByStaffName,
    this.photoMediaId,
    this.photoDownloadUrl,
    this.acknowledgedByStaffId,
    this.acknowledgedByStaffName,
    this.acknowledgedAtUtc,
    this.resolvedByStaffId,
    this.resolvedByStaffName,
    this.resolvedAtUtc,
    this.resolutionNote,
  });

  factory ConditionReport.fromJson(Map<String, Object?> json) {
    return ConditionReport(
      id: json['id']! as String,
      assetType:
          ConditionReportAssetType.fromWireValue(json['assetType']! as String),
      assetId: json['assetId']! as String,
      assetLabel: json['assetLabel'] as String?,
      tripId: json['tripId'] as String?,
      checkPhase: ConditionReportCheckPhase.fromWireValue(
        json['checkPhase']! as String,
      ),
      reportedByStaffId: json['reportedByStaffId']! as String,
      reportedByStaffName: json['reportedByStaffName'] as String?,
      severity:
          ConditionReportSeverity.fromWireValue(json['severity']! as String),
      description: json['description']! as String,
      photoMediaId: json['photoMediaId'] as String?,
      photoDownloadUrl: json['photoDownloadUrl'] as String?,
      status: ConditionReportStatus.fromWireValue(json['status']! as String),
      acknowledgedByStaffId: json['acknowledgedByStaffId'] as String?,
      acknowledgedByStaffName: json['acknowledgedByStaffName'] as String?,
      acknowledgedAtUtc: json['acknowledgedAtUtc'] == null
          ? null
          : DateTime.parse(json['acknowledgedAtUtc']! as String).toUtc(),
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
  final ConditionReportAssetType assetType;
  final String assetId;
  final String? assetLabel;
  final String? tripId;
  final ConditionReportCheckPhase checkPhase;
  final String reportedByStaffId;
  final String? reportedByStaffName;
  final ConditionReportSeverity severity;
  final String description;
  final String? photoMediaId;
  final String? photoDownloadUrl;
  final ConditionReportStatus status;
  final String? acknowledgedByStaffId;
  final String? acknowledgedByStaffName;
  final DateTime? acknowledgedAtUtc;
  final String? resolvedByStaffId;
  final String? resolvedByStaffName;
  final DateTime? resolvedAtUtc;
  final String? resolutionNote;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'assetType': assetType.wireValue,
      'assetId': assetId,
      if (assetLabel != null) 'assetLabel': assetLabel,
      if (tripId != null) 'tripId': tripId,
      'checkPhase': checkPhase.wireValue,
      'reportedByStaffId': reportedByStaffId,
      if (reportedByStaffName != null)
        'reportedByStaffName': reportedByStaffName,
      'severity': severity.wireValue,
      'description': description,
      if (photoMediaId != null) 'photoMediaId': photoMediaId,
      if (photoDownloadUrl != null) 'photoDownloadUrl': photoDownloadUrl,
      'status': status.wireValue,
      if (acknowledgedByStaffId != null)
        'acknowledgedByStaffId': acknowledgedByStaffId,
      if (acknowledgedByStaffName != null)
        'acknowledgedByStaffName': acknowledgedByStaffName,
      if (acknowledgedAtUtc != null)
        'acknowledgedAtUtc': acknowledgedAtUtc!.toUtc().toIso8601String(),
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
    return other is ConditionReport &&
        other.id == id &&
        other.assetType == assetType &&
        other.assetId == assetId &&
        other.assetLabel == assetLabel &&
        other.tripId == tripId &&
        other.checkPhase == checkPhase &&
        other.reportedByStaffId == reportedByStaffId &&
        other.reportedByStaffName == reportedByStaffName &&
        other.severity == severity &&
        other.description == description &&
        other.photoMediaId == photoMediaId &&
        other.photoDownloadUrl == photoDownloadUrl &&
        other.status == status &&
        other.acknowledgedByStaffId == acknowledgedByStaffId &&
        other.acknowledgedByStaffName == acknowledgedByStaffName &&
        other.acknowledgedAtUtc?.toUtc() == acknowledgedAtUtc?.toUtc() &&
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
        assetType,
        assetId,
        assetLabel,
        tripId,
        checkPhase,
        reportedByStaffId,
        reportedByStaffName,
        severity,
        description,
        photoMediaId,
        photoDownloadUrl,
        status,
        acknowledgedByStaffId,
        acknowledgedByStaffName,
        acknowledgedAtUtc?.toUtc(),
        resolvedByStaffId,
        resolvedByStaffName,
        resolvedAtUtc?.toUtc(),
        resolutionNote,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

@immutable
class ConditionReportListResponse {
  const ConditionReportListResponse({required this.conditionReports});

  factory ConditionReportListResponse.fromJson(Map<String, Object?> json) {
    final raw = json['conditionReports'];
    if (raw is! List<Object?>) {
      throw const FormatException(
        'Field "conditionReports" must be a JSON array.',
      );
    }
    return ConditionReportListResponse(
      conditionReports: raw
          .map(
            (item) => ConditionReport.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<ConditionReport> conditionReports;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'conditionReports':
          conditionReports.map((r) => r.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ConditionReportListResponse &&
        _listEquals(other.conditionReports, conditionReports);
  }

  @override
  int get hashCode => Object.hashAll(conditionReports);
}

@immutable
class CreateConditionReportRequest {
  const CreateConditionReportRequest({
    required this.assetId,
    required this.severity,
    required this.description,
    this.assetType = ConditionReportAssetType.vehicle,
    this.photoMediaId,
  });

  factory CreateConditionReportRequest.fromJson(Map<String, Object?> json) {
    return CreateConditionReportRequest(
      assetType: json['assetType'] == null
          ? ConditionReportAssetType.vehicle
          : ConditionReportAssetType.fromWireValue(
              json['assetType']! as String,
            ),
      assetId: json['assetId']! as String,
      severity:
          ConditionReportSeverity.fromWireValue(json['severity']! as String),
      description: json['description']! as String,
      photoMediaId: json['photoMediaId'] as String?,
    );
  }

  final ConditionReportAssetType assetType;
  final String assetId;
  final ConditionReportSeverity severity;
  final String description;
  final String? photoMediaId;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'assetType': assetType.wireValue,
      'assetId': assetId,
      'severity': severity.wireValue,
      'description': description,
      if (photoMediaId != null) 'photoMediaId': photoMediaId,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateConditionReportRequest &&
        other.assetType == assetType &&
        other.assetId == assetId &&
        other.severity == severity &&
        other.description == description &&
        other.photoMediaId == photoMediaId;
  }

  @override
  int get hashCode =>
      Object.hash(assetType, assetId, severity, description, photoMediaId);
}

@immutable
class UpdateConditionReportRequest {
  const UpdateConditionReportRequest({
    required this.status,
    this.resolutionNote,
    this.returnVehicleToParked = false,
  });

  factory UpdateConditionReportRequest.fromJson(Map<String, Object?> json) {
    return UpdateConditionReportRequest(
      status: ConditionReportStatus.fromWireValue(json['status']! as String),
      resolutionNote: json['resolutionNote'] as String?,
      returnVehicleToParked: json['returnVehicleToParked'] as bool? ?? false,
    );
  }

  final ConditionReportStatus status;
  final String? resolutionNote;
  final bool returnVehicleToParked;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status.wireValue,
      if (resolutionNote != null) 'resolutionNote': resolutionNote,
      if (returnVehicleToParked) 'returnVehicleToParked': returnVehicleToParked,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateConditionReportRequest &&
        other.status == status &&
        other.resolutionNote == resolutionNote &&
        other.returnVehicleToParked == returnVehicleToParked;
  }

  @override
  int get hashCode =>
      Object.hash(status, resolutionNote, returnVehicleToParked);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
