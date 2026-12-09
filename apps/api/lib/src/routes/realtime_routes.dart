import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Handles authenticated WebSocket upgrade requests for `/ws/v1/events`.
///
/// Accepts either an individual JWT access token or an active Station device
/// token via the `Authorization: Bearer <token>` header or the `?token=<token>`
/// query parameter (used by browser WebSocket clients that cannot set custom
/// handshake headers). Rejects missing, expired, deactivated, or revoked
/// credentials before upgrading the socket.
Future<Response> handleRealtimeEvents(RequestContext context) async {
  final methodError = rejectUnlessMethod(context, HttpMethod.get);
  if (methodError != null) return methodError;

  final token = _extractRealtimeToken(context);
  if (token == null) {
    return apiHttpExceptionResponse(AuthException.unauthenticated());
  }

  final dependencies = context.read<ApiDependencies>();
  final principal =
      await dependencies.authService.authenticateBearerToken(token);

  final upgradeHandler = fromShelfHandler(
    webSocketHandler((WebSocketChannel channel, String? protocol) {
      dependencies.eventHub.attachConnection(
        channel: channel,
        principal: principal,
        rawToken: token,
        revalidateSession: (rawToken) async {
          await dependencies.authService.authenticateBearerToken(rawToken);
        },
      );
    }),
  );

  return upgradeHandler(context);
}

String? _extractRealtimeToken(RequestContext context) {
  final authHeader = context.request.headers['authorization'];
  if (authHeader != null) {
    final trimmed = authHeader.trim();
    if (trimmed.length > 7 &&
        trimmed.substring(0, 7).toLowerCase() == 'bearer ') {
      final token = trimmed.substring(7).trim();
      if (token.isNotEmpty) {
        return token;
      }
    }
  }

  final queryToken =
      context.request.uri.queryParameters[realtimeAuthTokenQueryParam]?.trim();
  if (queryToken != null && queryToken.isNotEmpty) {
    return queryToken;
  }

  return null;
}
