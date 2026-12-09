import 'dart:io';

import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

class MediaException implements ApiHttpException {
  const MediaException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory MediaException.unsupportedMediaType(String? receivedContentType) {
    final allowed = MediaContentType.values
        .map((type) => type.wireValue)
        .toList(growable: false);
    final receivedLabel =
        (receivedContentType == null || receivedContentType.trim().isEmpty)
            ? 'missing'
            : receivedContentType.trim();
    return MediaException(
      statusCode: HttpStatus.unsupportedMediaType,
      code: ApiErrorCodes.unsupportedMediaType,
      message: 'Unsupported media Content-Type ($receivedLabel). '
          'Allowed types: ${allowed.join(', ')}.',
      details: <String, Object?>{
        mediaAllowedContentTypesDetailKey: allowed,
        if (receivedContentType != null &&
            receivedContentType.trim().isNotEmpty)
          mediaReceivedContentTypeDetailKey: receivedContentType.trim(),
      },
    );
  }

  factory MediaException.contentMismatch(MediaContentType declaredType) {
    final allowed = MediaContentType.values
        .map((type) => type.wireValue)
        .toList(growable: false);
    return MediaException(
      statusCode: HttpStatus.unsupportedMediaType,
      code: ApiErrorCodes.unsupportedMediaType,
      message: 'Uploaded bytes do not match declared Content-Type '
          '(${declaredType.wireValue}).',
      details: <String, Object?>{
        mediaAllowedContentTypesDetailKey: allowed,
        mediaReceivedContentTypeDetailKey: declaredType.wireValue,
      },
    );
  }

  factory MediaException.payloadTooLarge({
    required int maxBytes,
    int? receivedBytes,
  }) {
    return MediaException(
      statusCode: HttpStatus.requestEntityTooLarge,
      code: ApiErrorCodes.payloadTooLarge,
      message: 'Media upload exceeds maximum allowed size of $maxBytes bytes.',
      details: <String, Object?>{
        mediaMaxBytesDetailKey: maxBytes,
        if (receivedBytes != null) mediaReceivedBytesDetailKey: receivedBytes,
      },
    );
  }

  factory MediaException.emptyPayload() {
    return const MediaException(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: 'Media upload payload cannot be empty.',
    );
  }

  factory MediaException.notFound() {
    return const MediaException(
      statusCode: HttpStatus.notFound,
      code: ApiErrorCodes.notFound,
      message: 'Media object not found.',
    );
  }

  factory MediaException.storageUnavailable(String message) {
    return MediaException(
      statusCode: HttpStatus.serviceUnavailable,
      code: ApiErrorCodes.serviceUnavailable,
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
  String toString() => 'MediaException($statusCode, $code): $message';
}
