import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/routes/health_routes.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';

const Map<String, Object> _corsHeaders = <String, Object>{
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
  'access-control-allow-headers': 'Origin, Content-Type, Authorization',
};

Handler apiMiddleware(Handler handler) {
  return (RequestContext context) async {
    if (context.request.method == HttpMethod.options) {
      return Response(statusCode: HttpStatus.noContent, headers: _corsHeaders);
    }

    final response = await handler(context);
    return response.copyWith(
      headers: <String, Object>{
        ...response.headers,
        ..._corsHeaders,
      },
    );
  };
}

Handler createApiHandler(ApiDependencies dependencies) {
  Future<Response> router(RequestContext context) async {
    final normalizedPath = '/${context.request.uri.pathSegments.join('/')}';
    return switch (normalizedPath) {
      '/api/v1/health/live' => handleLiveness(context),
      '/api/v1/health/ready' => handleReadiness(context),
      _ => apiErrorResponse(
          statusCode: HttpStatus.notFound,
          code: 'not_found',
          message: 'Route $normalizedPath not found.',
        ),
    };
  }

  return const Pipeline()
      .addMiddleware(provider<ApiDependencies>((_) => dependencies))
      .addMiddleware(apiMiddleware)
      .addHandler(router);
}
