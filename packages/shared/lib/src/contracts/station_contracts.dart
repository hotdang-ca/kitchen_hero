import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:meta/meta.dart';

/// Base REST path for Station Admin collection endpoints.
const String adminStationsPath = '/api/v1/admin/stations';

/// REST path for updating a single Station.
String adminStationPath(String stationId) =>
    '$adminStationsPath/${Uri.encodeComponent(stationId)}';

/// REST path for generating a one-time pairing code for a Station.
String adminStationPairingCodePath(String stationId) =>
    '${adminStationPath(stationId)}/pairing_code';

/// REST path for revoking a Station's active device token.
String adminStationRevokePath(String stationId) =>
    '${adminStationPath(stationId)}/revoke';

/// REST paths for paired Station device endpoints.
const String stationPairPath = '/api/v1/stations/pair';
const String stationMePath = '/api/v1/stations/me';
const String stationRosterPath = '/api/v1/stations/roster';
const String stationPinVerifyPath = '/api/v1/stations/pin/verify';

/// Prefix distinguishing opaque Station device tokens from individual JWTs.
const String stationDeviceTokenPrefix = 'khs_';

/// HTTP request header carrying a PIN-verified acting Staff Member token on
/// requests authenticated with a Station device token.
const String actingStaffTokenHeader = 'x-acting-staff-token';

/// Structured error `details` key carrying rate-limit retry wait in seconds.
const String retryAfterSecondsDetailKey = 'retryAfterSeconds';

/// Required length of a Staff Member's Station PIN.
const int staffPinLength = 4;

final RegExp _staffPinPattern = RegExp(r'^\d{4}$');

/// Returns true iff [pin] is an exact 4-digit ASCII numeric PIN.
bool isValidStaffPin(String pin) => _staffPinPattern.hasMatch(pin);

/// Default idle auto-clear duration (in seconds) for a paired Station tablet.
const int defaultStationIdleTimeoutSeconds = 60;

/// Minimum allowed idle auto-clear duration (in seconds) for a Station.
const int minStationIdleTimeoutSeconds = 1;

/// Maximum allowed idle auto-clear duration (in seconds) for a Station.
const int maxStationIdleTimeoutSeconds = 3600;

/// Normalizes an entered Station pairing code by stripping spaces and hyphens
/// and uppercasing all characters.
String normalizePairingCode(String raw) {
  return raw.replaceAll(RegExp(r'[\s-]+'), '').toUpperCase();
}

/// Default operational view configured for a shared Station tablet.
enum StationDefaultView {
  kitchen(
    wireValue: 'kitchen',
    displayName: 'Kitchen',
    operationalSection: OperationalSection.kitchen,
  ),
  packaging(
    wireValue: 'packaging',
    displayName: 'Packaging',
    operationalSection: OperationalSection.packaging,
  );

  const StationDefaultView({
    required this.wireValue,
    required this.displayName,
    required this.operationalSection,
  });

  final String wireValue;
  final String displayName;
  final OperationalSection operationalSection;

  static StationDefaultView? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final view in StationDefaultView.values) {
      if (view.wireValue == normalized) {
        return view;
      }
    }
    return null;
  }

  static StationDefaultView fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown StationDefaultView wire value: $value');
    }
    return parsed;
  }
}

/// Lifecycle state of a Station's paired device token.
enum StationStatus {
  unpaired(wireValue: 'unpaired', displayName: 'Unpaired'),
  active(wireValue: 'active', displayName: 'Active'),
  revoked(wireValue: 'revoked', displayName: 'Revoked');

  const StationStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static StationStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in StationStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static StationStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown StationStatus wire value: $value');
    }
    return parsed;
  }
}

@immutable
class StationSummary {
  const StationSummary({
    required this.id,
    required this.name,
    required this.defaultView,
    required this.idleTimeoutSeconds,
    required this.status,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.pairedAtUtc,
    this.revokedAtUtc,
    this.pairingCodeExpiresAtUtc,
  });

  factory StationSummary.fromJson(Map<String, Object?> json) {
    final rawPairedAt = json['pairedAtUtc'] as String?;
    final rawRevokedAt = json['revokedAtUtc'] as String?;
    final rawPairingExpiresAt = json['pairingCodeExpiresAtUtc'] as String?;

    return StationSummary(
      id: json['id']! as String,
      name: json['name']! as String,
      defaultView: StationDefaultView.fromWireValue(
        json['defaultView']! as String,
      ),
      idleTimeoutSeconds: json['idleTimeoutSeconds']! as int,
      status: StationStatus.fromWireValue(json['status']! as String),
      pairedAtUtc:
          rawPairedAt == null ? null : DateTime.parse(rawPairedAt).toUtc(),
      revokedAtUtc:
          rawRevokedAt == null ? null : DateTime.parse(rawRevokedAt).toUtc(),
      pairingCodeExpiresAtUtc: rawPairingExpiresAt == null
          ? null
          : DateTime.parse(rawPairingExpiresAt).toUtc(),
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String name;
  final StationDefaultView defaultView;
  final int idleTimeoutSeconds;
  final StationStatus status;
  final DateTime? pairedAtUtc;
  final DateTime? revokedAtUtc;
  final DateTime? pairingCodeExpiresAtUtc;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'defaultView': defaultView.wireValue,
      'idleTimeoutSeconds': idleTimeoutSeconds,
      'status': status.wireValue,
      if (pairedAtUtc != null)
        'pairedAtUtc': pairedAtUtc!.toUtc().toIso8601String(),
      if (revokedAtUtc != null)
        'revokedAtUtc': revokedAtUtc!.toUtc().toIso8601String(),
      if (pairingCodeExpiresAtUtc != null)
        'pairingCodeExpiresAtUtc':
            pairingCodeExpiresAtUtc!.toUtc().toIso8601String(),
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StationSummary &&
        other.id == id &&
        other.name == name &&
        other.defaultView == defaultView &&
        other.idleTimeoutSeconds == idleTimeoutSeconds &&
        other.status == status &&
        other.pairedAtUtc?.toUtc() == pairedAtUtc?.toUtc() &&
        other.revokedAtUtc?.toUtc() == revokedAtUtc?.toUtc() &&
        other.pairingCodeExpiresAtUtc?.toUtc() ==
            pairingCodeExpiresAtUtc?.toUtc() &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        defaultView,
        idleTimeoutSeconds,
        status,
        pairedAtUtc?.toUtc(),
        revokedAtUtc?.toUtc(),
        pairingCodeExpiresAtUtc?.toUtc(),
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      );
}

@immutable
class StationListResponse {
  const StationListResponse({required this.stations});

  factory StationListResponse.fromJson(Map<String, Object?> json) {
    final rawStations = json['stations']! as List<Object?>;
    return StationListResponse(
      stations: rawStations
          .map(
            (item) => StationSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<StationSummary> stations;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'stations': stations.map((s) => s.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! StationListResponse ||
        other.stations.length != stations.length) {
      return false;
    }
    for (var i = 0; i < stations.length; i++) {
      if (other.stations[i] != stations[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(stations);
}

@immutable
class CreateStationRequest {
  const CreateStationRequest({
    required this.name,
    required this.defaultView,
    this.idleTimeoutSeconds = defaultStationIdleTimeoutSeconds,
  });

  factory CreateStationRequest.fromJson(Map<String, Object?> json) {
    return CreateStationRequest(
      name: json['name']! as String,
      defaultView: StationDefaultView.fromWireValue(
        json['defaultView']! as String,
      ),
      idleTimeoutSeconds: (json['idleTimeoutSeconds'] as int?) ??
          defaultStationIdleTimeoutSeconds,
    );
  }

  final String name;
  final StationDefaultView defaultView;
  final int idleTimeoutSeconds;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'defaultView': defaultView.wireValue,
      'idleTimeoutSeconds': idleTimeoutSeconds,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateStationRequest &&
        other.name == name &&
        other.defaultView == defaultView &&
        other.idleTimeoutSeconds == idleTimeoutSeconds;
  }

  @override
  int get hashCode => Object.hash(name, defaultView, idleTimeoutSeconds);
}

@immutable
class UpdateStationRequest {
  const UpdateStationRequest({
    required this.name,
    required this.defaultView,
    required this.idleTimeoutSeconds,
  });

  factory UpdateStationRequest.fromJson(Map<String, Object?> json) {
    return UpdateStationRequest(
      name: json['name']! as String,
      defaultView: StationDefaultView.fromWireValue(
        json['defaultView']! as String,
      ),
      idleTimeoutSeconds: json['idleTimeoutSeconds']! as int,
    );
  }

  final String name;
  final StationDefaultView defaultView;
  final int idleTimeoutSeconds;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'name': name,
      'defaultView': defaultView.wireValue,
      'idleTimeoutSeconds': idleTimeoutSeconds,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateStationRequest &&
        other.name == name &&
        other.defaultView == defaultView &&
        other.idleTimeoutSeconds == idleTimeoutSeconds;
  }

  @override
  int get hashCode => Object.hash(name, defaultView, idleTimeoutSeconds);
}

@immutable
class StationPairingCode {
  const StationPairingCode({
    required this.stationId,
    required this.pairingCode,
    required this.expiresAtUtc,
  });

  factory StationPairingCode.fromJson(Map<String, Object?> json) {
    return StationPairingCode(
      stationId: json['stationId']! as String,
      pairingCode: json['pairingCode']! as String,
      expiresAtUtc: DateTime.parse(json['expiresAtUtc']! as String).toUtc(),
    );
  }

  final String stationId;
  final String pairingCode;
  final DateTime expiresAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'stationId': stationId,
      'pairingCode': pairingCode,
      'expiresAtUtc': expiresAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StationPairingCode &&
        other.stationId == stationId &&
        other.pairingCode == pairingCode &&
        other.expiresAtUtc.toUtc() == expiresAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(stationId, pairingCode, expiresAtUtc.toUtc());
}

@immutable
class PairStationRequest {
  const PairStationRequest({required this.pairingCode});

  factory PairStationRequest.fromJson(Map<String, Object?> json) {
    return PairStationRequest(
      pairingCode: json['pairingCode']! as String,
    );
  }

  final String pairingCode;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'pairingCode': pairingCode,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PairStationRequest && other.pairingCode == pairingCode;
  }

  @override
  int get hashCode => pairingCode.hashCode;
}

@immutable
class StationSession {
  const StationSession({
    required this.deviceToken,
    required this.station,
  });

  factory StationSession.fromJson(Map<String, Object?> json) {
    return StationSession(
      deviceToken: json['deviceToken']! as String,
      station: StationSummary.fromJson(
        Map<String, Object?>.from(json['station']! as Map<Object?, Object?>),
      ),
    );
  }

  final String deviceToken;
  final StationSummary station;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'deviceToken': deviceToken,
      'station': station.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StationSession &&
        other.deviceToken == deviceToken &&
        other.station == station;
  }

  @override
  int get hashCode => Object.hash(deviceToken, station);
}

/// Safe public display representation of an active PIN-eligible Staff Member
/// shown on a paired Station tablet. Never includes email or credential hashes.
@immutable
class StationStaffMember {
  const StationStaffMember({
    required this.id,
    required this.displayName,
    required this.roles,
  });

  factory StationStaffMember.fromJson(Map<String, Object?> json) {
    final rawRoles = json['roles']! as List<Object?>;
    return StationStaffMember(
      id: json['id']! as String,
      displayName: json['displayName']! as String,
      roles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
    );
  }

  final String id;
  final String displayName;
  final List<StaffRole> roles;

  /// Short uppercase initials derived from [displayName] for avatar badges.
  String get initials {
    final parts = displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      final word = parts.first;
      return (word.length >= 2 ? word.substring(0, 2) : word).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  /// Human-readable summary of assigned Roles for Station avatar and banner UI.
  String get roleSummary => roles.map((role) => role.displayName).join(' • ');

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'displayName': displayName,
      'roles': roles.map((role) => role.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! StationStaffMember ||
        other.id != id ||
        other.displayName != displayName ||
        other.roles.length != roles.length) {
      return false;
    }
    for (var i = 0; i < roles.length; i++) {
      if (other.roles[i] != roles[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(id, displayName, Object.hashAll(roles));
}

@immutable
class StationRosterResponse {
  const StationRosterResponse({required this.staffMembers});

  factory StationRosterResponse.fromJson(Map<String, Object?> json) {
    final rawMembers = json['staffMembers']! as List<Object?>;
    return StationRosterResponse(
      staffMembers: rawMembers
          .map(
            (item) => StationStaffMember.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<StationStaffMember> staffMembers;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'staffMembers':
          staffMembers.map((member) => member.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! StationRosterResponse ||
        other.staffMembers.length != staffMembers.length) {
      return false;
    }
    for (var i = 0; i < staffMembers.length; i++) {
      if (other.staffMembers[i] != staffMembers[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(staffMembers);
}

@immutable
class VerifyStationPinRequest {
  const VerifyStationPinRequest({
    required this.staffMemberId,
    required this.pin,
  });

  factory VerifyStationPinRequest.fromJson(Map<String, Object?> json) {
    return VerifyStationPinRequest(
      staffMemberId: json['staffMemberId']! as String,
      pin: json['pin']! as String,
    );
  }

  final String staffMemberId;
  final String pin;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'staffMemberId': staffMemberId,
      'pin': pin,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VerifyStationPinRequest &&
        other.staffMemberId == staffMemberId &&
        other.pin == pin;
  }

  @override
  int get hashCode => Object.hash(staffMemberId, pin);
}

/// Short-lived PIN-verified acting attribution session bound to both a paired
/// Station and the verified Staff Member.
@immutable
class StationActingSession {
  const StationActingSession({
    required this.actingToken,
    required this.expiresAtUtc,
    required this.stationId,
    required this.staffMember,
  });

  factory StationActingSession.fromJson(Map<String, Object?> json) {
    return StationActingSession(
      actingToken: json['actingToken']! as String,
      expiresAtUtc: DateTime.parse(json['expiresAtUtc']! as String).toUtc(),
      stationId: json['stationId']! as String,
      staffMember: StationStaffMember.fromJson(
        Map<String, Object?>.from(
          json['staffMember']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final String actingToken;
  final DateTime expiresAtUtc;
  final String stationId;
  final StationStaffMember staffMember;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'actingToken': actingToken,
      'expiresAtUtc': expiresAtUtc.toUtc().toIso8601String(),
      'stationId': stationId,
      'staffMember': staffMember.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StationActingSession &&
        other.actingToken == actingToken &&
        other.expiresAtUtc.toUtc() == expiresAtUtc.toUtc() &&
        other.stationId == stationId &&
        other.staffMember == staffMember;
  }

  @override
  int get hashCode => Object.hash(
        actingToken,
        expiresAtUtc.toUtc(),
        stationId,
        staffMember,
      );
}
