import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:shelf/shelf.dart' show HijackException;

const Map<String, Object> _corsHeaders = <String, Object>{
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
  'access-control-allow-headers':
      'Origin, Content-Type, Authorization, $actingStaffTokenHeader, '
          '$idempotencyKeyHeader',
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

Response apiHttpExceptionResponse(ApiHttpException error) {
  return apiErrorResponse(
    statusCode: error.statusCode,
    code: error.code,
    message: error.message,
    details: error.details,
  );
}

Future<({Map<String, Object?>? json, Response? error})> readJsonObjectBody(
  RequestContext context,
) async {
  final raw = await context.request.body();
  if (raw.trim().isEmpty) {
    return (
      json: null,
      error: apiErrorResponse(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.badRequest,
        message: 'Request body must be a JSON object.',
      ),
    );
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return (
        json: null,
        error: apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.badRequest,
          message: 'Request body must be a JSON object.',
        ),
      );
    }
    return (json: Map<String, Object?>.from(decoded), error: null);
  } on FormatException {
    return (
      json: null,
      error: apiErrorResponse(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.badRequest,
        message: 'Request body contains invalid JSON.',
      ),
    );
  }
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

/// Callback invoked by [apiMiddleware] when an unexpected [Exception] is
/// converted into a `500 internal_error` response (e.g., for server or Seam 1
/// test diagnostic logging while keeping HTTP error payloads sanitized).
typedef UnexpectedErrorLogger = void Function(
  RequestContext context,
  Object error,
  StackTrace stackTrace,
);

Handler apiMiddleware(Handler handler) {
  return (RequestContext context) async {
    if (context.request.method == HttpMethod.options) {
      return Response(statusCode: HttpStatus.noContent, headers: _corsHeaders);
    }

    Response response;
    try {
      response = await handler(context);
    } on HijackException {
      // Allow Shelf/Dart Frog WebSocket upgrades to hijack the socket cleanly.
      rethrow;
    } on ApiHttpException catch (error) {
      response = apiHttpExceptionResponse(error);
    } on BistroSettingsNotInitializedException {
      response = apiErrorResponse(
        statusCode: HttpStatus.serviceUnavailable,
        code: ApiErrorCodes.serviceUnavailable,
        message: 'Bistro settings have not been initialized.',
      );
    } on Exception catch (error, stackTrace) {
      _tryLogUnexpectedError(context, error, stackTrace);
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

void _tryLogUnexpectedError(
  RequestContext context,
  Object error,
  StackTrace stackTrace,
) {
  try {
    final logger = context.read<UnexpectedErrorLogger>();
    logger(context, error, stackTrace);
  } on Object {
    // No logger registered in this RequestContext; ignore.
  }
}
