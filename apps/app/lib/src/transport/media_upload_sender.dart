import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_app/src/transport/media_upload_sender_io.dart'
    if (dart.library.js_interop) 'package:kitchen_hero_app/src/transport/media_upload_sender_web.dart'
    as platform;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Default chunk size (16 KiB) for streaming binary uploads on IO platforms.
const int defaultMediaUploadChunkSize = 16 * 1024;

/// Sends a binary media upload POST request and reports normalized upload byte
/// progress (`0.0` to `1.0`) via [onProgress], or [indeterminateUploadProgress]
/// when total byte length is unavailable.
Future<http.Response> sendMediaUpload({
  required Uri uri,
  required Map<String, String> headers,
  required Uint8List bytes,
  required http.Client httpClient,
  required Duration timeout,
  required bool useNativeWebXhr,
  MediaUploadProgressCallback? onProgress,
  int chunkSize = defaultMediaUploadChunkSize,
}) {
  return platform.sendMediaUploadPlatform(
    uri: uri,
    headers: headers,
    bytes: bytes,
    httpClient: httpClient,
    timeout: timeout,
    useNativeWebXhr: useNativeWebXhr,
    onProgress: onProgress,
    chunkSize: chunkSize,
  );
}

/// Shared pull-based chunked [http.BaseRequest] sender that emits progress as
/// the underlying [http.Client] consumes each chunk from
/// [http.BaseRequest.finalize].
Future<http.Response> sendMediaUploadViaHttpClient({
  required Uri uri,
  required Map<String, String> headers,
  required Uint8List bytes,
  required http.Client httpClient,
  required Duration timeout,
  MediaUploadProgressCallback? onProgress,
  int chunkSize = defaultMediaUploadChunkSize,
}) async {
  try {
    final request = _ChunkedProgressRequest(
      uri: uri,
      headers: headers,
      bytes: bytes,
      chunkSize: chunkSize,
      onProgress: onProgress,
    );
    final streamed = await httpClient.send(request).timeout(timeout);
    return await http.Response.fromStream(streamed).timeout(timeout);
  } on ApiException {
    rethrow;
  } on Exception catch (error) {
    throw ApiException(
      statusCode: 0,
      error: ApiError(
        code: ApiErrorCodes.networkError,
        message: 'Unable to reach Kitchen Hero API: $error',
      ),
    );
  }
}

class _ChunkedProgressRequest extends http.BaseRequest {
  _ChunkedProgressRequest({
    required Uri uri,
    required Map<String, String> headers,
    required Uint8List bytes,
    required int chunkSize,
    this.onProgress,
  })  : _bytes = bytes,
        _chunkSize = chunkSize,
        super('POST', uri) {
    this.headers.addAll(headers);
    contentLength = bytes.length;
  }

  final Uint8List _bytes;
  final int _chunkSize;
  final MediaUploadProgressCallback? onProgress;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_chunkStream());
  }

  Stream<List<int>> _chunkStream() async* {
    final total = _bytes.length;
    if (total <= 0) {
      onProgress?.call(indeterminateUploadProgress);
      return;
    }

    onProgress?.call(0);
    final effectiveChunkSize = _chunkSize > 0 ? _chunkSize : total;
    var offset = 0;
    while (offset < total) {
      final end = math.min(offset + effectiveChunkSize, total);
      yield Uint8List.sublistView(_bytes, offset, end);
      offset = end;
      onProgress?.call((offset / total).clamp(0.0, 1.0));
    }
  }
}
