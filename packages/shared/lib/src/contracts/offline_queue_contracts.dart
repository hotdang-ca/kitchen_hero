import 'package:meta/meta.dart';

/// High-frequency operational mutations eligible for lightweight offline
/// write-queue persistence and idempotent replay (ADR-0004).
enum OfflineMutationOperationType {
  updateChecklistRunItem(
    wireValue: 'update_checklist_run_item',
    displayLabel: 'Checklist Item Update',
  ),
  acknowledgeRemovedPackItem(
    wireValue: 'acknowledge_removed_pack_item',
    displayLabel: 'Acknowledge Removed Pack Item',
  ),
  updateKitchenReadiness(
    wireValue: 'update_kitchen_readiness',
    displayLabel: 'Kitchen Readiness Signal',
  ),
  resolvePackItem(
    wireValue: 'resolve_pack_item',
    displayLabel: 'Pack Item Resolution',
  ),
  markOrderPacked(
    wireValue: 'mark_order_packed',
    displayLabel: 'Mark Order Packed',
  ),
  recordClientPickup(
    wireValue: 'record_client_pickup',
    displayLabel: 'Client Pickup Handoff',
  ),
  startDeliveryTrip(
    wireValue: 'start_delivery_trip',
    displayLabel: 'Start Delivery Trip',
  ),
  startAssignedTrip(
    wireValue: 'start_assigned_trip',
    displayLabel: 'Start Assigned Trip',
  ),
  updateTripStop(
    wireValue: 'update_trip_stop',
    displayLabel: 'Trip Stop Update',
  ),
  startNonDeliveryTrip(
    wireValue: 'start_non_delivery_trip',
    displayLabel: 'Start Non-Delivery Trip',
  ),
  parkTrip(
    wireValue: 'park_trip',
    displayLabel: 'Park Vehicle Trip',
  );

  const OfflineMutationOperationType({
    required this.wireValue,
    required this.displayLabel,
  });

  final String wireValue;
  final String displayLabel;

  static OfflineMutationOperationType? tryFromWireValue(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in OfflineMutationOperationType.values) {
      if (value.wireValue == normalized) return value;
    }
    return null;
  }

  static OfflineMutationOperationType fromWireValue(String raw) {
    final parsed = tryFromWireValue(raw);
    if (parsed == null) {
      throw ArgumentError.value(
        raw,
        'raw',
        'Unknown OfflineMutationOperationType',
      );
    }
    return parsed;
  }
}

/// Lifecycle state of an entry in the lightweight offline write-queue.
enum OfflineQueueItemStatus {
  pending('pending'),
  conflict('conflict'),
  needsPinReverification('needs_pin_reverification');

  const OfflineQueueItemStatus(this.wireValue);

  final String wireValue;

  static OfflineQueueItemStatus? tryFromWireValue(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in OfflineQueueItemStatus.values) {
      if (value.wireValue == normalized) return value;
    }
    return null;
  }

  static OfflineQueueItemStatus fromWireValue(String raw) {
    final parsed = tryFromWireValue(raw);
    if (parsed == null) {
      throw ArgumentError.value(
        raw,
        'raw',
        'Unknown OfflineQueueItemStatus',
      );
    }
    return parsed;
  }
}

/// Persisted envelope for a single queued high-frequency operational mutation
/// awaiting idempotent replay (ADR-0004).
@immutable
class OfflineMutationEntry {
  const OfflineMutationEntry({
    required this.idempotencyKey,
    required this.operationType,
    required this.endpoint,
    required this.payload,
    required this.queuedAtUtc,
    required this.sessionScope,
    this.actingStaffId,
    this.actingStaffDisplayName,
    this.summary,
    this.status = OfflineQueueItemStatus.pending,
    this.attemptCount = 0,
    this.lastErrorCode,
    this.lastErrorMessage,
    this.lastHttpStatusCode,
  });

  factory OfflineMutationEntry.fromJson(Map<String, Object?> json) {
    final rawPayload = json['payload'];
    final payload = rawPayload is Map
        ? _copyJsonMap(rawPayload)
        : const <String, Object?>{};
    final rawStatus = json['status'];
    final status = rawStatus is String
        ? OfflineQueueItemStatus.fromWireValue(rawStatus)
        : OfflineQueueItemStatus.pending;

    return OfflineMutationEntry(
      idempotencyKey: json['idempotencyKey']! as String,
      operationType: OfflineMutationOperationType.fromWireValue(
        json['operationType']! as String,
      ),
      endpoint: json['endpoint']! as String,
      payload: payload,
      queuedAtUtc: DateTime.parse(json['queuedAtUtc']! as String).toUtc(),
      sessionScope: json['sessionScope']! as String,
      actingStaffId: json['actingStaffId'] as String?,
      actingStaffDisplayName: json['actingStaffDisplayName'] as String?,
      summary: json['summary'] as String?,
      status: status,
      attemptCount: (json['attemptCount'] as num?)?.toInt() ?? 0,
      lastErrorCode: json['lastErrorCode'] as String?,
      lastErrorMessage: json['lastErrorMessage'] as String?,
      lastHttpStatusCode: (json['lastHttpStatusCode'] as num?)?.toInt(),
    );
  }

  final String idempotencyKey;
  final OfflineMutationOperationType operationType;
  final String endpoint;
  final Map<String, Object?> payload;
  final DateTime queuedAtUtc;
  final String sessionScope;
  final String? actingStaffId;
  final String? actingStaffDisplayName;
  final String? summary;
  final OfflineQueueItemStatus status;
  final int attemptCount;
  final String? lastErrorCode;
  final String? lastErrorMessage;
  final int? lastHttpStatusCode;

  OfflineMutationEntry copyWith({
    OfflineQueueItemStatus? status,
    int? attemptCount,
    String? lastErrorCode,
    String? lastErrorMessage,
    int? lastHttpStatusCode,
    bool clearLastError = false,
  }) {
    return OfflineMutationEntry(
      idempotencyKey: idempotencyKey,
      operationType: operationType,
      endpoint: endpoint,
      payload: payload,
      queuedAtUtc: queuedAtUtc,
      sessionScope: sessionScope,
      actingStaffId: actingStaffId,
      actingStaffDisplayName: actingStaffDisplayName,
      summary: summary,
      status: status ?? this.status,
      attemptCount: attemptCount ?? this.attemptCount,
      lastErrorCode:
          clearLastError ? null : (lastErrorCode ?? this.lastErrorCode),
      lastErrorMessage:
          clearLastError ? null : (lastErrorMessage ?? this.lastErrorMessage),
      lastHttpStatusCode: clearLastError
          ? null
          : (lastHttpStatusCode ?? this.lastHttpStatusCode),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'idempotencyKey': idempotencyKey,
      'operationType': operationType.wireValue,
      'endpoint': endpoint,
      'payload': payload,
      'queuedAtUtc': queuedAtUtc.toUtc().toIso8601String(),
      'sessionScope': sessionScope,
      if (actingStaffId != null) 'actingStaffId': actingStaffId,
      if (actingStaffDisplayName != null)
        'actingStaffDisplayName': actingStaffDisplayName,
      if (summary != null) 'summary': summary,
      'status': status.wireValue,
      'attemptCount': attemptCount,
      if (lastErrorCode != null) 'lastErrorCode': lastErrorCode,
      if (lastErrorMessage != null) 'lastErrorMessage': lastErrorMessage,
      if (lastHttpStatusCode != null) 'lastHttpStatusCode': lastHttpStatusCode,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is OfflineMutationEntry &&
        other.idempotencyKey == idempotencyKey &&
        other.operationType == operationType &&
        other.endpoint == endpoint &&
        _deepEquals(other.payload, payload) &&
        other.queuedAtUtc.toUtc() == queuedAtUtc.toUtc() &&
        other.sessionScope == sessionScope &&
        other.actingStaffId == actingStaffId &&
        other.actingStaffDisplayName == actingStaffDisplayName &&
        other.summary == summary &&
        other.status == status &&
        other.attemptCount == attemptCount &&
        other.lastErrorCode == lastErrorCode &&
        other.lastErrorMessage == lastErrorMessage &&
        other.lastHttpStatusCode == lastHttpStatusCode;
  }

  @override
  int get hashCode => Object.hash(
        idempotencyKey,
        operationType,
        endpoint,
        _deepHash(payload),
        queuedAtUtc.toUtc(),
        sessionScope,
        actingStaffId,
        actingStaffDisplayName,
        summary,
        status,
        attemptCount,
        lastErrorCode,
        lastErrorMessage,
        lastHttpStatusCode,
      );

  @override
  String toString() => 'OfflineMutationEntry(key: $idempotencyKey, '
      'op: ${operationType.wireValue}, '
      'status: ${status.wireValue}, attempts: $attemptCount)';
}

Map<String, Object?> _copyJsonMap(Map<Object?, Object?> raw) {
  final copy = <String, Object?>{};
  for (final entry in raw.entries) {
    final key = entry.key! as String;
    final value = entry.value;
    if (value is Map) {
      copy[key] = _copyJsonMap(value);
    } else if (value is List) {
      copy[key] = _copyJsonList(value);
    } else {
      copy[key] = value;
    }
  }
  return copy;
}

List<Object?> _copyJsonList(List<Object?> raw) {
  return raw.map((item) {
    if (item is Map) return _copyJsonMap(item);
    if (item is List) return _copyJsonList(item);
    return item;
  }).toList(growable: false);
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_deepEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map((e) => Object.hash(e.key, _deepHash(e.value))),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(_deepHash));
  }
  return value.hashCode;
}
