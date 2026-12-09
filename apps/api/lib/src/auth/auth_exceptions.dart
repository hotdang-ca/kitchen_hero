import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed authentication and authorization failure mapped to structured
/// [ApiErrorEnvelope] HTTP responses.
class AuthException implements ApiHttpException {
  const AuthException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory AuthException.validation(
    String message, {
    Map<String, Object?>? details,
  }) {
    return AuthException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: message,
      details: details,
    );
  }

  factory AuthException.invalidCredentials() {
    return const AuthException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.invalidCredentials,
      message: 'Invalid email or password.',
    );
  }

  factory AuthException.unauthenticated([
    String message = 'Authentication is required.',
  ]) {
    return AuthException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.unauthenticated,
      message: message,
    );
  }

  factory AuthException.tokenExpired([
    String message = 'Session token has expired.',
  ]) {
    return AuthException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.tokenExpired,
      message: message,
    );
  }

  factory AuthException.tokenRevoked([
    String message = 'Refresh token has been revoked.',
  ]) {
    return AuthException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.tokenRevoked,
      message: message,
    );
  }

  factory AuthException.tokenReuseDetected() {
    return const AuthException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.tokenReuseDetected,
      message: 'Refresh token reuse detected. Session family has been revoked.',
    );
  }

  factory AuthException.staffDeactivated() {
    return const AuthException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.staffDeactivated,
      message: 'This Staff Member account has been deactivated.',
    );
  }

  factory AuthException.forbidden([
    String message = 'You do not have permission to perform this action.',
  ]) {
    return AuthException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.forbidden,
      message: message,
    );
  }

  factory AuthException.individualSessionRequired() {
    return const AuthException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.individualSessionRequired,
      message: 'An individual authenticated session is required for this '
          'endpoint; Station tokens are not permitted.',
    );
  }

  factory AuthException.stationSessionRequired() {
    return const AuthException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.stationSessionRequired,
      message: 'A paired Station device session is required for this endpoint.',
    );
  }

  factory AuthException.actingStaffRequired() {
    return const AuthException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.actingStaffRequired,
      message:
          'An acting Staff Member PIN verification is required for Station '
          'actions.',
    );
  }

  factory AuthException.actingStaffStationMismatch() {
    return const AuthException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.actingStaffStationMismatch,
      message: 'Acting Staff Member token does not match this Station.',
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
  String toString() =>
      'AuthException(statusCode: $statusCode, code: $code, message: $message)';
}
