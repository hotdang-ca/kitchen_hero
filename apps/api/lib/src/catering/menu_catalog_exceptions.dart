import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for Menu Item and Pack Rule catalog operations,
/// mapped centrally by `apiMiddleware` to [ApiErrorEnvelope] responses.
class MenuCatalogException implements ApiHttpException {
  const MenuCatalogException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory MenuCatalogException.validation(
    String message, {
    Map<String, Object?>? details,
  }) {
    return MenuCatalogException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: message,
      details: details,
    );
  }

  factory MenuCatalogException.invalidPackRule(
    String message, {
    Map<String, Object?>? details,
  }) {
    return MenuCatalogException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.invalidPackRule,
      message: message,
      details: details,
    );
  }

  factory MenuCatalogException.notFound([
    String message = 'Menu Item not found.',
  ]) {
    return MenuCatalogException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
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
  String toString() =>
      'MenuCatalogException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
