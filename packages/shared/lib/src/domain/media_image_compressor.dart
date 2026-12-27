import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:kitchen_hero_shared/src/contracts/media_contracts.dart';

/// Maximum longest-edge pixel dimension for client-side image compression.
const int defaultMediaMaxDimensionPx = 1600;

/// Default JPEG encoding quality (0–100) for client-side image compression.
const int defaultMediaJpegQuality = 80;

/// Creates a pure-Dart [MediaImageCompressor] that resizes images exceeding
/// [maxDimensionPx] on their longest edge and re-encodes them as JPEG at
/// [jpegQuality].
///
/// Non-image uploads (such as PDFs) are passed through untouched. If an image
/// payload cannot be decoded, the original [MediaUploadRequest] is returned
/// unchanged so server-side validation still receives the bytes.
MediaImageCompressor createPureDartImageCompressor({
  int maxDimensionPx = defaultMediaMaxDimensionPx,
  int jpegQuality = defaultMediaJpegQuality,
}) {
  return (MediaUploadRequest input) async {
    if (!input.contentType.isImage || input.bytes.isEmpty) {
      return input;
    }

    final decoded = img.decodeImage(input.bytes);
    if (decoded == null) {
      return input;
    }

    final oriented = img.bakeOrientation(decoded);
    final img.Image resized;
    if (oriented.width > maxDimensionPx || oriented.height > maxDimensionPx) {
      if (oriented.width >= oriented.height) {
        resized = img.copyResize(
          oriented,
          width: maxDimensionPx,
          interpolation: img.Interpolation.linear,
        );
      } else {
        resized = img.copyResize(
          oriented,
          height: maxDimensionPx,
          interpolation: img.Interpolation.linear,
        );
      }
    } else {
      resized = oriented;
    }

    final encoded = Uint8List.fromList(
      img.encodeJpg(resized, quality: jpegQuality),
    );
    return MediaUploadRequest(
      bytes: encoded,
      contentType: MediaContentType.jpeg,
    );
  };
}

/// Default pure-Dart [MediaImageCompressor] (max 1600px longest edge, ~80%
/// JPEG quality, PDFs passed through untouched).
final MediaImageCompressor defaultMediaImageCompressor =
    createPureDartImageCompressor();
