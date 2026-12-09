import 'dart:async';
import 'dart:convert';

import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Callback that re-verifies an active connection's credential (e.g., on
/// heartbeat or subscription mutation) and throws [AuthException] if expired,
/// revoked, or deactivated.
typedef RealtimeSessionValidator = Future<void> Function(String rawToken);

/// In-memory authenticated WebSocket hub implementing [EventBroadcaster].
///
/// Tracks connected individual Staff Member and paired Station sockets,
/// manages topic subscriptions, handles heartbeats, and tears down
/// disconnected or revoked sessions without leaking subscriptions.
class WebSocketEventHub implements EventBroadcaster {
  WebSocketEventHub({
    required OpaqueTokenGenerator tokenGenerator,
    Clock? clock,
  })  : _tokenGenerator = tokenGenerator,
        _clock = clock ?? systemClock;

  final OpaqueTokenGenerator _tokenGenerator;
  final Clock _clock;

  final Map<String, _ClientConnection> _connections =
      <String, _ClientConnection>{};
  final Map<EventTopic, Set<String>> _topicSubscribers =
      <EventTopic, Set<String>>{};

  /// Number of currently active WebSocket connections tracked by this hub.
  int get connectionCount => _connections.length;

  /// Number of active connections subscribed to [topic].
  int subscriberCount(EventTopic topic) =>
      _topicSubscribers[topic]?.length ?? 0;

  /// Total active `(connection, topic)` subscriptions across all topics.
  int get totalSubscriptionCount => _topicSubscribers.values
      .fold<int>(0, (sum, subscribers) => sum + subscribers.length);

  /// Registers an already-authenticated WebSocket [channel] in the hub and
  /// begins processing incoming frames until close or revocation.
  String attachConnection({
    required WebSocketChannel channel,
    required RequestPrincipal principal,
    required String rawToken,
    required RealtimeSessionValidator revalidateSession,
  }) {
    final connectionId = _tokenGenerator.generateUuidV4();
    final connection = _ClientConnection(
      id: connectionId,
      channel: channel,
      principal: principal,
      rawToken: rawToken,
      revalidateSession: revalidateSession,
    );
    _connections[connectionId] = connection;

    connection.subscription = channel.stream.listen(
      (rawFrame) => _handleIncomingFrame(connection, rawFrame),
      onDone: () => _removeConnection(connectionId),
      onError: (_, __) => _removeConnection(connectionId),
      cancelOnError: true,
    );

    return connectionId;
  }

  @override
  void broadcast(RealtimeEventEnvelope event) {
    final subscriberIds = _topicSubscribers[event.topic];
    if (subscriberIds == null || subscriberIds.isEmpty) {
      return;
    }

    final encoded = jsonEncode(EventServerMessage(event: event).toJson());
    // Snapshot IDs so removing a dead socket during fan-out cannot mutate the
    // set while iterating.
    for (final connectionId in List<String>.of(subscriberIds)) {
      final connection = _connections[connectionId];
      if (connection == null) {
        subscriberIds.remove(connectionId);
        continue;
      }
      if (!connection.trySendEncoded(encoded)) {
        _removeConnection(connectionId);
      }
    }
  }

  @override
  RealtimeEventEnvelope publish({
    required EventTopic topic,
    required String eventType,
    required Map<String, Object?> payload,
    String? id,
    DateTime? timestampUtc,
  }) {
    final envelope = RealtimeEventEnvelope(
      id: id ?? _tokenGenerator.generateUuidV4(),
      topic: topic,
      eventType: eventType,
      timestampUtc: (timestampUtc ?? _clock()).toUtc(),
      payload: payload,
    );
    broadcast(envelope);
    return envelope;
  }

  /// Immediately drops all open WebSocket connections bound to [stationId]
  /// (for example when an Admin revokes the Station's device token).
  Future<void> disconnectStation(
    String stationId, {
    String code = ApiErrorCodes.tokenRevoked,
    String reason = 'Station device token has been revoked.',
  }) async {
    final targets = _connections.values
        .where(
          (conn) =>
              conn.principal is StationPrincipal &&
              (conn.principal as StationPrincipal).stationId == stationId,
        )
        .toList(growable: false);

    await Future.wait(
      targets.map(
        (conn) => _dropRevokedConnection(
          conn,
          code: code,
          message: reason,
        ),
      ),
    );
  }

  /// Immediately drops all open individual WebSocket connections bound to
  /// [staffMemberId] (for example on deactivation or forced revocation).
  Future<void> disconnectStaffMember(
    String staffMemberId, {
    String code = ApiErrorCodes.tokenRevoked,
    String reason = 'Staff Member session has been revoked.',
  }) async {
    final targets = _connections.values
        .where(
          (conn) =>
              conn.principal is IndividualPrincipal &&
              (conn.principal as IndividualPrincipal).staffMember.id ==
                  staffMemberId,
        )
        .toList(growable: false);

    await Future.wait(
      targets.map(
        (conn) => _dropRevokedConnection(
          conn,
          code: code,
          message: reason,
        ),
      ),
    );
  }

  /// Closes every active WebSocket connection and clears all topic
  /// subscriptions.
  Future<void> closeAll() async {
    final active = _connections.values.toList(growable: false);
    _connections.clear();
    _topicSubscribers.clear();

    await Future.wait(
      active.map((conn) async {
        await conn.cancelSubscription();
        try {
          await conn.channel.sink.close(1001, 'Server shutting down.');
        } on Exception {
          // Ignore errors when closing already-closed channels.
        }
      }),
    );
  }

  Future<void> _handleIncomingFrame(
    _ClientConnection connection,
    Object? rawFrame,
  ) async {
    if (!_connections.containsKey(connection.id)) return;

    if (rawFrame is! String) {
      _sendError(
        connection,
        code: ApiErrorCodes.validationError,
        message: 'WebSocket frames must be UTF-8 JSON text.',
      );
      return;
    }

    final RealtimeClientMessage message;
    try {
      final decoded = jsonDecode(rawFrame);
      if (decoded is! Map) {
        throw const FormatException('Frame must be a JSON object.');
      }
      message = RealtimeClientMessage.fromJson(
        Map<String, Object?>.from(decoded),
      );
    } on FormatException catch (error) {
      _sendError(
        connection,
        code: ApiErrorCodes.validationError,
        message: error.message,
      );
      return;
    }

    try {
      await connection.revalidateSession(connection.rawToken);
    } on AuthException catch (error) {
      await _dropRevokedConnection(
        connection,
        code: error.code,
        message: error.message,
      );
      return;
    }

    if (!_connections.containsKey(connection.id)) return;

    switch (message) {
      case SubscribeTopicsMessage(:final topics):
        for (final topic in topics) {
          connection.topics.add(topic);
          _topicSubscribers
              .putIfAbsent(topic, () => <String>{})
              .add(connection.id);
        }
        final canonicalSubscribed =
            EventTopic.values.where(topics.contains).toList(growable: false);
        connection.trySendMessage(
          SubscribedMessage(topics: canonicalSubscribed),
        );
      case UnsubscribeTopicsMessage(:final topics):
        for (final topic in topics) {
          connection.topics.remove(topic);
          final subscribers = _topicSubscribers[topic];
          if (subscribers != null) {
            subscribers.remove(connection.id);
            if (subscribers.isEmpty) {
              _topicSubscribers.remove(topic);
            }
          }
        }
        final canonicalUnsubscribed =
            EventTopic.values.where(topics.contains).toList(growable: false);
        connection.trySendMessage(
          UnsubscribedMessage(topics: canonicalUnsubscribed),
        );
      case PingMessage():
        connection.trySendMessage(
          PongMessage(timestampUtc: _clock().toUtc()),
        );
    }
  }

  Future<void> _dropRevokedConnection(
    _ClientConnection connection, {
    required String code,
    required String message,
  }) async {
    _sendError(connection, code: code, message: message);
    _removeConnection(connection.id);
    try {
      await connection.channel.sink.close(
        realtimeAuthRevokedCloseCode,
        code,
      );
    } on Exception {
      // Ignore errors if the client already dropped the socket.
    }
  }

  void _sendError(
    _ClientConnection connection, {
    required String code,
    required String message,
  }) {
    final sent = connection.trySendMessage(
      RealtimeErrorMessage(
        error: ApiError(code: code, message: message),
      ),
    );
    if (!sent) {
      _removeConnection(connection.id);
    }
  }

  void _removeConnection(String connectionId) {
    final removed = _connections.remove(connectionId);
    if (removed == null) return;

    for (final topic in removed.topics) {
      final subscribers = _topicSubscribers[topic];
      if (subscribers != null) {
        subscribers.remove(connectionId);
        if (subscribers.isEmpty) {
          _topicSubscribers.remove(topic);
        }
      }
    }
    removed.topics.clear();
    unawaited(removed.cancelSubscription());
  }
}

class _ClientConnection {
  _ClientConnection({
    required this.id,
    required this.channel,
    required this.principal,
    required this.rawToken,
    required this.revalidateSession,
  });

  final String id;
  final WebSocketChannel channel;
  final RequestPrincipal principal;
  final String rawToken;
  final RealtimeSessionValidator revalidateSession;
  final Set<EventTopic> topics = <EventTopic>{};
  StreamSubscription<Object?>? subscription;

  Future<void> cancelSubscription() async {
    await subscription?.cancel();
    subscription = null;
  }

  bool trySendMessage(RealtimeServerMessage message) {
    return trySendEncoded(jsonEncode(message.toJson()));
  }

  bool trySendEncoded(String encodedJson) {
    try {
      channel.sink.add(encodedJson);
      return true;
    } on Exception {
      return false;
    }
  }
}
