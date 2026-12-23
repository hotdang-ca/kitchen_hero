import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for **Trip** and **Trip Stop** operations, mapped
/// centrally by `apiMiddleware` to [ApiErrorEnvelope] responses.
class TripException implements ApiHttpException {
  const TripException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory TripException.validation(
    String message, {
    String code = ApiErrorCodes.validationError,
    Map<String, Object?>? details,
  }) {
    return TripException(
      statusCode: HttpStatus.badRequest,
      code: code,
      message: message,
      details: details,
    );
  }

  factory TripException.forbidden([
    String message = 'You do not have permission to access this Trip.',
  ]) {
    return TripException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.forbidden,
      message: message,
    );
  }

  factory TripException.notFound([String message = 'Trip not found.']) {
    return TripException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
      message: message,
    );
  }

  factory TripException.conflict(
    String message, {
    String code = ApiErrorCodes.conflict,
    Map<String, Object?>? details,
  }) {
    return TripException(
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
  String toString() => 'TripException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
