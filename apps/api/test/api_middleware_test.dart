import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

Future<http.Response> _sendThroughApiMiddleware(Handler inner) async {
  final server = await serve(
    apiMiddleware(inner),
    InternetAddress.loopbackIPv4,
    0,
  );
  try {
    return await http.get(
      Uri(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
        path: '/test',
      ),
    );
  } finally {
    await server.close(force: true);
  }
}

void main() {
  group('apiMiddleware structured exception boundaries', () {
    test('maps AuthException to structured ApiErrorEnvelope with CORS headers',
        () async {
      final response = await _sendThroughApiMiddleware(
        (_) => throw AuthException.forbidden('Restricted endpoint.'),
      );

      expect(response.statusCode, HttpStatus.forbidden);
      expect(response.headers['access-control-allow-origin'], '*');
      final envelope = ApiErrorEnvelope.fromJson(
        jsonDecode(response.body) as Map<String, Object?>,
      );
      expect(envelope.error.code, ApiErrorCodes.forbidden);
      expect(envelope.error.message, 'Restricted endpoint.');
    });

    test(
      'maps StationException to structured ApiErrorEnvelope with CORS headers',
      () async {
        final response = await _sendThroughApiMiddleware(
          (_) => throw StationException.pairingCodeExpired(),
        );

        expect(response.statusCode, HttpStatus.unauthorized);
        expect(response.headers['access-control-allow-origin'], '*');
        final envelope = ApiErrorEnvelope.fromJson(
          jsonDecode(response.body) as Map<String, Object?>,
        );
        expect(envelope.error.code, ApiErrorCodes.pairingCodeExpired);
      },
    );

    test(
      'maps BistroSettingsNotInitializedException to 503 service_unavailable',
      () async {
        final response = await _sendThroughApiMiddleware(
          (_) => throw const BistroSettingsNotInitializedException(),
        );

        expect(response.statusCode, HttpStatus.serviceUnavailable);
        expect(response.headers['access-control-allow-origin'], '*');
        final envelope = ApiErrorEnvelope.fromJson(
          jsonDecode(response.body) as Map<String, Object?>,
        );
        expect(envelope.error.code, ApiErrorCodes.serviceUnavailable);
      },
    );

    test(
      'maps unexpected Exception to 500 internal_error without leaking details',
      () async {
        final response = await _sendThroughApiMiddleware(
          (_) => throw const FormatException('internal secret detail'),
        );

        expect(response.statusCode, HttpStatus.internalServerError);
        expect(response.headers['access-control-allow-origin'], '*');
        final envelope = ApiErrorEnvelope.fromJson(
          jsonDecode(response.body) as Map<String, Object?>,
        );
        expect(envelope.error.code, ApiErrorCodes.internalError);
        expect(envelope.error.message, isNot(contains('secret detail')));
      },
    );
  });
}
