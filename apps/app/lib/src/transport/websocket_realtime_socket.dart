import 'dart:async';
import 'dart:convert';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Production [KitchenHeroRealtimeSocket] backed by a [WebSocketChannel].
class WebSocketRealtimeSocket implements KitchenHeroRealtimeSocket {
  WebSocketRealtimeSocket(this._channel) {
    _channelSubscription = _channel.stream.listen(
      _handleRawFrame,
      onError: (Object error, StackTrace stackTrace) {
        if (!_messagesController.isClosed) {
          _messagesController.addError(error, stackTrace);
        }
      },
      onDone: () {
        if (!_messagesController.isClosed) {
          unawaited(_messagesController.close());
        }
      },
      cancelOnError: true,
    );
  }

  final WebSocketChannel _channel;
  final StreamController<RealtimeServerMessage> _messagesController =
      StreamController<RealtimeServerMessage>.broadcast();
  StreamSubscription<Object?>? _channelSubscription;

  @override
  Stream<RealtimeServerMessage> get messages => _messagesController.stream;

  @override
  void send(RealtimeClientMessage message) {
    _channel.sink.add(jsonEncode(message.toJson()));
  }

  @override
  Future<void> close() async {
    await _channelSubscription?.cancel();
    _channelSubscription = null;
    try {
      await _channel.sink.close();
    } on Exception {
      // Ignore errors when closing an already-closed WebSocket sink.
    }
    if (!_messagesController.isClosed) {
      await _messagesController.close();
    }
  }

  void _handleRawFrame(Object? rawFrame) {
    if (_messagesController.isClosed || rawFrame is! String) return;
    try {
      final decoded = jsonDecode(rawFrame);
      if (decoded is! Map) return;
      final message = RealtimeServerMessage.fromJson(
        Map<String, Object?>.from(decoded),
      );
      _messagesController.add(message);
    } on FormatException {
      // Ignore malformed frames rather than crashing the live socket stream.
    }
  }
}
