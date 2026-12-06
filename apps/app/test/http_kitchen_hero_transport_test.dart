import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kitchen_hero_app/src/transport/http_kitchen_hero_transport.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

void main() {
  group('HttpKitchenHeroTransport', () {
    test('decodes 200 readiness payload from /api/v1/health/ready', () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/health/ready');
        return http.Response(
          jsonEncode(<String, Object?>{
            'status': 'ok',
            'service': 'kitchen_hero_api',
            'bistroName': "Shelly's Indigenous Bistro",
            'bistroTimezone': 'America/Winnipeg',
            'timestampUtc': '2026-12-06T16:30:00.000Z',
            'dependencies': <String, Object?>{
              'postgres': <String, Object?>{'status': 'up'},
              'objectStorage': <String, Object?>{'status': 'up'},
            },
          }),
          HttpStatus.ok,
        );
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final readiness = await transport.checkReadiness();
      expect(readiness.isReady, isTrue);
      expect(readiness.bistroName, "Shelly's Indigenous Bistro");
      expect(readiness.bistroTimezone, 'America/Winnipeg');
    });

    test('throws typed ApiException from 503 ApiErrorEnvelope', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode(<String, Object?>{
            'error': <String, Object?>{
              'code': 'service_unavailable',
              'message': 'Database unavailable',
            },
          }),
          HttpStatus.serviceUnavailable,
        );
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      await expectLater(
        transport.checkReadiness,
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.error.code, 'code', 'service_unavailable')
              .having(
                (e) => e.error.message,
                'message',
                'Database unavailable',
              ),
        ),
      );
    });

    test('wraps transport failures as network_error ApiException', () async {
      final client = MockClient((_) async {
        throw const SocketException('Connection refused');
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      await expectLater(
        transport.checkReadiness,
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 0)
              .having((e) => e.error.code, 'code', 'network_error'),
        ),
      );
    });
  });
}
