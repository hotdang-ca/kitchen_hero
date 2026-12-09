import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

Future<WebSocketChannel> openAuthenticatedWebSocket({
  required Uri wsUri,
  required String token,
}) async {
  final channel = IOWebSocketChannel.connect(
    wsUri,
    headers: <String, Object>{
      'authorization': 'Bearer $token',
    },
  );
  await channel.ready;
  return channel;
}
