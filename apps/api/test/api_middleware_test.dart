import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:shelf/shelf.dart' show HijackException;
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
      'maps MediaException to structured ApiErrorEnvelope with CORS headers',
      () async {
        final response = await _sendThroughApiMiddleware(
          (_) => throw MediaException.payloadTooLarge(
            maxBytes: 256,
            receivedBytes: 512,
          ),
        );

        expect(response.statusCode, HttpStatus.requestEntityTooLarge);
        expect(response.headers['access-control-allow-origin'], '*');
        final envelope = ApiErrorEnvelope.fromJson(
          jsonDecode(response.body) as Map<String, Object?>,
        );
        expect(envelope.error.code, ApiErrorCodes.payloadTooLarge);
        expect(envelope.error.details?[mediaMaxBytesDetailKey], 256);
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

    test(
      'invokes registered UnexpectedErrorLogger on 500 without leaking HTTP '
      'response details',
      () async {
        Object? loggedError;
        String? loggedPath;
        final pipeline = const Pipeline()
            .addMiddleware(
              provider<UnexpectedErrorLogger>(
                (_) => (context, error, stackTrace) {
                  loggedError = error;
                  loggedPath = context.request.uri.path;
                },
              ),
            )
            .addMiddleware(apiMiddleware)
            .addHandler(
              (_) => throw const FormatException('column actor.name missing'),
            );

        final server = await serve(pipeline, InternetAddress.loopbackIPv4, 0);
        try {
          final response = await http.get(
            Uri(
              scheme: 'http',
              host: server.address.address,
              port: server.port,
              path: '/api/v1/catering/orders',
            ),
          );
          expect(response.statusCode, HttpStatus.internalServerError);
          expect(response.body, isNot(contains('actor.name')));
          expect(loggedError, isA<FormatException>());
          expect(loggedPath, '/api/v1/catering/orders');
        } finally {
          await server.close(force: true);
        }
      },
    );

    test(
      'rethrows Shelf HijackException untouched so WebSocket upgrades succeed',
      () async {
        final wrapped = apiMiddleware(
          (_) => throw const HijackException(),
        );
        final server = await serve(
          (context) async {
            await expectLater(
              () => wrapped(context),
              throwsA(isA<HijackException>()),
            );
            return Response(statusCode: HttpStatus.switchingProtocols);
          },
          InternetAddress.loopbackIPv4,
          0,
        );
        try {
          final response = await http.get(
            Uri(
              scheme: 'http',
              host: server.address.address,
              port: server.port,
              path: '/ws/v1/events',
            ),
          );
          expect(response.statusCode, HttpStatus.switchingProtocols);
        } finally {
          await server.close(force: true);
        }
      },
    );
  });
}
