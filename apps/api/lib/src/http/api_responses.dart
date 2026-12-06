import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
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

Response authErrorResponse(AuthException error) {
  return apiErrorResponse(
    statusCode: error.statusCode,
    code: error.code,
    message: error.message,
    details: error.details,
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

    Response response;
    try {
      response = await handler(context);
    } on AuthException catch (error) {
      response = authErrorResponse(error);
    } on BistroSettingsNotInitializedException {
      response = apiErrorResponse(
        statusCode: HttpStatus.serviceUnavailable,
        code: ApiErrorCodes.serviceUnavailable,
        message: 'Bistro settings have not been initialized.',
      );
    } on Exception {
      response = apiErrorResponse(
        statusCode: HttpStatus.internalServerError,
        code: ApiErrorCodes.internalError,
        message: 'An unexpected server error occurred.',
      );
    }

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
