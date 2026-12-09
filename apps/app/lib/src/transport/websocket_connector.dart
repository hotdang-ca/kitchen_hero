import 'package:kitchen_hero_app/src/transport/websocket_connector_web.dart'
    if (dart.library.io) 'package:kitchen_hero_app/src/transport/websocket_connector_io.dart'
    as impl;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens a platform-appropriate [WebSocketChannel] for [wsUri] authenticated
/// with [token].
///
/// Uses an `Authorization: Bearer <token>` header on IO platforms (mobile,
/// desktop, and tests) and falls back to the `?token=<token>` query parameter
/// on Web where browser WebSocket APIs cannot set custom handshake headers.
Future<WebSocketChannel> openAuthenticatedWebSocket({
  required Uri wsUri,
  required String token,
}) {
  return impl.openAuthenticatedWebSocket(wsUri: wsUri, token: token);
}
