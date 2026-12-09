import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Internal server-side interface for publishing real-time domain events to
/// subscribed WebSocket clients without coupling domain services to socket
/// connection management.
abstract interface class EventBroadcaster {
  /// Broadcasts an already-constructed [event] to all active clients subscribed
  /// to `event.topic`.
  void broadcast(RealtimeEventEnvelope event);

  /// Creates and broadcasts a [RealtimeEventEnvelope] for [topic], returning
  /// the published envelope.
  RealtimeEventEnvelope publish({
    required EventTopic topic,
    required String eventType,
    required Map<String, Object?> payload,
    String? id,
    DateTime? timestampUtc,
  });
}
