import 'dart:typed_data';

import 'package:meta/meta.dart';

/// Canonical media upload endpoint path on the Kitchen Hero API.
const String mediaUploadPath = '/api/v1/media';

/// Returns the canonical API path for fetching metadata of [mediaId].
String mediaMetadataPath(String mediaId) =>
    '$mediaUploadPath/${Uri.encodeComponent(mediaId)}';

/// Returns the canonical authorized download/stream API path for [mediaId].
String mediaContentPath(String mediaId) =>
    '${mediaMetadataPath(mediaId)}/content';

/// Default maximum permitted media upload payload size in bytes (10 MiB).
const int defaultMediaMaxBytes = 10 * 1024 * 1024;

/// Structured error `details` keys for media upload validation failures.
const String mediaMaxBytesDetailKey = 'maxBytes';
const String mediaReceivedBytesDetailKey = 'receivedBytes';
const String mediaAllowedContentTypesDetailKey = 'allowedContentTypes';
const String mediaReceivedContentTypeDetailKey = 'receivedContentType';

/// Allowed MIME types for Kitchen Hero media uploads (photos and invoice PDFs).
enum MediaContentType {
  jpeg(
    wireValue: 'image/jpeg',
    fileExtension: 'jpg',
    displayName: 'JPEG Image',
    isImage: true,
  ),
  png(
    wireValue: 'image/png',
    fileExtension: 'png',
    displayName: 'PNG Image',
    isImage: true,
  ),
  webp(
    wireValue: 'image/webp',
    fileExtension: 'webp',
    displayName: 'WebP Image',
    isImage: true,
  ),
  pdf(
    wireValue: 'application/pdf',
    fileExtension: 'pdf',
    displayName: 'PDF Document',
    isImage: false,
  );

  const MediaContentType({
    required this.wireValue,
    required this.fileExtension,
    required this.displayName,
    required this.isImage,
  });

  final String wireValue;
  final String fileExtension;
  final String displayName;
  final bool isImage;

  static MediaContentType? tryFromWireValue(String? value) {
    if (value == null) return null;
    final mediaType = value.split(';').first.trim().toLowerCase();
    for (final candidate in MediaContentType.values) {
      if (candidate.wireValue == mediaType) {
        return candidate;
      }
    }
    return null;
  }

  static MediaContentType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unsupported MediaContentType wire value: $value');
    }
    return parsed;
  }
}

/// Optional client-side image compression hook invoked before uploading image
/// payloads (JPEG, PNG, WebP). Non-image uploads (such as PDFs) bypass it.
typedef MediaImageCompressor = Future<MediaUploadRequest> Function(
  MediaUploadRequest input,
);

/// Binary payload and MIME type submitted to the authorized media upload
/// endpoint.
@immutable
class MediaUploadRequest {
  const MediaUploadRequest({
    required this.bytes,
    required this.contentType,
  });

  final Uint8List bytes;
  final MediaContentType contentType;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaUploadRequest &&
        other.contentType == contentType &&
        _bytesEqual(other.bytes, bytes);
  }

  @override
  int get hashCode => Object.hash(contentType, Object.hashAll(bytes));
}

/// Persisted metadata and authorized download URL for an uploaded media object.
@immutable
class MediaObjectSummary {
  const MediaObjectSummary({
    required this.id,
    required this.storageKey,
    required this.contentType,
    required this.byteSize,
    required this.staffMemberId,
    required this.createdAtUtc,
    required this.downloadUrl,
    this.stationId,
  });

  factory MediaObjectSummary.fromJson(Map<String, Object?> json) {
    return MediaObjectSummary(
      id: json['id']! as String,
      storageKey: json['storageKey']! as String,
      contentType: MediaContentType.fromWireValue(
        json['contentType']! as String,
      ),
      byteSize: json['byteSize']! as int,
      staffMemberId: json['staffMemberId']! as String,
      stationId: json['stationId'] as String?,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      downloadUrl: json['downloadUrl']! as String,
    );
  }

  final String id;
  final String storageKey;
  final MediaContentType contentType;
  final int byteSize;
  final String staffMemberId;
  final String? stationId;
  final DateTime createdAtUtc;
  final String downloadUrl;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'storageKey': storageKey,
      'contentType': contentType.wireValue,
      'byteSize': byteSize,
      'staffMemberId': staffMemberId,
      if (stationId != null) 'stationId': stationId,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'downloadUrl': downloadUrl,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MediaObjectSummary &&
        other.id == id &&
        other.storageKey == storageKey &&
        other.contentType == contentType &&
        other.byteSize == byteSize &&
        other.staffMemberId == staffMemberId &&
        other.stationId == stationId &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.downloadUrl == downloadUrl;
  }

  @override
  int get hashCode => Object.hash(
        id,
        storageKey,
        contentType,
        byteSize,
        staffMemberId,
        stationId,
        createdAtUtc.toUtc(),
        downloadUrl,
      );
}

/// Authorized media bytes retrieved from the Kitchen Hero API.
@immutable
class DownloadedMedia {
  const DownloadedMedia({
    required this.mediaId,
    required this.contentType,
    required this.bytes,
  });

  final String mediaId;
  final MediaContentType contentType;
  final Uint8List bytes;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DownloadedMedia &&
        other.mediaId == mediaId &&
        other.contentType == contentType &&
        _bytesEqual(other.bytes, bytes);
  }

  @override
  int get hashCode => Object.hash(mediaId, contentType, Object.hashAll(bytes));
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
