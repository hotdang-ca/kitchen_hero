import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for Staff Member administration operations, mapped to
/// structured [ApiErrorEnvelope] HTTP responses by `apiMiddleware`.
class StaffException implements ApiHttpException {
  const StaffException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory StaffException.validation(
    String message, {
    Map<String, Object?>? details,
  }) {
    return StaffException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: message,
      details: details,
    );
  }

  factory StaffException.notFound([
    String message = 'Staff Member not found.',
  ]) {
    return StaffException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
      message: message,
    );
  }

  factory StaffException.emailAlreadyInUse([
    String message = 'A Staff Member with this email address already exists.',
  ]) {
    return StaffException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.emailAlreadyInUse,
      message: message,
    );
  }

  factory StaffException.cannotDeactivateSelf([
    String message = 'You cannot deactivate your own Staff Member account.',
  ]) {
    return StaffException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.cannotDeactivateSelf,
      message: message,
    );
  }

  factory StaffException.lastAdminRequired([
    String message = 'At least one active Admin Staff Member is required.',
  ]) {
    return StaffException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.lastAdminRequired,
      message: message,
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
  String toString() => 'StaffException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
