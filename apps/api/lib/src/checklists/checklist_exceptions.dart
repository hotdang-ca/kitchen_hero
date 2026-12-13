import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Typed domain failure for Checklist Template and Checklist Run operations,
/// mapped to structured [ApiErrorEnvelope] HTTP responses.
class ChecklistException implements ApiHttpException {
  const ChecklistException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory ChecklistException.validation(
    String message, {
    Map<String, Object?>? details,
  }) {
    return ChecklistException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: message,
      details: details,
    );
  }

  factory ChecklistException.notFound([
    String message = 'Checklist Template not found.',
  ]) {
    return ChecklistException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
      message: message,
    );
  }

  factory ChecklistException.forbidden([
    String message = 'You do not have permission to access this Checklist '
        'Template.',
  ]) {
    return ChecklistException(
      statusCode: HttpStatus.forbidden,
      code: ApiErrorCodes.forbidden,
      message: message,
    );
  }

  factory ChecklistException.conflict(String message) {
    return ChecklistException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.conflict,
      message: message,
    );
  }

  factory ChecklistException.templateInactive([
    String message =
        'Cannot start a Checklist Run from an inactive Checklist Template.',
  ]) {
    return ChecklistException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.templateInactive,
      message: message,
    );
  }

  factory ChecklistException.runLocked([
    String message =
        'Completed Checklist Runs from prior business days are locked '
            'read-only.',
  ]) {
    return ChecklistException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.checklistRunLocked,
      message: message,
    );
  }

  factory ChecklistException.photoRequired([
    String message =
        'At least one photo is required before completing this item.',
  ]) {
    return ChecklistException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.photoRequired,
      message: message,
    );
  }

  factory ChecklistException.photoLimitExceeded([
    String message =
        'Cannot attach more than $maxChecklistRunItemPhotos photos to a '
            'single Checklist Run item.',
  ]) {
    return ChecklistException(
      statusCode: HttpStatus.conflict,
      code: ApiErrorCodes.photoLimitExceeded,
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
      'ChecklistException(statusCode: $statusCode, code: $code, '
      'message: $message)';
}
