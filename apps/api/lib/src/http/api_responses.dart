import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/media/media_exceptions.dart';
import 'package:kitchen_hero_api/src/stations/station_exceptions.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:shelf/shelf.dart' show HijackException;

const Map<String, Object> _corsHeaders = <String, Object>{
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
  'access-control-allow-headers':
      'Origin, Content-Type, Authorization, $actingStaffTokenHeader',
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

Response stationErrorResponse(StationException error) {
  return apiErrorResponse(
    statusCode: error.statusCode,
    code: error.code,
    message: error.message,
    details: error.details,
  );
}

Response mediaErrorResponse(MediaException error) {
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
    } on AuthException catch (error) {
      response = authErrorResponse(error);
    } on StationException catch (error) {
      response = stationErrorResponse(error);
    } on MediaException catch (error) {
      response = mediaErrorResponse(error);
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
