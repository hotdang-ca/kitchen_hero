import 'dart:typed_data';

import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/media/media_exceptions.dart';
import 'package:kitchen_hero_api/src/storage/object_storage_client.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages authorized media uploads to S3-compatible object storage with
/// PostgreSQL attribution tracking and authorized streaming media retrieval.
class MediaService {
  MediaService({
    required Pool<void> pool,
    required ObjectStorageClient objectStorage,
    required OpaqueTokenGenerator tokenGenerator,
    required this.maxUploadBytes,
    Clock? clock,
  })  : _pool = pool,
        _objectStorage = objectStorage,
        _tokenGenerator = tokenGenerator,
        _clock = clock ?? systemClock;

  static const String _mediaColumns = '''
    id,
    storage_key,
    content_type,
    byte_size,
    staff_member_id,
    station_id,
    created_at
  ''';

  final Pool<void> _pool;
  final ObjectStorageClient _objectStorage;
  final OpaqueTokenGenerator _tokenGenerator;
  final int maxUploadBytes;
  final Clock _clock;

  /// Validates and parses the incoming HTTP `Content-Type` header against the
  /// canonical allowlist (`image/jpeg`, `image/png`, `image/webp`,
  /// `application/pdf`).
  MediaContentType validateContentType(String? rawContentType) {
    final parsed = MediaContentType.tryFromWireValue(rawContentType);
    if (parsed == null) {
      throw MediaException.unsupportedMediaType(rawContentType);
    }
    return parsed;
  }

  /// Validates MIME type and optional declared length before reading a bounded
  /// byte stream, then validates file magic bytes, stores the payload in
  /// object storage, and persists attribution metadata in PostgreSQL.
  Future<MediaObjectSummary> uploadMediaStream({
    required ActingStaffAttribution attribution,
    required String? rawContentType,
    required Stream<List<int>> byteStream,
    int? declaredContentLength,
  }) async {
    validateContentType(rawContentType);
    if (declaredContentLength != null &&
        declaredContentLength > maxUploadBytes) {
      throw MediaException.payloadTooLarge(
        maxBytes: maxUploadBytes,
        receivedBytes: declaredContentLength,
      );
    }

    final builder = BytesBuilder(copy: false);
    var totalBytes = 0;
    await for (final chunk in byteStream) {
      totalBytes += chunk.length;
      if (totalBytes > maxUploadBytes) {
        throw MediaException.payloadTooLarge(
          maxBytes: maxUploadBytes,
          receivedBytes: totalBytes,
        );
      }
      builder.add(chunk);
    }

    return uploadMedia(
      attribution: attribution,
      rawContentType: rawContentType,
      bytes: builder.takeBytes(),
    );
  }

  /// Validates MIME type, magic bytes, and payload size, stores bytes in object
  /// storage, and records attribution metadata in PostgreSQL. Cleans up object
  /// storage if database persistence fails so no orphan objects remain.
  Future<MediaObjectSummary> uploadMedia({
    required ActingStaffAttribution attribution,
    required String? rawContentType,
    required Uint8List bytes,
  }) async {
    final contentType = validateContentType(rawContentType);
    if (bytes.isEmpty) {
      throw MediaException.emptyPayload();
    }
    if (bytes.length > maxUploadBytes) {
      throw MediaException.payloadTooLarge(
        maxBytes: maxUploadBytes,
        receivedBytes: bytes.length,
      );
    }
    if (!_matchesMagicBytes(contentType, bytes)) {
      throw MediaException.contentMismatch(contentType);
    }

    final nowUtc = _clock().toUtc();
    final storageKey = _buildStorageKey(nowUtc, contentType);

    try {
      await _objectStorage.putObject(
        key: storageKey,
        bytes: bytes,
        contentType: contentType.wireValue,
      );
    } on ObjectStorageException catch (error) {
      throw MediaException.storageUnavailable(
        'Failed to store media object: ${error.message}',
      );
    }

    try {
      final rows = await _pool.execute(
        Sql.named('''
          INSERT INTO media_objects (
            storage_key,
            content_type,
            byte_size,
            staff_member_id,
            station_id,
            created_at
          )
          VALUES (
            @storageKey,
            @contentType,
            @byteSize,
            @staffMemberId,
            @stationId,
            @createdAt
          )
          RETURNING $_mediaColumns
        '''),
        parameters: <String, Object?>{
          'storageKey': storageKey,
          'contentType': contentType.wireValue,
          'byteSize': bytes.length,
          'staffMemberId': attribution.actingStaffMemberId,
          'stationId': attribution.stationId,
          'createdAt': nowUtc,
        },
      );
      return _mapSummary(rows.first);
    } on Object {
      // Best-effort cleanup so failed metadata persistence never leaves an
      // orphan object in S3/MinIO.
      try {
        await _objectStorage.deleteObject(key: storageKey);
      } on ObjectStorageException {
        // Preserve original persistence failure.
      }
      rethrow;
    }
  }

  /// Fetches persisted metadata for [mediaId].
  Future<MediaObjectSummary> getMetadata(String mediaId) async {
    final normalizedId = _requireMediaUuid(mediaId);
    final rows = await _pool.execute(
      Sql.named('''
        SELECT $_mediaColumns
        FROM media_objects
        WHERE id = @id
      '''),
      parameters: <String, Object?>{'id': normalizedId},
    );
    if (rows.isEmpty) {
      throw MediaException.notFound();
    }
    return _mapSummary(rows.first);
  }

  /// Opens a streaming authorized download for [mediaId] from object storage.
  Future<({MediaObjectSummary metadata, Stream<List<int>> byteStream})>
      openMediaStream(String mediaId) async {
    final metadata = await getMetadata(mediaId);
    try {
      final stored =
          await _objectStorage.openObjectStream(key: metadata.storageKey);
      return (metadata: metadata, byteStream: stored.byteStream);
    } on ObjectStorageNotFoundException {
      throw MediaException.notFound();
    } on ObjectStorageException catch (error) {
      throw MediaException.storageUnavailable(
        'Failed to retrieve media object: ${error.message}',
      );
    }
  }

  bool _matchesMagicBytes(MediaContentType contentType, Uint8List bytes) {
    return switch (contentType) {
      MediaContentType.jpeg => bytes.length >= 3 &&
          bytes[0] == 0xFF &&
          bytes[1] == 0xD8 &&
          bytes[2] == 0xFF,
      MediaContentType.png => bytes.length >= 8 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47 &&
          bytes[4] == 0x0D &&
          bytes[5] == 0x0A &&
          bytes[6] == 0x1A &&
          bytes[7] == 0x0A,
      MediaContentType.webp => bytes.length >= 12 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50,
      MediaContentType.pdf => bytes.length >= 5 &&
          bytes[0] == 0x25 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x44 &&
          bytes[3] == 0x46 &&
          bytes[4] == 0x2D,
    };
  }

  String _buildStorageKey(DateTime nowUtc, MediaContentType contentType) {
    final y = nowUtc.year.toString().padLeft(4, '0');
    final m = nowUtc.month.toString().padLeft(2, '0');
    final d = nowUtc.day.toString().padLeft(2, '0');
    final objectId = _tokenGenerator.generateUuidV4();
    return 'media/$y/$m/$d/$objectId.${contentType.fileExtension}';
  }

  String _requireMediaUuid(String rawId) {
    final trimmed = rawId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw MediaException.notFound();
    }
    return trimmed;
  }

  MediaObjectSummary _mapSummary(ResultRow row) {
    final id = row[0]! as String;
    return MediaObjectSummary(
      id: id,
      storageKey: row[1]! as String,
      contentType: MediaContentType.fromWireValue(row[2]! as String),
      byteSize: row[3]! as int,
      staffMemberId: row[4]! as String,
      stationId: row[5] as String?,
      createdAtUtc: (row[6]! as DateTime).toUtc(),
      downloadUrl: mediaContentPath(id),
    );
  }
}
