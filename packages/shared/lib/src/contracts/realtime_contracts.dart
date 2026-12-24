import 'package:kitchen_hero_shared/src/contracts/api_error.dart';
import 'package:meta/meta.dart';

/// Canonical real-time WebSocket route path on the Kitchen Hero API.
const String realtimeEventsPath = '/ws/v1/events';

/// Query parameter name accepted during WebSocket handshakes when clients
/// (such as web browsers) cannot attach an `Authorization` header.
const String realtimeAuthTokenQueryParam = 'token';

/// Custom WebSocket close code sent by the server when an active session is
/// revoked, expired, or deactivated.
const int realtimeAuthRevokedCloseCode = 4001;

/// Named domain event topics supported by the Kitchen Hero WebSocket hub.
enum EventTopic {
  checklists(wireValue: 'checklists', displayName: 'Checklists'),
  orders(wireValue: 'orders', displayName: 'Orders'),
  packaging(wireValue: 'packaging', displayName: 'Packaging'),
  trips(wireValue: 'trips', displayName: 'Trips'),
  alerts(wireValue: 'alerts', displayName: 'Alerts');

  const EventTopic({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static EventTopic? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final topic in EventTopic.values) {
      if (topic.wireValue == normalized) {
        return topic;
      }
    }
    return null;
  }

  static EventTopic fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown EventTopic wire value: $value');
    }
    return parsed;
  }
}

/// Wire message type identifiers for Kitchen Hero WebSocket JSON frames.
abstract final class RealtimeMessageTypes {
  static const String subscribe = 'subscribe';
  static const String unsubscribe = 'unsubscribe';
  static const String ping = 'ping';
  static const String subscribed = 'subscribed';
  static const String unsubscribed = 'unsubscribed';
  static const String pong = 'pong';
  static const String event = 'event';
  static const String error = 'error';
}

/// Canonical domain event type identifiers carried inside
/// [RealtimeEventEnvelope.eventType].
///
/// Payload field notes on alert/escalation events reflect the canonical keys
/// published by the API services so Flutter consumers do not need to grep
/// across backend handlers.
abstract final class RealtimeEventTypes {
  static const String checklistRunCreated = 'checklist.run_created';
  static const String checklistRunUpdated = 'checklist.run_updated';

  /// Payload keys: `runId`, `templateId`, `title`, `runType`, `scheduledDate`,
  /// `status`, `assignedRoles`, optional `defaultStationId`, `dueAtUtc`.
  static const String checklistRunOverdue = 'checklist.run_overdue';
  static const String checklistItemUpdated = 'checklist.item_updated';

  /// Payload keys: `runId`, `runTitle`, `itemId`, `itemLabel`,
  /// `measurementValue`, optional `measurementUnit`, `minValue`, `maxValue`,
  /// `staffMemberId`.
  static const String alertMeasurementOutOfRange =
      'alert.measurement_out_of_range';
  static const String orderCreated = 'order.created';
  static const String orderUpdated = 'order.updated';
  static const String orderMidFlightEdited = 'order.mid_flight_edited';
  static const String orderCancelled = 'order.cancelled';

  /// Payload keys: `orderId`, `orderNumber`, `clientName`, `status`,
  /// `previousStatus`, `zone` (`PackZone`), `action`
  /// (`KitchenReadinessAction`), `actorStaffMemberId`, optional `stationId`,
  /// `etaAtUtc`, `delayReason`, `updatedAtUtc`. Published to both `orders` and
  /// `packaging` topics.
  static const String orderKitchenReadinessUpdated =
      'order.kitchen_readiness_updated';
  static const String orderPacked = 'order.packed';
  static const String packItemUpdated = 'pack_item.updated';
  static const String packItemAdded = 'pack_item.added';
  static const String packItemRemovalAcknowledged =
      'pack_item.removal_acknowledged';
  static const String varianceCreated = 'variance.created';
  static const String varianceResolved = 'variance.resolved';

  /// Payload keys: `orderId`, `orderNumber`, `status`, `clientName`,
  /// `reopenedFromPacked`, `changedCount`, `addedCount`, `removedCount`,
  /// `updatedAtUtc`.
  static const String alertOrderMidFlightEdited =
      'alert.order_mid_flight_edited';

  /// Same payload as [orderKitchenReadinessUpdated] when `action == delay_eta`.
  static const String alertKitchenDelayEta = 'alert.kitchen_delay_eta';

  /// Payload keys: `varianceId`, `orderId`, `orderNumber`, `clientName`,
  /// `varianceType`, `reason`, `actorStaffMemberId`, `createdAtUtc`, plus
  /// `packItemId` + `componentName` for Pack Item variances OR `handoffId`
  /// (without `componentName`) for Handoff variances.
  static const String alertVarianceCreated = 'alert.variance_created';
  static const String vehicleUpdated = 'vehicle.updated';
  static const String conditionReportCreated = 'condition_report.created';
  static const String conditionReportUpdated = 'condition_report.updated';
  static const String handoffRecorded = 'handoff.recorded';

  /// Payload keys: `tripId`, `vehicleId`, `driverStaffId`, `purpose`
  /// (`TripPurpose`), `stage` (`TripStage`).
  static const String tripCreated = 'trip.created';
  static const String tripUpdated = 'trip.updated';
  static const String tripStarted = 'trip.started';
  static const String tripStopUpdated = 'trip.stop_updated';
  static const String tripParked = 'trip.parked';
  static const String tripForceClosed = 'trip.force_closed';
  static const String tripCancelled = 'trip.cancelled';

  /// Payload keys: `conditionReportId`, `assetType`, `assetId`, optional
  /// `assetName`, `severity` (`ConditionReportSeverity`).
  static const String alertConditionReportCreated =
      'alert.condition_report_created';

  /// Payload keys: `vehicleId`, optional `vehicleName`, `conditionReportId`.
  static const String alertVehicleOutOfService = 'alert.vehicle_out_of_service';
}

/// Client-visible WebSocket connection lifecycle states rendered by the app
/// shell connection-status indicator.
enum RealtimeConnectionStatus {
  disconnected(wireValue: 'disconnected', displayName: 'Disconnected'),
  connecting(wireValue: 'connecting', displayName: 'Connecting'),
  connected(wireValue: 'connected', displayName: 'Connected'),
  reconnecting(wireValue: 'reconnecting', displayName: 'Reconnecting');

  const RealtimeConnectionStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;
}

/// Typed domain event envelope broadcast by the server to subscribers of
/// [topic].
@immutable
class RealtimeEventEnvelope {
  const RealtimeEventEnvelope({
    required this.id,
    required this.topic,
    required this.eventType,
    required this.timestampUtc,
    required this.payload,
  });

  factory RealtimeEventEnvelope.fromJson(Map<String, Object?> json) {
    final rawPayload = json['payload'];
    if (rawPayload is! Map) {
      throw const FormatException(
        'Field "payload" must be a JSON object.',
      );
    }
    return RealtimeEventEnvelope(
      id: json['id']! as String,
      topic: EventTopic.fromWireValue(json['topic']! as String),
      eventType: json['eventType']! as String,
      timestampUtc: DateTime.parse(json['timestampUtc']! as String).toUtc(),
      payload: Map<String, Object?>.from(rawPayload),
    );
  }

  final String id;
  final EventTopic topic;
  final String eventType;
  final DateTime timestampUtc;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'topic': topic.wireValue,
      'eventType': eventType,
      'timestampUtc': timestampUtc.toUtc().toIso8601String(),
      'payload': payload,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RealtimeEventEnvelope &&
        other.id == id &&
        other.topic == topic &&
        other.eventType == eventType &&
        other.timestampUtc.toUtc() == timestampUtc.toUtc() &&
        _deepEquals(other.payload, payload);
  }

  @override
  int get hashCode => Object.hash(
        id,
        topic,
        eventType,
        timestampUtc.toUtc(),
        _deepHash(payload),
      );

  @override
  String toString() =>
      'RealtimeEventEnvelope(id: $id, topic: ${topic.wireValue}, '
      'eventType: $eventType, timestampUtc: ${timestampUtc.toUtc()})';
}

/// Client-to-server WebSocket control messages.
@immutable
sealed class RealtimeClientMessage {
  const RealtimeClientMessage();

  factory RealtimeClientMessage.fromJson(Map<String, Object?> json) {
    final rawType = json['type'];
    if (rawType is! String) {
      throw const FormatException('Field "type" must be a string.');
    }
    return switch (rawType) {
      RealtimeMessageTypes.subscribe => SubscribeTopicsMessage(
          topics: _parseTopicList(json['topics']),
        ),
      RealtimeMessageTypes.unsubscribe => UnsubscribeTopicsMessage(
          topics: _parseTopicList(json['topics']),
        ),
      RealtimeMessageTypes.ping => PingMessage(
          timestampUtc: json['timestampUtc'] == null
              ? null
              : DateTime.parse(json['timestampUtc']! as String).toUtc(),
        ),
      _ => throw FormatException('Unknown client message type: $rawType'),
    };
  }

  String get type;

  Map<String, Object?> toJson();
}

@immutable
final class SubscribeTopicsMessage extends RealtimeClientMessage {
  const SubscribeTopicsMessage({required this.topics});

  final List<EventTopic> topics;

  @override
  String get type => RealtimeMessageTypes.subscribe;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'topics': topics.map((topic) => topic.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SubscribeTopicsMessage && _listEquals(other.topics, topics);
  }

  @override
  int get hashCode => Object.hash(type, Object.hashAll(topics));
}

@immutable
final class UnsubscribeTopicsMessage extends RealtimeClientMessage {
  const UnsubscribeTopicsMessage({required this.topics});

  final List<EventTopic> topics;

  @override
  String get type => RealtimeMessageTypes.unsubscribe;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'topics': topics.map((topic) => topic.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UnsubscribeTopicsMessage &&
        _listEquals(other.topics, topics);
  }

  @override
  int get hashCode => Object.hash(type, Object.hashAll(topics));
}

@immutable
final class PingMessage extends RealtimeClientMessage {
  const PingMessage({this.timestampUtc});

  final DateTime? timestampUtc;

  @override
  String get type => RealtimeMessageTypes.ping;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      if (timestampUtc != null)
        'timestampUtc': timestampUtc!.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PingMessage &&
        other.timestampUtc?.toUtc() == timestampUtc?.toUtc();
  }

  @override
  int get hashCode => Object.hash(type, timestampUtc?.toUtc());
}

/// Server-to-client WebSocket frames.
@immutable
sealed class RealtimeServerMessage {
  const RealtimeServerMessage();

  factory RealtimeServerMessage.fromJson(Map<String, Object?> json) {
    final rawType = json['type'];
    if (rawType is! String) {
      throw const FormatException('Field "type" must be a string.');
    }
    return switch (rawType) {
      RealtimeMessageTypes.subscribed => SubscribedMessage(
          topics: _parseTopicList(json['topics']),
        ),
      RealtimeMessageTypes.unsubscribed => UnsubscribedMessage(
          topics: _parseTopicList(json['topics']),
        ),
      RealtimeMessageTypes.pong => PongMessage(
          timestampUtc: DateTime.parse(json['timestampUtc']! as String).toUtc(),
        ),
      RealtimeMessageTypes.event => EventServerMessage(
          event: RealtimeEventEnvelope.fromJson(
            Map<String, Object?>.from(
              json['event']! as Map<Object?, Object?>,
            ),
          ),
        ),
      RealtimeMessageTypes.error => RealtimeErrorMessage(
          error: ApiError.fromJson(
            Map<String, Object?>.from(
              json['error']! as Map<Object?, Object?>,
            ),
          ),
        ),
      _ => throw FormatException('Unknown server message type: $rawType'),
    };
  }

  String get type;

  Map<String, Object?> toJson();
}

@immutable
final class SubscribedMessage extends RealtimeServerMessage {
  const SubscribedMessage({required this.topics});

  final List<EventTopic> topics;

  @override
  String get type => RealtimeMessageTypes.subscribed;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'topics': topics.map((topic) => topic.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SubscribedMessage && _listEquals(other.topics, topics);
  }

  @override
  int get hashCode => Object.hash(type, Object.hashAll(topics));
}

@immutable
final class UnsubscribedMessage extends RealtimeServerMessage {
  const UnsubscribedMessage({required this.topics});

  final List<EventTopic> topics;

  @override
  String get type => RealtimeMessageTypes.unsubscribed;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'topics': topics.map((topic) => topic.wireValue).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UnsubscribedMessage && _listEquals(other.topics, topics);
  }

  @override
  int get hashCode => Object.hash(type, Object.hashAll(topics));
}

@immutable
final class PongMessage extends RealtimeServerMessage {
  const PongMessage({required this.timestampUtc});

  final DateTime timestampUtc;

  @override
  String get type => RealtimeMessageTypes.pong;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'timestampUtc': timestampUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is PongMessage &&
        other.timestampUtc.toUtc() == timestampUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(type, timestampUtc.toUtc());
}

@immutable
final class EventServerMessage extends RealtimeServerMessage {
  const EventServerMessage({required this.event});

  final RealtimeEventEnvelope event;

  @override
  String get type => RealtimeMessageTypes.event;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'event': event.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EventServerMessage && other.event == event;
  }

  @override
  int get hashCode => Object.hash(type, event);
}

@immutable
final class RealtimeErrorMessage extends RealtimeServerMessage {
  const RealtimeErrorMessage({required this.error});

  final ApiError error;

  @override
  String get type => RealtimeMessageTypes.error;

  @override
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'type': type,
      'error': error.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is RealtimeErrorMessage && other.error == error;
  }

  @override
  int get hashCode => Object.hash(type, error);
}

List<EventTopic> _parseTopicList(Object? rawTopics) {
  if (rawTopics is! List<Object?>) {
    throw const FormatException('Field "topics" must be a JSON array.');
  }
  return rawTopics.map((item) {
    if (item is! String) {
      throw const FormatException('Every topic entry must be a string.');
    }
    return EventTopic.fromWireValue(item);
  }).toList(growable: false);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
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
