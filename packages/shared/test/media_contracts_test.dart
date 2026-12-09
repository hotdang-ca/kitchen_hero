import 'dart:typed_data';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Media contracts', () {
    test('MediaContentType maps allowed image and PDF MIME types cleanly', () {
      expect(
        MediaContentType.fromWireValue('image/jpeg'),
        MediaContentType.jpeg,
      );
      expect(
        MediaContentType.fromWireValue('IMAGE/PNG; charset=binary'),
        MediaContentType.png,
      );
      expect(
        MediaContentType.fromWireValue('image/webp'),
        MediaContentType.webp,
      );
      expect(
        MediaContentType.fromWireValue('application/pdf'),
        MediaContentType.pdf,
      );

      expect(MediaContentType.jpeg.isImage, isTrue);
      expect(MediaContentType.png.isImage, isTrue);
      expect(MediaContentType.webp.isImage, isTrue);
      expect(MediaContentType.pdf.isImage, isFalse);

      expect(MediaContentType.jpeg.fileExtension, 'jpg');
      expect(MediaContentType.png.fileExtension, 'png');
      expect(MediaContentType.webp.fileExtension, 'webp');
      expect(MediaContentType.pdf.fileExtension, 'pdf');

      expect(MediaContentType.tryFromWireValue('text/plain'), isNull);
      expect(MediaContentType.tryFromWireValue('image/svg+xml'), isNull);
      expect(MediaContentType.tryFromWireValue(''), isNull);
      expect(
        () => MediaContentType.fromWireValue('application/octet-stream'),
        throwsFormatException,
      );
    });

    test('media paths and defaults use canonical API routes', () {
      expect(mediaUploadPath, '/api/v1/media');
      expect(
        mediaMetadataPath('11111111-1111-4111-8111-111111111111'),
        '/api/v1/media/11111111-1111-4111-8111-111111111111',
      );
      expect(
        mediaContentPath('11111111-1111-4111-8111-111111111111'),
        '/api/v1/media/11111111-1111-4111-8111-111111111111/content',
      );
      expect(defaultMediaMaxBytes, 10 * 1024 * 1024);
      expect(ApiErrorCodes.unsupportedMediaType, 'unsupported_media_type');
      expect(ApiErrorCodes.payloadTooLarge, 'payload_too_large');
    });

    test(
        'MediaObjectSummary round-trips JSON for both individual and '
        'Station-attributed uploads with UTC timestamps', () {
      final createdAt = DateTime.utc(2026, 12, 9, 19, 30);
      final individualSummary = MediaObjectSummary(
        id: '11111111-1111-4111-8111-111111111111',
        storageKey: 'media/2026/12/09/sample.png',
        contentType: MediaContentType.png,
        byteSize: 2048,
        staffMemberId: '22222222-2222-4222-8222-222222222222',
        createdAtUtc: createdAt,
        downloadUrl:
            '/api/v1/media/11111111-1111-4111-8111-111111111111/content',
      );

      final individualJson = individualSummary.toJson();
      expect(individualJson.containsKey('stationId'), isFalse);
      expect(
        MediaObjectSummary.fromJson(individualJson),
        equals(individualSummary),
      );

      final stationSummary = MediaObjectSummary(
        id: '33333333-3333-4333-8333-333333333333',
        storageKey: 'media/2026/12/09/invoice.pdf',
        contentType: MediaContentType.pdf,
        byteSize: 4096,
        staffMemberId: '22222222-2222-4222-8222-222222222222',
        stationId: '44444444-4444-4444-8444-444444444444',
        createdAtUtc: createdAt,
        downloadUrl:
            '/api/v1/media/33333333-3333-4333-8333-333333333333/content',
      );
      final stationJson = stationSummary.toJson();
      expect(
        stationJson['stationId'],
        '44444444-4444-4444-8444-444444444444',
      );
      expect(
        MediaObjectSummary.fromJson(stationJson),
        equals(stationSummary),
      );
    });

    test('MediaUploadRequest and DownloadedMedia support value equality', () {
      final uploadA = MediaUploadRequest(
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        contentType: MediaContentType.jpeg,
      );
      final uploadB = MediaUploadRequest(
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        contentType: MediaContentType.jpeg,
      );
      final uploadC = MediaUploadRequest(
        bytes: Uint8List.fromList(<int>[1, 2, 3, 5]),
        contentType: MediaContentType.jpeg,
      );
      expect(uploadA, equals(uploadB));
      expect(uploadA.hashCode, equals(uploadB.hashCode));
      expect(uploadA, isNot(equals(uploadC)));

      final downloadedA = DownloadedMedia(
        mediaId: 'media-1',
        contentType: MediaContentType.png,
        bytes: Uint8List.fromList(<int>[10, 20, 30]),
      );
      final downloadedB = DownloadedMedia(
        mediaId: 'media-1',
        contentType: MediaContentType.png,
        bytes: Uint8List.fromList(<int>[10, 20, 30]),
      );
      expect(downloadedA, equals(downloadedB));
      expect(downloadedA.hashCode, equals(downloadedB.hashCode));
    });
  });
}
