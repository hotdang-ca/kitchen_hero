import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_app/src/transport/media_upload_sender.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

@JS('XMLHttpRequest')
extension type _JsXmlHttpRequest._(JSObject _) implements JSObject {
  external factory _JsXmlHttpRequest();

  external void open(String method, String url, bool async);
  external void setRequestHeader(String header, String value);
  external void send(JSAny? body);
  external int get status;
  external String get responseText;
  external int get timeout;
  external set timeout(int milliseconds);
  external _JsXmlHttpRequestUpload get upload;
  external JSFunction? get onload;
  external set onload(JSFunction? handler);
  external JSFunction? get onerror;
  external set onerror(JSFunction? handler);
  external JSFunction? get ontimeout;
  external set ontimeout(JSFunction? handler);
}

extension type _JsXmlHttpRequestUpload(JSObject _) implements JSObject {
  external JSFunction? get onprogress;
  external set onprogress(JSFunction? handler);
}

extension type _JsProgressEvent(JSObject _) implements JSObject {
  external bool get lengthComputable;
  external int get loaded;
  external int get total;
}

/// Web implementation using `XMLHttpRequest` upload progress events when using
/// the default browser HTTP client, falling back to the shared chunked HTTP
/// sender when a custom [http.Client] (e.g. `MockClient`) is injected.
Future<http.Response> sendMediaUploadPlatform({
  required Uri uri,
  required Map<String, String> headers,
  required Uint8List bytes,
  required http.Client httpClient,
  required Duration timeout,
  required bool useNativeWebXhr,
  MediaUploadProgressCallback? onProgress,
  int chunkSize = defaultMediaUploadChunkSize,
}) async {
  if (!useNativeWebXhr) {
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

  final completer = Completer<http.Response>();
  final xhr = _JsXmlHttpRequest()
    ..open('POST', uri.toString(), true)
    ..timeout = timeout.inMilliseconds;

  for (final entry in headers.entries) {
    xhr.setRequestHeader(entry.key, entry.value);
  }

  if (bytes.isEmpty) {
    onProgress?.call(indeterminateUploadProgress);
  } else {
    onProgress?.call(0);
  }

  xhr.upload.onprogress = ((_JsProgressEvent event) {
    if (event.lengthComputable && event.total > 0) {
      onProgress?.call((event.loaded / event.total).clamp(0.0, 1.0));
    } else {
      onProgress?.call(indeterminateUploadProgress);
    }
  }).toJS;

  xhr
    ..onload = ((JSAny? _) {
      if (completer.isCompleted) return;
      if (bytes.isNotEmpty) {
        onProgress?.call(1);
      }
      completer.complete(
        http.Response(xhr.responseText, xhr.status),
      );
    }).toJS
    ..onerror = ((JSAny? _) {
      if (completer.isCompleted) return;
      completer.completeError(
        const ApiException(
          statusCode: 0,
          error: ApiError(
            code: ApiErrorCodes.networkError,
            message: 'Unable to reach Kitchen Hero API during media upload.',
          ),
        ),
      );
    }).toJS
    ..ontimeout = ((JSAny? _) {
      if (completer.isCompleted) return;
      completer.completeError(
        const ApiException(
          statusCode: 0,
          error: ApiError(
            code: ApiErrorCodes.networkError,
            message: 'Media upload timed out while reaching Kitchen Hero API.',
          ),
        ),
      );
    }).toJS
    ..send(bytes.toJS);
  return completer.future;
}
