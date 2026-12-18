import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for Catering Order and Pack List operations, mapped
/// centrally by `apiMiddleware` to [ApiErrorEnvelope] responses.
class CateringOrderException implements ApiHttpException {
  const CateringOrderException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory CateringOrderException.validation(
    String message, {
    String code = ApiErrorCodes.validationError,
    Map<String, Object?>? details,
  }) {
    return CateringOrderException(
      statusCode: HttpStatus.badRequest,
      code: code,
      message: message,
      details: details,
    );
  }

  factory CateringOrderException.menuItemInactive(String menuItemName) {
    return CateringOrderException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.menuItemInactive,
      message: 'Menu Item "$menuItemName" is inactive and cannot be added to '
          'a new Catering Order.',
    );
  }

  factory CateringOrderException.invalidMediaType(String message) {
    return CateringOrderException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.invalidMediaType,
      message: message,
    );
  }

  factory CateringOrderException.orderAlreadyCancelled() {
    return const CateringOrderException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.orderAlreadyCancelled,
      message: 'Catering Order is already cancelled.',
    );
  }

  factory CateringOrderException.orderNotEditable(String message) {
    return CateringOrderException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.orderNotEditable,
      message: message,
    );
  }

  factory CateringOrderException.orderReopenConfirmationRequired() {
    return const CateringOrderException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.orderReopenConfirmationRequired,
      message: 'This Catering Order is already packed. Explicit confirmation '
          '(confirmReopenPacked: true) is required to reopen it to in_prep '
          'and apply edits.',
    );
  }

  factory CateringOrderException.conflict(String message) {
    return CateringOrderException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.conflict,
      message: message,
    );
  }

  factory CateringOrderException.forbidden([
    String message = 'You do not have permission to access Catering Orders.',
  ]) {
    return CateringOrderException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.forbidden,
      message: message,
    );
  }

  factory CateringOrderException.notFound([
    String message = 'Catering Order not found.',
  ]) {
    return CateringOrderException(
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
      'CateringOrderException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
