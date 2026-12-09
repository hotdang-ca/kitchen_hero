import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/src/config/api_config.dart';
import 'package:meta/meta.dart';

class ObjectStorageException implements Exception {
  const ObjectStorageException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => statusCode == null
      ? 'ObjectStorageException: $message'
      : 'ObjectStorageException($statusCode): $message';
}

class ObjectStorageNotFoundException extends ObjectStorageException {
  const ObjectStorageNotFoundException(super.message)
      : super(statusCode: HttpStatus.notFound);
}

@immutable
class StoredObject {
  const StoredObject({
    required this.bytes,
    this.contentType,
  });

  final Uint8List bytes;
  final String? contentType;
}

@immutable
class StoredObjectStream {
  const StoredObjectStream({
    required this.byteStream,
    this.contentLength,
    this.contentType,
  });

  final Stream<List<int>> byteStream;
  final int? contentLength;
  final String? contentType;
}

class ObjectStorageClient {
  ObjectStorageClient({
    required this.endpoint,
    required this.accessKey,
    required this.secretKey,
    required this.bucket,
    required this.region,
    http.Client? httpClient,
    Duration requestTimeout = const Duration(seconds: 15),
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _requestTimeout = requestTimeout;

  factory ObjectStorageClient.fromConfig(
    ObjectStorageConfig config, {
    http.Client? httpClient,
    Duration requestTimeout = const Duration(seconds: 15),
  }) {
    return ObjectStorageClient(
      endpoint: config.endpoint,
      accessKey: config.accessKey,
      secretKey: config.secretKey,
      bucket: config.bucket,
      region: config.region,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }

  static const String _emptyPayloadHash =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  final Uri endpoint;
  final String accessKey;
  final String secretKey;
  final String bucket;
  final String region;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration _requestTimeout;

  Future<void> verifyBucketAccessible() async {
    final response = await _sendSigned(
      method: 'HEAD',
      pathSegments: <String>[bucket],
    );

    if (response.statusCode == HttpStatus.ok) {
      return;
    }
    throw ObjectStorageException(
      'Bucket "$bucket" is not accessible (HTTP ${response.statusCode}).',
      statusCode: response.statusCode,
    );
  }

  Future<void> putObject({
    required String key,
    required Uint8List bytes,
    required String contentType,
  }) async {
    final response = await _sendSigned(
      method: 'PUT',
      pathSegments: <String>[bucket, ...key.split('/')],
      bodyBytes: bytes,
      contentType: contentType,
    );

    if (response.statusCode == HttpStatus.ok ||
        response.statusCode == HttpStatus.created ||
        response.statusCode == HttpStatus.noContent) {
      return;
    }
    throw ObjectStorageException(
      'Failed to store "$key" in "$bucket" (HTTP ${response.statusCode}).',
      statusCode: response.statusCode,
    );
  }

  Future<StoredObjectStream> openObjectStream({required String key}) async {
    final streamed = await _sendSignedStreamed(
      method: 'GET',
      pathSegments: <String>[bucket, ...key.split('/')],
    );

    if (streamed.statusCode == HttpStatus.ok) {
      return StoredObjectStream(
        byteStream: streamed.stream,
        contentLength: streamed.contentLength,
        contentType: streamed.headers['content-type'],
      );
    }

    // Drain any non-200 response body so the underlying HTTP connection closes
    // cleanly before throwing.
    await streamed.stream.drain<void>();
    if (streamed.statusCode == HttpStatus.notFound) {
      throw ObjectStorageNotFoundException(
        'Object "$key" not found in "$bucket".',
      );
    }
    throw ObjectStorageException(
      'Failed to retrieve "$key" from "$bucket" '
      '(HTTP ${streamed.statusCode}).',
      statusCode: streamed.statusCode,
    );
  }

  Future<StoredObject> getObject({required String key}) async {
    final response = await _sendSigned(
      method: 'GET',
      pathSegments: <String>[bucket, ...key.split('/')],
    );

    if (response.statusCode == HttpStatus.ok) {
      return StoredObject(
        bytes: response.bodyBytes,
        contentType: response.headers['content-type'],
      );
    }
    if (response.statusCode == HttpStatus.notFound) {
      throw ObjectStorageNotFoundException(
        'Object "$key" not found in "$bucket".',
      );
    }
    throw ObjectStorageException(
      'Failed to retrieve "$key" from "$bucket" (HTTP ${response.statusCode}).',
      statusCode: response.statusCode,
    );
  }

  Future<void> deleteObject({required String key}) async {
    final response = await _sendSigned(
      method: 'DELETE',
      pathSegments: <String>[bucket, ...key.split('/')],
    );
    if (response.statusCode == HttpStatus.noContent ||
        response.statusCode == HttpStatus.ok ||
        response.statusCode == HttpStatus.notFound) {
      return;
    }
    throw ObjectStorageException(
      'Failed to delete "$key" from "$bucket" (HTTP ${response.statusCode}).',
      statusCode: response.statusCode,
    );
  }

  Future<List<String>> listObjectKeys() async {
    final listResponse = await _sendSigned(
      method: 'GET',
      pathSegments: <String>[bucket],
      queryParameters: const <String, String>{'list-type': '2'},
    );
    if (listResponse.statusCode != HttpStatus.ok) {
      throw ObjectStorageException(
        'Failed to list objects in "$bucket" (HTTP ${listResponse.statusCode})',
        statusCode: listResponse.statusCode,
      );
    }

    final keyMatches = RegExp('<Key>([^<]+)</Key>').allMatches(
      listResponse.body,
    );
    final keys = <String>[];
    for (final match in keyMatches) {
      final rawKey = match.group(1);
      if (rawKey == null || rawKey.isEmpty) continue;
      keys.add(_unescapeXml(rawKey));
    }
    return keys;
  }

  Future<void> clearBucket() async {
    final keys = await listObjectKeys();
    for (final key in keys) {
      await deleteObject(key: key);
    }
  }

  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  Future<http.Response> _sendSigned({
    required String method,
    required List<String> pathSegments,
    Map<String, String> queryParameters = const <String, String>{},
    Uint8List? bodyBytes,
    String? contentType,
  }) async {
    final streamed = await _sendSignedStreamed(
      method: method,
      pathSegments: pathSegments,
      queryParameters: queryParameters,
      bodyBytes: bodyBytes,
      contentType: contentType,
    );
    try {
      return await http.Response.fromStream(streamed).timeout(_requestTimeout);
    } on Exception catch (error) {
      throw ObjectStorageException('Object storage request failed: $error');
    }
  }

  Future<http.StreamedResponse> _sendSignedStreamed({
    required String method,
    required List<String> pathSegments,
    Map<String, String> queryParameters = const <String, String>{},
    Uint8List? bodyBytes,
    String? contentType,
  }) async {
    // MinIO enforces real wall-clock skew checks on SigV4 X-Amz-Date headers.
    final nowUtc = DateTime.now().toUtc();
    final dateStamp = _formatDateStamp(nowUtc);
    final amzDate = _formatAmzDate(nowUtc);

    final encodedPath = '/${pathSegments.map(_awsUriEncode).join('/')}';
    final sortedQueryKeys = queryParameters.keys.toList()..sort();
    final canonicalQuery = sortedQueryKeys
        .map(
          (k) => '${_awsUriEncode(k)}=${_awsUriEncode(queryParameters[k]!)}',
        )
        .join('&');

    final payloadHash = bodyBytes == null || bodyBytes.isEmpty
        ? _emptyPayloadHash
        : sha256.convert(bodyBytes).toString();
    final hostHeader = _hostHeader(endpoint);

    final headersToSign = <String, String>{
      if (contentType != null) 'content-type': contentType.trim(),
      'host': hostHeader,
      'x-amz-content-sha256': payloadHash,
      'x-amz-date': amzDate,
    };
    final sortedHeaderNames = headersToSign.keys.toList()..sort();
    final canonicalHeaders = sortedHeaderNames
        .map((name) => '$name:${headersToSign[name]}\n')
        .join();
    final signedHeaders = sortedHeaderNames.join(';');

    final canonicalRequest = '$method\n'
        '$encodedPath\n'
        '$canonicalQuery\n'
        '$canonicalHeaders\n'
        '$signedHeaders\n'
        '$payloadHash';

    final credentialScope = '$dateStamp/$region/s3/aws4_request';
    final stringToSign = 'AWS4-HMAC-SHA256\n'
        '$amzDate\n'
        '$credentialScope\n'
        '${sha256.convert(utf8.encode(canonicalRequest))}';

    final signingKey = _deriveSigningKey(
      secretKey: secretKey,
      dateStamp: dateStamp,
      region: region,
    );
    final signature =
        Hmac(sha256, signingKey).convert(utf8.encode(stringToSign)).toString();

    final authorization = 'AWS4-HMAC-SHA256 '
        'Credential=$accessKey/$credentialScope, '
        'SignedHeaders=$signedHeaders, '
        'Signature=$signature';

    final requestUri = Uri(
      scheme: endpoint.scheme,
      host: endpoint.host,
      port: endpoint.hasPort ? endpoint.port : null,
      path: encodedPath,
      query: canonicalQuery.isEmpty ? null : canonicalQuery,
    );

    final request = http.Request(method, requestUri);
    for (final entry in headersToSign.entries) {
      request.headers[entry.key] = entry.value;
    }
    request.headers['authorization'] = authorization;
    if (bodyBytes != null) {
      request.bodyBytes = bodyBytes;
    }

    try {
      return await _httpClient.send(request).timeout(_requestTimeout);
    } on Exception catch (error) {
      throw ObjectStorageException('Object storage request failed: $error');
    }
  }

  List<int> _deriveSigningKey({
    required String secretKey,
    required String dateStamp,
    required String region,
  }) {
    final kDate = Hmac(sha256, utf8.encode('AWS4$secretKey'))
        .convert(utf8.encode(dateStamp))
        .bytes;
    final kRegion = Hmac(sha256, kDate).convert(utf8.encode(region)).bytes;
    final kService = Hmac(sha256, kRegion).convert(utf8.encode('s3')).bytes;
    return Hmac(sha256, kService).convert(utf8.encode('aws4_request')).bytes;
  }

  String _hostHeader(Uri uri) {
    final isDefaultPort = (uri.scheme == 'http' && uri.port == 80) ||
        (uri.scheme == 'https' && uri.port == 443);
    if (!uri.hasPort || isDefaultPort) {
      return uri.host;
    }
    return '${uri.host}:${uri.port}';
  }

  String _formatDateStamp(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }

  String _formatAmzDate(DateTime utc) {
    final date = _formatDateStamp(utc);
    final h = utc.hour.toString().padLeft(2, '0');
    final min = utc.minute.toString().padLeft(2, '0');
    final s = utc.second.toString().padLeft(2, '0');
    return '${date}T$h$min${s}Z';
  }

  String _awsUriEncode(String input) {
    final bytes = utf8.encode(input);
    final buffer = StringBuffer();
    for (final byte in bytes) {
      final isUnreserved = (byte >= 0x41 && byte <= 0x5A) ||
          (byte >= 0x61 && byte <= 0x7A) ||
          (byte >= 0x30 && byte <= 0x39) ||
          byte == 0x2D ||
          byte == 0x2E ||
          byte == 0x5F ||
          byte == 0x7E;
      if (isUnreserved) {
        buffer.writeCharCode(byte);
      } else {
        buffer
          ..write('%')
          ..write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return buffer.toString();
  }

  String _unescapeXml(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
  }
}
