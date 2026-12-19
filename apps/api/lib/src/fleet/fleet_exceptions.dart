import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for **Vehicle** and **Condition Report** operations,
/// mapped centrally by `apiMiddleware` to [ApiErrorEnvelope] responses.
class FleetException implements ApiHttpException {
  const FleetException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory FleetException.validation(
    String message, {
    String code = ApiErrorCodes.validationError,
    Map<String, Object?>? details,
  }) {
    return FleetException(
      statusCode: HttpStatus.badRequest,
      code: code,
      message: message,
      details: details,
    );
  }

  factory FleetException.notFound([String message = 'Vehicle not found.']) {
    return FleetException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
      message: message,
    );
  }

  factory FleetException.conflict(
    String message, {
    String code = ApiErrorCodes.conflict,
    Map<String, Object?>? details,
  }) {
    return FleetException(
      statusCode: HttpStatus.conflict,
      code: code,
      message: message,
      details: details,
    );
  }

  @override
  final int statusCode;
  @override
  final String code;
  @override
  final String message;
  @override
  final Map<String, Object?>? details;

  @override
  String toString() => 'FleetException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
