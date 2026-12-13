import 'package:meta/meta.dart';

/// REST path for API liveness checks.
const String healthLivePath = '/api/v1/health/live';

/// REST path for API readiness checks.
const String healthReadyPath = '/api/v1/health/ready';

abstract final class HealthStatuses {
  static const String ok = 'ok';
  static const String up = 'up';
  static const String down = 'down';
}

@immutable
class LivenessStatus {
  const LivenessStatus({
    required this.status,
    required this.service,
    required this.timestampUtc,
  });

  factory LivenessStatus.fromJson(Map<String, Object?> json) {
    return LivenessStatus(
      status: json['status']! as String,
      service: json['service']! as String,
      timestampUtc: DateTime.parse(json['timestampUtc']! as String).toUtc(),
    );
  }

  final String status;
  final String service;
  final DateTime timestampUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status,
      'service': service,
      'timestampUtc': timestampUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LivenessStatus &&
        other.status == status &&
        other.service == service &&
        other.timestampUtc.toUtc() == timestampUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(status, service, timestampUtc.toUtc());
}

@immutable
class DependencyHealth {
  const DependencyHealth({
    required this.healthy,
    this.message,
  });

  factory DependencyHealth.fromJson(Map<String, Object?> json) {
    final status = json['status']! as String;
    return DependencyHealth(
      healthy: status == HealthStatuses.up,
      message: json['message'] as String?,
    );
  }

  final bool healthy;
  final String? message;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': healthy ? HealthStatuses.up : HealthStatuses.down,
      if (message != null) 'message': message,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DependencyHealth &&
        other.healthy == healthy &&
        other.message == message;
  }

  @override
  int get hashCode => Object.hash(healthy, message);
}

@immutable
class ReadinessStatus {
  const ReadinessStatus({
    required this.status,
    required this.service,
    required this.bistroName,
    required this.bistroTimezone,
    required this.timestampUtc,
    required this.postgres,
    required this.objectStorage,
  });

  factory ReadinessStatus.fromJson(Map<String, Object?> json) {
    final dependencies = Map<String, Object?>.from(
      json['dependencies']! as Map<Object?, Object?>,
    );
    return ReadinessStatus(
      status: json['status']! as String,
      service: json['service']! as String,
      bistroName: json['bistroName']! as String,
      bistroTimezone: json['bistroTimezone']! as String,
      timestampUtc: DateTime.parse(json['timestampUtc']! as String).toUtc(),
      postgres: DependencyHealth.fromJson(
        Map<String, Object?>.from(
          dependencies['postgres']! as Map<Object?, Object?>,
        ),
      ),
      objectStorage: DependencyHealth.fromJson(
        Map<String, Object?>.from(
          dependencies['objectStorage']! as Map<Object?, Object?>,
        ),
      ),
    );
  }

  final String status;
  final String service;
  final String bistroName;
  final String bistroTimezone;
  final DateTime timestampUtc;
  final DependencyHealth postgres;
  final DependencyHealth objectStorage;

  bool get isReady =>
      status == HealthStatuses.ok && postgres.healthy && objectStorage.healthy;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': status,
      'service': service,
      'bistroName': bistroName,
      'bistroTimezone': bistroTimezone,
      'timestampUtc': timestampUtc.toUtc().toIso8601String(),
      'dependencies': <String, Object?>{
        'postgres': postgres.toJson(),
        'objectStorage': objectStorage.toJson(),
      },
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReadinessStatus &&
        other.status == status &&
        other.service == service &&
        other.bistroName == bistroName &&
        other.bistroTimezone == bistroTimezone &&
        other.timestampUtc.toUtc() == timestampUtc.toUtc() &&
        other.postgres == postgres &&
        other.objectStorage == objectStorage;
  }

  @override
  int get hashCode => Object.hash(
        status,
        service,
        bistroName,
        bistroTimezone,
        timestampUtc.toUtc(),
        postgres,
        objectStorage,
      );
}
