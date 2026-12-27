import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_app/src/transport/media_upload_sender.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// IO implementation delegating to the pull-based chunked HTTP sender.
Future<http.Response> sendMediaUploadPlatform({
  required Uri uri,
  required Map<String, String> headers,
  required Uint8List bytes,
  required http.Client httpClient,
  required Duration timeout,
  required bool useNativeWebXhr,
  MediaUploadProgressCallback? onProgress,
  int chunkSize = defaultMediaUploadChunkSize,
}) {
  return sendMediaUploadViaHttpClient(
    uri: uri,
    headers: headers,
    bytes: bytes,
    httpClient: httpClient,
    timeout: timeout,
    onProgress: onProgress,
    chunkSize: chunkSize,
  );
}
