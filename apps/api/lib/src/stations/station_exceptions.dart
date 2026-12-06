import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for Station provisioning and device pairing operations,
/// mapped to structured [ApiErrorEnvelope] HTTP responses.
class StationException implements Exception {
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

  final int statusCode;
  final String code;
  final String message;
  final Map<String, Object?>? details;

  @override
  String toString() => 'StationException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
