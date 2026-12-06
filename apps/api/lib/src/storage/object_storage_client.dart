import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/src/config/api_config.dart';

class ObjectStorageException implements Exception {
  const ObjectStorageException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => statusCode == null
      ? 'ObjectStorageException: $message'
      : 'ObjectStorageException($statusCode): $message';
}

class ObjectStorageClient {
  ObjectStorageClient({
    required this.endpoint,
    required this.accessKey,
    required this.secretKey,
    required this.bucket,
    required this.region,
    http.Client? httpClient,
    Duration requestTimeout = const Duration(seconds: 5),
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _requestTimeout = requestTimeout;

  factory ObjectStorageClient.fromConfig(
    ObjectStorageConfig config, {
    http.Client? httpClient,
    Duration requestTimeout = const Duration(seconds: 5),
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

  Future<void> clearBucket() async {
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
    for (final match in keyMatches) {
      final rawKey = match.group(1);
      if (rawKey == null || rawKey.isEmpty) continue;
      final key = _unescapeXml(rawKey);
      final deleteResponse = await _sendSigned(
        method: 'DELETE',
        pathSegments: <String>[bucket, ...key.split('/')],
      );
      if (deleteResponse.statusCode != HttpStatus.noContent &&
          deleteResponse.statusCode != HttpStatus.ok) {
        throw ObjectStorageException(
          'Failed to delete "$key" from "$bucket" '
          '(HTTP ${deleteResponse.statusCode}).',
          statusCode: deleteResponse.statusCode,
        );
      }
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

    final hostHeader = _hostHeader(endpoint);
    final canonicalHeaders = 'host:$hostHeader\n'
        'x-amz-content-sha256:$_emptyPayloadHash\n'
        'x-amz-date:$amzDate\n';
    const signedHeaders = 'host;x-amz-content-sha256;x-amz-date';

    final canonicalRequest = '$method\n'
        '$encodedPath\n'
        '$canonicalQuery\n'
        '$canonicalHeaders\n'
        '$signedHeaders\n'
        '$_emptyPayloadHash';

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

    final request = http.Request(method, requestUri)
      ..headers['host'] = hostHeader
      ..headers['x-amz-content-sha256'] = _emptyPayloadHash
      ..headers['x-amz-date'] = amzDate
      ..headers['authorization'] = authorization;

    try {
      final streamed = await _httpClient.send(request).timeout(_requestTimeout);
      return await http.Response.fromStream(streamed);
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
