import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:meta/meta.dart';

/// Prefix distinguishing opaque Station device tokens from individual JWTs.
const String stationDeviceTokenPrefix = 'khs_';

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
