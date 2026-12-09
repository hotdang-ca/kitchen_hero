import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

Future<WebSocketChannel> openAuthenticatedWebSocket({
  required Uri wsUri,
  required String token,
}) async {
  final authenticatedUri = wsUri.replace(
    queryParameters: <String, String>{
      ...wsUri.queryParameters,
      realtimeAuthTokenQueryParam: token,
    },
  );
  final channel = WebSocketChannel.connect(authenticatedUri);
  await channel.ready;
  return channel;
}
