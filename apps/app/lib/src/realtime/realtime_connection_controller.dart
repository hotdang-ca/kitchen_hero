import 'dart:async';
import 'dart:math' as math;

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Manages the authenticated WebSocket connection for the active individual or
/// Station session, including automatic exponential-backoff reconnection,
/// periodic heartbeat ping/pong liveness checks, topic re-subscription on
/// reconnect, and live domain event delivery.
class RealtimeConnectionController extends ChangeNotifier {
  RealtimeConnectionController({
    required KitchenHeroTransport transport,
    this.initialReconnectDelay = const Duration(seconds: 1),
    this.maxReconnectDelay = const Duration(seconds: 30),
    this.heartbeatInterval = const Duration(seconds: 25),
    this.heartbeatTimeout = const Duration(seconds: 10),
    this.onTerminalAuthError,
  }) : _transport = transport;

  final KitchenHeroTransport _transport;
  final Duration initialReconnectDelay;
  final Duration maxReconnectDelay;
  final Duration heartbeatInterval;
  final Duration heartbeatTimeout;
  final Future<void> Function(String errorCode)? onTerminalAuthError;

  final StreamController<RealtimeEventEnvelope> _eventsController =
      StreamController<RealtimeEventEnvelope>.broadcast();
  final Set<EventTopic> _desiredTopics = <EventTopic>{};

  RealtimeConnectionStatus _status = RealtimeConnectionStatus.disconnected;
  String? _activeToken;
  String? _lastErrorMessage;
  int _reconnectAttempt = 0;
  int _connectionGeneration = 0;
  bool _disposed = false;

  KitchenHeroRealtimeSocket? _socket;
  StreamSubscription<RealtimeServerMessage>? _socketSubscription;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  Timer? _heartbeatTimeoutTimer;

  RealtimeConnectionStatus get status => _status;

  Set<EventTopic> get subscribedTopics =>
      Set<EventTopic>.unmodifiable(_desiredTopics);

  int get reconnectAttempt => _reconnectAttempt;

  String? get lastErrorMessage => _lastErrorMessage;

  Stream<RealtimeEventEnvelope> get events => _eventsController.stream;

  /// Connects (or reconnects if [token] changed) using [token] and ensures all
  /// [topics] are subscribed upon connect and across subsequent reconnects.
  Future<void> connect({
    required String token,
    Set<EventTopic> topics = const <EventTopic>{},
  }) async {
    if (_disposed) return;

    final tokenChanged = _activeToken != token;
    _activeToken = token;
    _desiredTopics
      ..clear()
      ..addAll(topics);

    if (!tokenChanged && _status == RealtimeConnectionStatus.connected) {
      if (_desiredTopics.isNotEmpty) {
        _sendSafe(
          SubscribeTopicsMessage(topics: _orderedTopics(_desiredTopics)),
        );
      }
      return;
    }

    _connectionGeneration += 1;
    final generation = _connectionGeneration;
    _cancelTimers();
    await _closeCurrentSocket();
    if (_disposed || generation != _connectionGeneration) return;

    _reconnectAttempt = 0;
    _lastErrorMessage = null;
    _setStatus(RealtimeConnectionStatus.connecting);
    await _attemptConnect(generation);
  }

  /// Subscribes to additional [topics] immediately if connected and persists
  /// them for automatic re-subscription after reconnects.
  void subscribe(Iterable<EventTopic> topics) {
    final added = <EventTopic>[];
    for (final topic in topics) {
      if (_desiredTopics.add(topic)) {
        added.add(topic);
      }
    }
    if (added.isNotEmpty && _status == RealtimeConnectionStatus.connected) {
      _sendSafe(SubscribeTopicsMessage(topics: _orderedTopics(added)));
    }
  }

  /// Unsubscribes from [topics] immediately if connected and removes them from
  /// the desired topic set.
  void unsubscribe(Iterable<EventTopic> topics) {
    final removed = <EventTopic>[];
    for (final topic in topics) {
      if (_desiredTopics.remove(topic)) {
        removed.add(topic);
      }
    }
    if (removed.isNotEmpty && _status == RealtimeConnectionStatus.connected) {
      _sendSafe(UnsubscribeTopicsMessage(topics: _orderedTopics(removed)));
    }
  }

  /// Immediately retries connecting if an active session token is configured.
  Future<void> reconnectNow() async {
    if (_disposed || _activeToken == null) return;
    _connectionGeneration += 1;
    final generation = _connectionGeneration;
    _cancelTimers();
    await _closeCurrentSocket();
    if (_disposed || generation != _connectionGeneration) return;

    _reconnectAttempt = 0;
    _setStatus(RealtimeConnectionStatus.connecting);
    await _attemptConnect(generation);
  }

  /// Cleanly closes any open WebSocket connection and cancels reconnect and
  /// heartbeat timers.
  Future<void> disconnect() async {
    _connectionGeneration += 1;
    _activeToken = null;
    _desiredTopics.clear();
    _reconnectAttempt = 0;
    _lastErrorMessage = null;
    _cancelTimers();
    _setStatus(RealtimeConnectionStatus.disconnected);
    await _closeCurrentSocket();
  }

  /// Computes the exponential backoff duration for [attemptIndex] (0-based),
  /// clamped to [maxReconnectDelay].
  Duration computeBackoffDelay(int attemptIndex) {
    final cappedShift = math.min(attemptIndex, 10);
    final multiplier = 1 << cappedShift;
    final candidateMs = initialReconnectDelay.inMilliseconds * multiplier;
    final maxMs = maxReconnectDelay.inMilliseconds;
    return Duration(milliseconds: math.min(candidateMs, maxMs));
  }

  Future<void> _attemptConnect(int generation) async {
    final token = _activeToken;
    if (_disposed || token == null || generation != _connectionGeneration) {
      return;
    }

    try {
      final socket = await _transport.connectRealtime(token: token);
      if (_disposed || generation != _connectionGeneration) {
        await socket.close();
        return;
      }

      _socket = socket;
      _reconnectAttempt = 0;
      _lastErrorMessage = null;

      _socketSubscription = socket.messages.listen(
        (message) => _handleServerMessage(generation, message),
        onError: (Object error, StackTrace _) {
          if (_disposed || generation != _connectionGeneration) return;
          _lastErrorMessage = error.toString();
          _scheduleReconnect(generation);
        },
        onDone: () {
          if (_disposed || generation != _connectionGeneration) return;
          _scheduleReconnect(generation);
        },
        cancelOnError: true,
      );

      _setStatus(RealtimeConnectionStatus.connected);
      if (_desiredTopics.isNotEmpty) {
        _sendSafe(
          SubscribeTopicsMessage(topics: _orderedTopics(_desiredTopics)),
        );
      }
      _startHeartbeat(generation);
    } on ApiException catch (error) {
      if (_disposed || generation != _connectionGeneration) return;
      _lastErrorMessage = error.error.message;
      if (_isTerminalAuthError(error.error.code)) {
        await _handleTerminalAuthFailure(
          code: error.error.code,
          message: error.error.message,
        );
        return;
      }
      _scheduleReconnect(generation);
    } on Exception catch (error) {
      if (_disposed || generation != _connectionGeneration) return;
      _lastErrorMessage = error.toString();
      _scheduleReconnect(generation);
    }
  }

  void _handleServerMessage(int generation, RealtimeServerMessage message) {
    if (_disposed || generation != _connectionGeneration) return;

    switch (message) {
      case PongMessage():
        _heartbeatTimeoutTimer?.cancel();
        _heartbeatTimeoutTimer = null;
      case EventServerMessage(:final event):
        if (!_eventsController.isClosed) {
          _eventsController.add(event);
        }
      case RealtimeErrorMessage(:final error):
        _lastErrorMessage = error.message;
        if (_isTerminalAuthError(error.code)) {
          unawaited(
            _handleTerminalAuthFailure(
              code: error.code,
              message: error.message,
            ),
          );
        }
      case SubscribedMessage():
      case UnsubscribedMessage():
        break;
    }
  }

  void _startHeartbeat(int generation) {
    _heartbeatTimer?.cancel();
    _heartbeatTimeoutTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      if (_disposed ||
          generation != _connectionGeneration ||
          _status != RealtimeConnectionStatus.connected) {
        return;
      }
      _heartbeatTimeoutTimer?.cancel();
      _heartbeatTimeoutTimer = Timer(heartbeatTimeout, () {
        if (_disposed || generation != _connectionGeneration) return;
        _lastErrorMessage = 'Heartbeat timed out.';
        _scheduleReconnect(generation);
      });
      _sendSafe(PingMessage(timestampUtc: DateTime.now().toUtc()));
    });
  }

  void _scheduleReconnect(int generation) {
    if (_disposed ||
        generation != _connectionGeneration ||
        _activeToken == null) {
      return;
    }
    _cancelTimers();
    unawaited(_closeCurrentSocket());

    final delay = computeBackoffDelay(_reconnectAttempt);
    _reconnectAttempt += 1;
    _setStatus(RealtimeConnectionStatus.reconnecting);
    _reconnectTimer = Timer(delay, () {
      unawaited(_attemptConnect(generation));
    });
  }

  Future<void> _handleTerminalAuthFailure({
    required String code,
    required String message,
  }) async {
    _connectionGeneration += 1;
    _activeToken = null;
    _reconnectAttempt = 0;
    _lastErrorMessage = message;
    _cancelTimers();
    _setStatus(RealtimeConnectionStatus.disconnected);
    await _closeCurrentSocket();
    final callback = onTerminalAuthError;
    if (callback != null && !_disposed) {
      await callback(code);
    }
  }

  void _sendSafe(RealtimeClientMessage message) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.send(message);
    } on Exception {
      _scheduleReconnect(_connectionGeneration);
    }
  }

  Future<void> _closeCurrentSocket() async {
    await _socketSubscription?.cancel();
    _socketSubscription = null;

    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close();
      } on Exception {
        // Ignore close errors on already-closed sockets.
      }
    }
  }

  void _cancelTimers() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _heartbeatTimeoutTimer?.cancel();
    _heartbeatTimeoutTimer = null;
  }

  void _setStatus(RealtimeConnectionStatus nextStatus) {
    if (_disposed || _status == nextStatus) return;
    _status = nextStatus;
    notifyListeners();
  }

  List<EventTopic> _orderedTopics(Iterable<EventTopic> topics) {
    final topicSet = topics.toSet();
    return EventTopic.values.where(topicSet.contains).toList(growable: false);
  }

  bool _isTerminalAuthError(String code) {
    return code == ApiErrorCodes.tokenExpired ||
        code == ApiErrorCodes.tokenRevoked ||
        code == ApiErrorCodes.tokenReuseDetected ||
        code == ApiErrorCodes.staffDeactivated ||
        code == ApiErrorCodes.unauthenticated;
  }

  @override
  void dispose() {
    _disposed = true;
    _connectionGeneration += 1;
    _activeToken = null;
    _cancelTimers();
    unawaited(_closeCurrentSocket());
    unawaited(_eventsController.close());
    super.dispose();
  }
}

/// Exposes the shell-wide [RealtimeConnectionController] to descendant
/// navigation shells and feature workspaces.
class RealtimeConnectionScope
    extends InheritedNotifier<RealtimeConnectionController> {
  const RealtimeConnectionScope({
    required RealtimeConnectionController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static RealtimeConnectionController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<RealtimeConnectionScope>()
        ?.notifier;
  }

  static RealtimeConnectionController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(
      controller != null,
      'No RealtimeConnectionScope found in widget tree.',
    );
    return controller!;
  }
}
