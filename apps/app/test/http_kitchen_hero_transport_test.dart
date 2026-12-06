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

    test(
        'loginIndividual, refreshSession, fetchCurrentIdentity, and logout '
        'use /api/v1/auth endpoints with expected headers and payloads',
        () async {
      final seenRequests = <String>[];
      final client = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.url.path == '/api/v1/auth/login') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['email'], 'admin@shellysbistro.local');
          expect(body['password'], 'secret');
          return http.Response(
            jsonEncode(
              AuthSession(
                accessToken: 'access-1',
                accessTokenExpiresAtUtc: DateTime.utc(2026, 12, 6, 16, 15),
                refreshToken: 'refresh-1',
                refreshTokenExpiresAtUtc: DateTime.utc(2027, 1, 5, 16),
                staffMember: const StaffMemberProfile(
                  id: 'staff-1',
                  displayName: 'Bistro Admin',
                  email: 'admin@shellysbistro.local',
                  roles: <StaffRole>[StaffRole.admin],
                  isActive: true,
                ),
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.url.path == '/api/v1/auth/refresh') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['refreshToken'], 'refresh-1');
          return http.Response(
            jsonEncode(
              AuthSession(
                accessToken: 'access-2',
                accessTokenExpiresAtUtc: DateTime.utc(2026, 12, 6, 16, 30),
                refreshToken: 'refresh-2',
                refreshTokenExpiresAtUtc: DateTime.utc(2027, 1, 5, 16, 15),
                staffMember: const StaffMemberProfile(
                  id: 'staff-1',
                  displayName: 'Bistro Admin',
                  email: 'admin@shellysbistro.local',
                  roles: <StaffRole>[StaffRole.admin],
                  isActive: true,
                ),
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.url.path == '/api/v1/auth/me') {
          expect(request.headers['authorization'], 'Bearer access-2');
          return http.Response(
            jsonEncode(
              const AuthenticatedIdentity(
                sessionType: AuthSessionType.individual,
                staffMember: StaffMemberProfile(
                  id: 'staff-1',
                  displayName: 'Bistro Admin',
                  email: 'admin@shellysbistro.local',
                  roles: <StaffRole>[StaffRole.admin],
                  isActive: true,
                ),
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.url.path == '/api/v1/auth/logout') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['refreshToken'], 'refresh-2');
          return http.Response('', HttpStatus.noContent);
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final loggedIn = await transport.loginIndividual(
        const IndividualLoginRequest(
          email: 'admin@shellysbistro.local',
          password: 'secret',
        ),
      );
      expect(loggedIn.accessToken, 'access-1');

      final refreshed = await transport.refreshSession(
        RefreshSessionRequest(refreshToken: loggedIn.refreshToken),
      );
      expect(refreshed.refreshToken, 'refresh-2');

      final identity = await transport.fetchCurrentIdentity(
        accessToken: refreshed.accessToken,
      );
      expect(identity.staffMember.displayName, 'Bistro Admin');

      await transport.logout(
        LogoutRequest(refreshToken: refreshed.refreshToken),
      );

      expect(
        seenRequests,
        equals(<String>[
          'POST /api/v1/auth/login',
          'POST /api/v1/auth/refresh',
          'GET /api/v1/auth/me',
          'POST /api/v1/auth/logout',
        ]),
      );
    });
  });
}
