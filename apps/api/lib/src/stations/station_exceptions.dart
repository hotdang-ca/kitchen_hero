import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for Station provisioning and device pairing operations,
/// mapped to structured [ApiErrorEnvelope] HTTP responses.
class StationException implements ApiHttpException {
  const StationException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory StationException.validation(
    String message, {
    Map<String, Object?>? details,
  }) {
    return StationException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: message,
      details: details,
    );
  }

  factory StationException.notFound([
    String message = 'Station not found.',
  ]) {
    return StationException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
      message: message,
    );
  }

  factory StationException.invalidPairingCode([
    String message = 'Invalid or already used pairing code.',
  ]) {
    return StationException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.invalidPairingCode,
      message: message,
    );
  }

  factory StationException.pairingCodeExpired([
    String message =
        'This pairing code has expired. Ask an Admin to generate a new code.',
  ]) {
    return StationException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.pairingCodeExpired,
      message: message,
    );
  }

  factory StationException.invalidPin([
    String message = 'Incorrect PIN. Please try again.',
  ]) {
    return StationException(
      statusCode: HttpStatus.unauthorized,
      code: ApiErrorCodes.invalidPin,
      message: message,
    );
  }

  factory StationException.pinRateLimited({
    required int retryAfterSeconds,
  }) {
    return StationException(
      statusCode: HttpStatus.tooManyRequests,
      code: ApiErrorCodes.pinRateLimited,
      message: 'Too many failed PIN attempts at this Station. '
          'Please wait ${retryAfterSeconds}s and try again.',
      details: <String, Object?>{
        retryAfterSecondsDetailKey: retryAfterSeconds,
      },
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
  String toString() => 'StationException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
