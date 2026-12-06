import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

const Map<String, Object> _corsHeaders = <String, Object>{
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
  'access-control-allow-headers': 'Origin, Content-Type, Authorization',
};

Response apiErrorResponse({
  required int statusCode,
  required String code,
  required String message,
  Map<String, Object?>? details,
}) {
  final envelope = ApiErrorEnvelope(
    error: ApiError(
      code: code,
      message: message,
      details: details,
    ),
  );
  return Response.json(
    statusCode: statusCode,
    body: envelope.toJson(),
  );
}

Response? rejectUnlessMethod(RequestContext context, HttpMethod allowed) {
  if (context.request.method == allowed) {
    return null;
  }
  return apiErrorResponse(
    statusCode: HttpStatus.methodNotAllowed,
    code: ApiErrorCodes.methodNotAllowed,
    message: 'Method ${context.request.method.value} is not allowed.',
  );
}

Handler apiMiddleware(Handler handler) {
  return (RequestContext context) async {
    if (context.request.method == HttpMethod.options) {
      return Response(statusCode: HttpStatus.noContent, headers: _corsHeaders);
    }

    var response = await handler(context);
    final contentType = response.headers['content-type']?.toString() ?? '';
    if (response.statusCode == HttpStatus.notFound &&
        !contentType.contains('application/json')) {
      final path = '/${context.request.uri.pathSegments.join('/')}';
      response = apiErrorResponse(
        statusCode: HttpStatus.notFound,
        code: ApiErrorCodes.notFound,
        message: 'Route $path not found.',
      );
    }

    return response.copyWith(
      headers: <String, Object>{
        ...response.headers,
        ..._corsHeaders,
      },
    );
  };
}
