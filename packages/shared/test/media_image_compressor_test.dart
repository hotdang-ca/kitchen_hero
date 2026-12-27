import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

Uint8List _createPhotoLikePngBytes({required int width, required int height}) {
  final image = img.Image(width: width, height: height);
  final random = math.Random(42);
  for (var y = 0; y < height; y++) {
    final baseR = (y * 255) ~/ height;
    for (var x = 0; x < width; x++) {
      final baseG = (x * 255) ~/ width;
      final noise = random.nextInt(16);
      image.setPixelRgb(
        x,
        y,
        (baseR + noise).clamp(0, 255),
        (baseG + noise).clamp(0, 255),
        (128 + noise).clamp(0, 255),
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('defaultMediaImageCompressor', () {
    test('resizes landscape image exceeding 1600px and encodes as JPEG',
        () async {
      final pngBytes = _createPhotoLikePngBytes(width: 2400, height: 1200);
      final input = MediaUploadRequest(
        bytes: pngBytes,
        contentType: MediaContentType.png,
      );

      final result = await defaultMediaImageCompressor(input);

      expect(result.contentType, MediaContentType.jpeg);
      expect(result.bytes.length, lessThan(pngBytes.length));
      // JPEG magic bytes: FF D8 FF
      expect(result.bytes[0], 0xFF);
      expect(result.bytes[1], 0xD8);
      expect(result.bytes[2], 0xFF);

      final decoded = img.decodeJpg(result.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, defaultMediaMaxDimensionPx);
      expect(decoded.height, 800);
    });

    test('resizes portrait image exceeding 1600px preserving aspect ratio',
        () async {
      final pngBytes = _createPhotoLikePngBytes(width: 1000, height: 2000);
      final input = MediaUploadRequest(
        bytes: pngBytes,
        contentType: MediaContentType.png,
      );

      final result = await defaultMediaImageCompressor(input);

      expect(result.contentType, MediaContentType.jpeg);
      final decoded = img.decodeJpg(result.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 800);
      expect(decoded.height, defaultMediaMaxDimensionPx);
    });

    test('does not upscale images within 1600px and re-encodes as JPEG',
        () async {
      final pngBytes = _createPhotoLikePngBytes(width: 640, height: 480);
      final input = MediaUploadRequest(
        bytes: pngBytes,
        contentType: MediaContentType.png,
      );

      final result = await defaultMediaImageCompressor(input);

      expect(result.contentType, MediaContentType.jpeg);
      final decoded = img.decodeJpg(result.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 640);
      expect(decoded.height, 480);
    });

    test('passes PDF payloads through completely untouched', () async {
      final pdfBytes = Uint8List.fromList(
        utf8.encode('%PDF-1.4\n1 0 obj <<>> endobj\n%%EOF\n'),
      );
      final input = MediaUploadRequest(
        bytes: pdfBytes,
        contentType: MediaContentType.pdf,
      );

      final result = await defaultMediaImageCompressor(input);

      expect(identical(result, input), isTrue);
      expect(result.contentType, MediaContentType.pdf);
      expect(result.bytes, equals(pdfBytes));
    });

    test('returns input unchanged when image bytes cannot be decoded',
        () async {
      final corruptBytes = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final input = MediaUploadRequest(
        bytes: corruptBytes,
        contentType: MediaContentType.jpeg,
      );

      final result = await defaultMediaImageCompressor(input);

      expect(identical(result, input), isTrue);
      expect(result.bytes, equals(corruptBytes));
    });
  });
}
