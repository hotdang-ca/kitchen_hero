import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

class HttpKitchenHeroTransport implements KitchenHeroTransport {
  HttpKitchenHeroTransport({
    required this.baseUrl,
    http.Client? httpClient,
    Duration requestTimeout = const Duration(seconds: 5),
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _requestTimeout = requestTimeout;

  final Uri baseUrl;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration _requestTimeout;

  @override
  Future<LivenessStatus> checkLiveness() async {
    final json = await _getJson('/api/v1/health/live');
    return LivenessStatus.fromJson(json);
  }

  @override
  Future<ReadinessStatus> checkReadiness() async {
    final json = await _getJson('/api/v1/health/ready');
    return ReadinessStatus.fromJson(json);
  }

  @override
  void dispose() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  Future<Map<String, Object?>> _getJson(String path) async {
    final uri = baseUrl.resolve(path);
    final http.Response response;
    try {
      response = await _httpClient.get(uri).timeout(_requestTimeout);
    } on Exception catch (error) {
      throw ApiException(
        statusCode: 0,
        error: ApiError(
          code: ApiErrorCodes.networkError,
          message: 'Unable to reach Kitchen Hero API: $error',
        ),
      );
    }

    final decoded = _tryDecodeJsonMap(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded == null) {
        throw ApiException(
          statusCode: response.statusCode,
          error: const ApiError(
            code: ApiErrorCodes.invalidResponse,
            message: 'Expected JSON object from server.',
          ),
        );
      }
      return decoded;
    }

    if (decoded != null && decoded['error'] is Map) {
      final envelope = ApiErrorEnvelope.fromJson(decoded);
      throw ApiException(
        statusCode: response.statusCode,
        error: envelope.error,
      );
    }

    throw ApiException(
      statusCode: response.statusCode,
      error: ApiError(
        code: 'http_${response.statusCode}',
        message: 'Server returned HTTP ${response.statusCode}.',
      ),
    );
  }

  Map<String, Object?>? _tryDecodeJsonMap(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map) {
        return Map<String, Object?>.from(parsed);
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}
