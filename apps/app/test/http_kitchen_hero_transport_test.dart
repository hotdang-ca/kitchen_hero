import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
            'bistroName': 'The Restaurant',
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
      expect(readiness.bistroName, 'The Restaurant');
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
          expect(body['email'], 'admin@restaurant.local');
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
                  email: 'admin@restaurant.local',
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
                  email: 'admin@restaurant.local',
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
                  email: 'admin@restaurant.local',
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
          email: 'admin@restaurant.local',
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

    test(
        'station provisioning and pairing methods use /api/v1/admin/stations '
        'and /api/v1/stations endpoints with expected headers and payloads',
        () async {
      final seenRequests = <String>[];
      final now = DateTime.utc(2026, 12, 6, 16);
      final station = StationSummary(
        id: 'station-1',
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
        idleTimeoutSeconds: 60,
        status: StationStatus.unpaired,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      final activeStation = StationSummary(
        id: 'station-1',
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
        idleTimeoutSeconds: 60,
        status: StationStatus.active,
        pairedAtUtc: now,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      final revokedStation = StationSummary(
        id: 'station-1',
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
        idleTimeoutSeconds: 60,
        status: StationStatus.revoked,
        pairedAtUtc: now,
        revokedAtUtc: now,
        createdAtUtc: now,
        updatedAtUtc: now,
      );

      final client = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/stations') {
          expect(request.headers['authorization'], 'Bearer admin-token');
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['name'], 'Main Kitchen');
          expect(body['defaultView'], 'kitchen');
          expect(body['idleTimeoutSeconds'], 60);
          return http.Response(
            jsonEncode(station.toJson()),
            HttpStatus.created,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/admin/stations') {
          expect(request.headers['authorization'], 'Bearer admin-token');
          return http.Response(
            jsonEncode(
              StationListResponse(stations: <StationSummary>[station]).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path ==
                '/api/v1/admin/stations/station-1/pairing_code') {
          expect(request.headers['authorization'], 'Bearer admin-token');
          return http.Response(
            jsonEncode(
              StationPairingCode(
                stationId: 'station-1',
                pairingCode: 'ABCD-EFGH',
                expiresAtUtc: now.add(const Duration(minutes: 15)),
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/stations/pair') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['pairingCode'], 'ABCD-EFGH');
          return http.Response(
            jsonEncode(
              StationSession(
                deviceToken: 'khs_device-1',
                station: activeStation,
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/stations/me') {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          return http.Response(
            jsonEncode(activeStation.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/stations/station-1/revoke') {
          expect(request.headers['authorization'], 'Bearer admin-token');
          return http.Response(
            jsonEncode(revokedStation.toJson()),
            HttpStatus.ok,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final created = await transport.createStation(
        accessToken: 'admin-token',
        request: const CreateStationRequest(
          name: 'Main Kitchen',
          defaultView: StationDefaultView.kitchen,
        ),
      );
      expect(created, equals(station));

      final listed = await transport.listStations(accessToken: 'admin-token');
      expect(listed, equals(<StationSummary>[station]));

      final code = await transport.generateStationPairingCode(
        accessToken: 'admin-token',
        stationId: 'station-1',
      );
      expect(code.pairingCode, 'ABCD-EFGH');

      final paired = await transport.pairStation(
        PairStationRequest(pairingCode: code.pairingCode),
      );
      expect(paired.deviceToken, 'khs_device-1');

      final current = await transport.fetchCurrentStation(
        deviceToken: paired.deviceToken,
      );
      expect(current.status, StationStatus.active);

      final revoked = await transport.revokeStation(
        accessToken: 'admin-token',
        stationId: 'station-1',
      );
      expect(revoked.status, StationStatus.revoked);

      expect(
        seenRequests,
        equals(<String>[
          'POST /api/v1/admin/stations',
          'GET /api/v1/admin/stations',
          'POST /api/v1/admin/stations/station-1/pairing_code',
          'POST /api/v1/stations/pair',
          'GET /api/v1/stations/me',
          'POST /api/v1/admin/stations/station-1/revoke',
        ]),
      );
    });

    test(
        'fetchStationRoster and verifyStationPin call /api/v1/stations/roster '
        'and /api/v1/stations/pin/verify with Station device token', () async {
      final seenRequests = <String>[];
      const cook = StationStaffMember(
        id: 'staff-cook-1',
        displayName: 'Sam Cook',
        roles: <StaffRole>[StaffRole.cook],
      );
      final expiresAt = DateTime.utc(2026, 12, 6, 17, 15);

      final client = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/stations/roster') {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          return http.Response(
            jsonEncode(
              const StationRosterResponse(
                staffMembers: <StationStaffMember>[cook],
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/stations/pin/verify') {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['staffMemberId'], 'staff-cook-1');
          expect(body['pin'], '4829');
          return http.Response(
            jsonEncode(
              StationActingSession(
                actingToken: 'acting-jwt-1',
                expiresAtUtc: expiresAt,
                stationId: 'station-1',
                staffMember: cook,
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final roster = await transport.fetchStationRoster(
        deviceToken: 'khs_device-1',
      );
      expect(roster, equals(const <StationStaffMember>[cook]));

      final actingSession = await transport.verifyStationPin(
        deviceToken: 'khs_device-1',
        request: const VerifyStationPinRequest(
          staffMemberId: 'staff-cook-1',
          pin: '4829',
        ),
      );
      expect(actingSession.actingToken, 'acting-jwt-1');
      expect(actingSession.stationId, 'station-1');
      expect(actingSession.staffMember, equals(cook));
      expect(actingSession.expiresAtUtc, equals(expiresAt));

      expect(
        seenRequests,
        equals(<String>[
          'GET /api/v1/stations/roster',
          'POST /api/v1/stations/pin/verify',
        ]),
      );
    });

    test(
        'connectRealtime derives ws:// URL, sends Bearer token, exchanges '
        'typed JSON frames, and maps connection errors to ApiException',
        () async {
      String? seenAuthHeader;
      String? seenPath;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        seenPath = request.uri.path;
        seenAuthHeader = request.headers.value('authorization');
        if (seenAuthHeader != 'Bearer valid-ws-token') {
          request.response.statusCode = HttpStatus.unauthorized;
          await request.response.close();
          return;
        }
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final decoded = jsonDecode(raw as String) as Map<String, Object?>;
          final msg = RealtimeClientMessage.fromJson(decoded);
          switch (msg) {
            case SubscribeTopicsMessage(:final topics):
              socket.add(
                jsonEncode(SubscribedMessage(topics: topics).toJson()),
              );
            case UnsubscribeTopicsMessage(:final topics):
              socket.add(
                jsonEncode(UnsubscribedMessage(topics: topics).toJson()),
              );
            case PingMessage():
              socket.add(
                jsonEncode(
                  PongMessage(
                    timestampUtc: DateTime.utc(2026, 12, 9, 18, 30),
                  ).toJson(),
                ),
              );
          }
        });
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri(
          scheme: 'http',
          host: server.address.address,
          port: server.port,
        ),
      );
      addTearDown(transport.dispose);

      // Unauthorized handshake surfaces as typed ApiException.
      await expectLater(
        () => transport.connectRealtime(token: 'wrong-token'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.error.code, 'code', ApiErrorCodes.networkError),
        ),
      );

      // Valid handshake upgrades cleanly and exchanges typed frames.
      final socket = await transport.connectRealtime(token: 'valid-ws-token');
      addTearDown(socket.close);

      expect(seenPath, equals(realtimeEventsPath));
      expect(seenAuthHeader, equals('Bearer valid-ws-token'));

      final received = <RealtimeServerMessage>[];
      final sub = socket.messages.listen(received.add);
      addTearDown(sub.cancel);

      socket
        ..send(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.checklists, EventTopic.alerts],
          ),
        )
        ..send(PingMessage(timestampUtc: DateTime.utc(2026, 12, 9, 18, 29)));

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        received,
        equals(<RealtimeServerMessage>[
          const SubscribedMessage(
            topics: <EventTopic>[EventTopic.checklists, EventTopic.alerts],
          ),
          PongMessage(timestampUtc: DateTime.utc(2026, 12, 9, 18, 30)),
        ]),
      );
    });

    test(
        'uploadMedia applies image compression hook for images, bypasses it '
        'for PDFs, sends Station acting header when present, and '
        'fetchMediaMetadata/downloadMedia retrieve authorized content',
        () async {
      final seenRequests = <String>[];
      final rawImageBytes = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
      final compressedImageBytes = Uint8List.fromList(<int>[9, 8, 7]);
      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF\n'));
      var compressionCalls = 0;

      final now = DateTime.utc(2026, 12, 9, 21);
      final imageSummary = MediaObjectSummary(
        id: 'media-img-1',
        storageKey: 'media/2026/12/09/img-1.jpg',
        contentType: MediaContentType.jpeg,
        byteSize: compressedImageBytes.length,
        staffMemberId: 'staff-1',
        stationId: 'station-1',
        createdAtUtc: now,
        downloadUrl: '/api/v1/media/media-img-1/content',
      );
      final pdfSummary = MediaObjectSummary(
        id: 'media-pdf-1',
        storageKey: 'media/2026/12/09/doc-1.pdf',
        contentType: MediaContentType.pdf,
        byteSize: pdfBytes.length,
        staffMemberId: 'staff-1',
        createdAtUtc: now,
        downloadUrl: '/api/v1/media/media-pdf-1/content',
      );

      final client = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.method == 'POST' && request.url.path == mediaUploadPath) {
          final contentType = request.headers['content-type'];
          if (contentType == MediaContentType.jpeg.wireValue) {
            expect(request.headers['authorization'], 'Bearer khs_device-1');
            expect(
              request.headers[actingStaffTokenHeader],
              'acting-jwt-1',
            );
            expect(request.bodyBytes, equals(compressedImageBytes));
            return http.Response(
              jsonEncode(imageSummary.toJson()),
              HttpStatus.created,
            );
          }
          if (contentType == MediaContentType.pdf.wireValue) {
            expect(request.headers['authorization'], 'Bearer access-1');
            expect(
              request.headers.containsKey(actingStaffTokenHeader),
              isFalse,
            );
            expect(request.bodyBytes, equals(pdfBytes));
            return http.Response(
              jsonEncode(pdfSummary.toJson()),
              HttpStatus.created,
            );
          }
        }
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/media/media-img-1') {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          return http.Response(
            jsonEncode(imageSummary.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/media/media-img-1/content') {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          return http.Response.bytes(
            compressedImageBytes,
            HttpStatus.ok,
            headers: <String, String>{
              'content-type': MediaContentType.jpeg.wireValue,
            },
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/media/missing-id/content') {
          return http.Response(
            jsonEncode(
              const ApiErrorEnvelope(
                error: ApiError(
                  code: ApiErrorCodes.notFound,
                  message: 'Media object not found.',
                ),
              ).toJson(),
            ),
            HttpStatus.notFound,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
        imageCompressor: (input) async {
          compressionCalls += 1;
          return MediaUploadRequest(
            bytes: compressedImageBytes,
            contentType: MediaContentType.jpeg,
          );
        },
      );

      final uploadedImage = await transport.uploadMedia(
        token: 'khs_device-1',
        actingStaffToken: 'acting-jwt-1',
        request: MediaUploadRequest(
          bytes: rawImageBytes,
          contentType: MediaContentType.png,
        ),
      );
      expect(uploadedImage, equals(imageSummary));
      expect(compressionCalls, 1);

      // PDF upload bypasses image compressor completely.
      final uploadedPdf = await transport.uploadMedia(
        token: 'access-1',
        request: MediaUploadRequest(
          bytes: pdfBytes,
          contentType: MediaContentType.pdf,
        ),
      );
      expect(uploadedPdf, equals(pdfSummary));
      expect(compressionCalls, 1);

      final metadata = await transport.fetchMediaMetadata(
        token: 'khs_device-1',
        mediaId: 'media-img-1',
      );
      expect(metadata, equals(imageSummary));

      final downloaded = await transport.downloadMedia(
        token: 'khs_device-1',
        mediaId: 'media-img-1',
      );
      expect(
        downloaded,
        equals(
          DownloadedMedia(
            mediaId: 'media-img-1',
            contentType: MediaContentType.jpeg,
            bytes: compressedImageBytes,
          ),
        ),
      );

      await expectLater(
        () => transport.downloadMedia(
          token: 'khs_device-1',
          mediaId: 'missing-id',
        ),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 404)
              .having((e) => e.error.code, 'code', ApiErrorCodes.notFound),
        ),
      );

      expect(
        seenRequests,
        equals(<String>[
          'POST /api/v1/media',
          'POST /api/v1/media',
          'GET /api/v1/media/media-img-1',
          'GET /api/v1/media/media-img-1/content',
          'GET /api/v1/media/missing-id/content',
        ]),
      );
    });

    test(
        'staff admin CRUD and station update methods send GET/POST/PATCH '
        'requests with Bearer headers and typed payloads', () async {
      final seenRequests = <String>[];
      final now = DateTime.utc(2026, 12, 9, 14);
      final staff = StaffMemberSummary(
        id: 'staff-1',
        displayName: 'Sam Cook',
        roles: const <StaffRole>[StaffRole.cook],
        isActive: true,
        hasPassword: false,
        hasPin: true,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      final updatedStaff = StaffMemberSummary(
        id: 'staff-1',
        displayName: 'Sam Senior Cook',
        email: 'sam@restaurant.local',
        roles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
        isActive: true,
        hasPassword: true,
        hasPin: true,
        createdAtUtc: now,
        updatedAtUtc: now.add(const Duration(minutes: 5)),
      );
      final deactivatedStaff = StaffMemberSummary(
        id: 'staff-1',
        displayName: 'Sam Senior Cook',
        email: 'sam@restaurant.local',
        roles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
        isActive: false,
        hasPassword: true,
        hasPin: true,
        createdAtUtc: now,
        updatedAtUtc: now.add(const Duration(minutes: 10)),
      );
      final updatedStation = StationSummary(
        id: 'station-1',
        name: 'Line 2 Packaging',
        defaultView: StationDefaultView.packaging,
        idleTimeoutSeconds: 120,
        status: StationStatus.active,
        pairedAtUtc: now,
        createdAtUtc: now,
        updatedAtUtc: now.add(const Duration(minutes: 2)),
      );

      final client = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        expect(request.headers['authorization'], 'Bearer admin-token');
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/admin/staff') {
          return http.Response(
            jsonEncode(
              StaffMemberListResponse(staffMembers: <StaffMemberSummary>[staff])
                  .toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/staff') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['displayName'], 'Sam Cook');
          expect(body['pin'], '4829');
          return http.Response(
            jsonEncode(staff.toJson()),
            HttpStatus.created,
          );
        }
        if (request.method == 'PATCH' &&
            request.url.path == '/api/v1/admin/staff/staff-1') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['displayName'], 'Sam Senior Cook');
          expect(body['email'], 'sam@restaurant.local');
          return http.Response(
            jsonEncode(updatedStaff.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/staff/staff-1/reset_pin') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['pin'], '1357');
          return http.Response(
            jsonEncode(updatedStaff.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/staff/staff-1/reset_password') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['password'], 'new-password-123');
          return http.Response(
            jsonEncode(updatedStaff.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/staff/staff-1/deactivate') {
          return http.Response(
            jsonEncode(deactivatedStaff.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/admin/staff/staff-1/reactivate') {
          return http.Response(
            jsonEncode(updatedStaff.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'PATCH' &&
            request.url.path == '/api/v1/admin/stations/station-1') {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['name'], 'Line 2 Packaging');
          expect(body['defaultView'], 'packaging');
          expect(body['idleTimeoutSeconds'], 120);
          return http.Response(
            jsonEncode(updatedStation.toJson()),
            HttpStatus.ok,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      expect(
        await transport.listStaffMembers(accessToken: 'admin-token'),
        equals(<StaffMemberSummary>[staff]),
      );
      expect(
        await transport.createStaffMember(
          accessToken: 'admin-token',
          request: const CreateStaffMemberRequest(
            displayName: 'Sam Cook',
            roles: <StaffRole>[StaffRole.cook],
            pin: '4829',
          ),
        ),
        equals(staff),
      );
      expect(
        await transport.updateStaffMember(
          accessToken: 'admin-token',
          staffMemberId: 'staff-1',
          request: const UpdateStaffMemberRequest(
            displayName: 'Sam Senior Cook',
            email: 'sam@restaurant.local',
            roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
          ),
        ),
        equals(updatedStaff),
      );
      expect(
        await transport.resetStaffPin(
          accessToken: 'admin-token',
          staffMemberId: 'staff-1',
          request: const ResetStaffPinRequest(pin: '1357'),
        ),
        equals(updatedStaff),
      );
      expect(
        await transport.resetStaffPassword(
          accessToken: 'admin-token',
          staffMemberId: 'staff-1',
          request: const ResetStaffPasswordRequest(
            password: 'new-password-123',
          ),
        ),
        equals(updatedStaff),
      );
      expect(
        await transport.deactivateStaffMember(
          accessToken: 'admin-token',
          staffMemberId: 'staff-1',
        ),
        equals(deactivatedStaff),
      );
      expect(
        await transport.reactivateStaffMember(
          accessToken: 'admin-token',
          staffMemberId: 'staff-1',
        ),
        equals(updatedStaff),
      );
      expect(
        await transport.updateStation(
          accessToken: 'admin-token',
          stationId: 'station-1',
          request: const UpdateStationRequest(
            name: 'Line 2 Packaging',
            defaultView: StationDefaultView.packaging,
            idleTimeoutSeconds: 120,
          ),
        ),
        equals(updatedStation),
      );

      expect(
        seenRequests,
        equals(<String>[
          'GET /api/v1/admin/staff',
          'POST /api/v1/admin/staff',
          'PATCH /api/v1/admin/staff/staff-1',
          'POST /api/v1/admin/staff/staff-1/reset_pin',
          'POST /api/v1/admin/staff/staff-1/reset_password',
          'POST /api/v1/admin/staff/staff-1/deactivate',
          'POST /api/v1/admin/staff/staff-1/reactivate',
          'PATCH /api/v1/admin/stations/station-1',
        ]),
      );
    });

    test(
        'checklist template methods call /api/v1/checklists/templates '
        'endpoints with expected HTTP verbs, query params, and payloads',
        () async {
      final seenRequests = <String>[];
      final now = DateTime.utc(2026, 12, 9, 14);
      final v1 = ChecklistTemplate(
        id: 'tpl-1',
        title: 'Opening Kitchen',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        scheduleType: ChecklistScheduleType.daily,
        openTime: '06:30',
        dueTime: '09:00',
        version: 1,
        isActive: true,
        items: const <ChecklistTemplateItem>[
          ChecklistTemplateItem(
            id: 'item-1',
            sortOrder: 0,
            label: 'Cooler temp',
            itemType: ChecklistItemType.measurement,
            measurementUnit: '°C',
            minValue: 0,
            maxValue: 4,
            photoRequirement: ChecklistPhotoRequirement.required,
            isRequired: true,
          ),
        ],
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      final v2 = ChecklistTemplate(
        id: 'tpl-1',
        title: 'Opening Kitchen v2',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        scheduleType: ChecklistScheduleType.daily,
        openTime: '06:30',
        dueTime: '09:00',
        version: 2,
        isActive: true,
        items: v1.items,
        createdAtUtc: now,
        updatedAtUtc: now.add(const Duration(minutes: 5)),
      );
      final archived = ChecklistTemplate(
        id: 'tpl-1',
        title: 'Opening Kitchen v2',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        scheduleType: ChecklistScheduleType.daily,
        openTime: '06:30',
        dueTime: '09:00',
        version: 2,
        isActive: false,
        items: v1.items,
        createdAtUtc: now,
        updatedAtUtc: now.add(const Duration(minutes: 10)),
      );

      final client = MockClient((request) async {
        final querySuffix = request.url.hasQuery ? '?${request.url.query}' : '';
        seenRequests.add('${request.method} ${request.url.path}$querySuffix');
        expect(request.headers['authorization'], 'Bearer admin-token');

        if (request.method == 'POST' &&
            request.url.path == checklistTemplatesPath) {
          return http.Response(jsonEncode(v1.toJson()), HttpStatus.created);
        }
        if (request.method == 'GET' &&
            request.url.path == checklistTemplatesPath) {
          return http.Response(
            jsonEncode(
              ChecklistTemplateListResponse(
                templates: <ChecklistTemplate>[v1],
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == checklistTemplatePath('tpl-1')) {
          return http.Response(jsonEncode(v1.toJson()), HttpStatus.ok);
        }
        if (request.method == 'PUT' &&
            request.url.path == checklistTemplatePath('tpl-1')) {
          return http.Response(jsonEncode(v2.toJson()), HttpStatus.ok);
        }
        if (request.method == 'POST' &&
            request.url.path == checklistTemplateDeactivatePath('tpl-1')) {
          return http.Response(jsonEncode(archived.toJson()), HttpStatus.ok);
        }
        if (request.method == 'POST' &&
            request.url.path == checklistTemplateReactivatePath('tpl-1')) {
          return http.Response(jsonEncode(v2.toJson()), HttpStatus.ok);
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final created = await transport.createChecklistTemplate(
        accessToken: 'admin-token',
        request: CreateChecklistTemplateRequest(
          title: 'Opening Kitchen',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.daily,
          openTime: '06:30',
          dueTime: '09:00',
          items: <ChecklistTemplateItemInput>[v1.items.first.toInput()],
        ),
      );
      expect(created, equals(v1));

      final listedAll = await transport.listChecklistTemplates(
        token: 'admin-token',
        includeInactive: true,
      );
      expect(listedAll, equals(<ChecklistTemplate>[v1]));

      final fetched = await transport.fetchChecklistTemplate(
        token: 'admin-token',
        templateId: 'tpl-1',
      );
      expect(fetched, equals(v1));

      final updated = await transport.updateChecklistTemplate(
        accessToken: 'admin-token',
        templateId: 'tpl-1',
        request: UpdateChecklistTemplateRequest(
          title: 'Opening Kitchen v2',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.daily,
          openTime: '06:30',
          dueTime: '09:00',
          items: <ChecklistTemplateItemInput>[v1.items.first.toInput()],
        ),
      );
      expect(updated.version, 2);

      final deactivated = await transport.deactivateChecklistTemplate(
        accessToken: 'admin-token',
        templateId: 'tpl-1',
      );
      expect(deactivated.isActive, isFalse);

      final reactivated = await transport.reactivateChecklistTemplate(
        accessToken: 'admin-token',
        templateId: 'tpl-1',
      );
      expect(reactivated.isActive, isTrue);

      expect(
        seenRequests,
        equals(<String>[
          'POST /api/v1/checklists/templates',
          'GET /api/v1/checklists/templates?includeInactive=true',
          'GET /api/v1/checklists/templates/tpl-1',
          'PUT /api/v1/checklists/templates/tpl-1',
          'POST /api/v1/checklists/templates/tpl-1/deactivate',
          'POST /api/v1/checklists/templates/tpl-1/reactivate',
        ]),
      );
    });

    test(
        'checklist run methods call /api/v1/checklists/runs endpoints with '
        'optional date query and optional X-Acting-Staff-Token header',
        () async {
      final seenRequests = <String>[];
      final now = DateTime.utc(2026, 7, 6, 14);
      final summary = ChecklistRunSummary(
        id: 'run-1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Sanitation Sweep',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        runType: ChecklistRunType.adHoc,
        scheduledDate: '2026-07-06',
        status: ChecklistRunStatus.open,
        openedAtUtc: now,
        dueAtUtc: now.add(const Duration(minutes: 30)),
        startedByStaffMemberId: 'staff-cook-1',
        startedByStaffMemberName: 'Sam Cook',
        startedAtStationId: 'station-1',
        totalItemsCount: 1,
        requiredItemsCount: 1,
        resolvedRequiredItemsCount: 0,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      const item = ChecklistRunItem(
        id: 'run-item-1',
        runId: 'run-1',
        templateItemId: 'tpl-item-1',
        sortOrder: 0,
        label: 'Wipe cutting boards',
        itemType: ChecklistItemType.checkbox,
        photoRequirement: ChecklistPhotoRequirement.none,
        isRequired: true,
        state: ChecklistRunItemState.pending,
        isOutOfRange: false,
      );
      final detail = ChecklistRunDetail(
        run: summary,
        items: const <ChecklistRunItem>[item],
      );
      final listResponse = ChecklistRunListResponse(
        date: '2026-07-05',
        todayDate: '2026-07-06',
        bistroTimezone: 'America/Winnipeg',
        runs: <ChecklistRunSummary>[summary],
      );

      final client = MockClient((request) async {
        final querySuffix = request.url.hasQuery ? '?${request.url.query}' : '';
        seenRequests.add('${request.method} ${request.url.path}$querySuffix');
        if (request.method == 'GET' && request.url.path == checklistRunsPath) {
          expect(request.headers['authorization'], 'Bearer manager-token');
          return http.Response(
            jsonEncode(listResponse.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == checklistRunPath('run-1')) {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          return http.Response(
            jsonEncode(detail.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' && request.url.path == checklistRunsPath) {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          expect(
            request.headers[actingStaffTokenHeader],
            'acting-jwt-1',
          );
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['templateId'], 'tpl-1');
          expect(body['dueAtUtc'], '2026-07-06T14:30:00.000Z');
          return http.Response(
            jsonEncode(detail.toJson()),
            HttpStatus.created,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final listedToday = await transport.listChecklistRuns(
        token: 'manager-token',
      );
      expect(listedToday, equals(listResponse));

      final listedPrior = await transport.listChecklistRuns(
        token: 'manager-token',
        date: '2026-07-05',
      );
      expect(listedPrior.date, equals('2026-07-05'));

      final fetched = await transport.fetchChecklistRun(
        token: 'khs_device-1',
        runId: 'run-1',
      );
      expect(fetched, equals(detail));

      final started = await transport.startAdHocChecklistRun(
        token: 'khs_device-1',
        actingStaffToken: 'acting-jwt-1',
        request: StartAdHocChecklistRunRequest(
          templateId: 'tpl-1',
          dueAtUtc: now.add(const Duration(minutes: 30)),
        ),
      );
      expect(started, equals(detail));

      expect(
        seenRequests,
        equals(<String>[
          'GET /api/v1/checklists/runs',
          'GET /api/v1/checklists/runs?date=2026-07-05',
          'GET /api/v1/checklists/runs/run-1',
          'POST /api/v1/checklists/runs',
        ]),
      );
    });

    test(
        'updateChecklistRunItem sends PATCH with X-Acting-Staff-Token and '
        'fetchChecklistRunEvents sends GET with optional itemId filter',
        () async {
      final seenRequests = <String>[];
      final now = DateTime.utc(2026, 7, 6, 14, 15);
      final updatedSummary = ChecklistRunSummary(
        id: 'run-1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Opening Kitchen',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        runType: ChecklistRunType.scheduled,
        scheduledDate: '2026-07-06',
        status: ChecklistRunStatus.completed,
        openedAtUtc: DateTime.utc(2026, 7, 6, 13),
        completedAtUtc: now,
        totalItemsCount: 1,
        requiredItemsCount: 1,
        resolvedRequiredItemsCount: 1,
        createdAtUtc: DateTime.utc(2026, 7, 6, 13),
        updatedAtUtc: now,
      );
      final updatedItem = ChecklistRunItem(
        id: 'item-1',
        runId: 'run-1',
        sortOrder: 0,
        label: 'Walk-in cooler temp',
        itemType: ChecklistItemType.measurement,
        measurementUnit: '°C',
        minValue: 0,
        maxValue: 4,
        photoRequirement: ChecklistPhotoRequirement.none,
        isRequired: true,
        state: ChecklistRunItemState.measured,
        measurementValue: 9,
        isOutOfRange: true,
        note: 'Door seal loose',
        updatedByStaffMemberId: 'staff-1',
        updatedByStaffMemberName: 'Sam Cook',
        updatedAtStationId: 'station-1',
        updatedAtStationName: 'Main Kitchen',
        updatedAtUtc: now,
      );
      final updatedDetail = ChecklistRunDetail(
        run: updatedSummary,
        items: <ChecklistRunItem>[updatedItem],
      );
      final auditEvent = ChecklistItemEvent(
        id: 'evt-1',
        runId: 'run-1',
        runItemId: 'item-1',
        itemLabel: 'Walk-in cooler temp',
        eventType: ChecklistItemEventType.stateChanged,
        previousState: ChecklistRunItemState.pending,
        newState: ChecklistRunItemState.measured,
        newMeasurementValue: 9,
        measurementUnit: '°C',
        note: 'Door seal loose',
        staffMemberId: 'staff-1',
        staffMemberName: 'Sam Cook',
        stationId: 'station-1',
        stationName: 'Main Kitchen',
        occurredAtUtc: now,
      );

      final client = MockClient((request) async {
        final querySuffix = request.url.hasQuery ? '?${request.url.query}' : '';
        seenRequests.add('${request.method} ${request.url.path}$querySuffix');
        if (request.method == 'PATCH' &&
            request.url.path == checklistRunItemPath('run-1', 'item-1')) {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          expect(request.headers[actingStaffTokenHeader], 'acting-jwt-1');
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['state'], 'measured');
          expect(body['measurementValue'], 9.0);
          expect(body['note'], 'Door seal loose');
          return http.Response(
            jsonEncode(updatedDetail.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == checklistRunEventsPath('run-1')) {
          expect(request.headers['authorization'], 'Bearer manager-token');
          return http.Response(
            jsonEncode(
              ChecklistItemEventListResponse(
                runId: 'run-1',
                events: <ChecklistItemEvent>[auditEvent],
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final result = await transport.updateChecklistRunItem(
        token: 'khs_device-1',
        actingStaffToken: 'acting-jwt-1',
        runId: 'run-1',
        itemId: 'item-1',
        request: const UpdateChecklistRunItemRequest(
          state: ChecklistRunItemState.measured,
          measurementValue: 9,
          note: 'Door seal loose',
        ),
      );
      expect(result, equals(updatedDetail));

      final allEvents = await transport.fetchChecklistRunEvents(
        token: 'manager-token',
        runId: 'run-1',
      );
      expect(allEvents, equals(<ChecklistItemEvent>[auditEvent]));

      final filteredEvents = await transport.fetchChecklistRunEvents(
        token: 'manager-token',
        runId: 'run-1',
        itemId: 'item-1',
      );
      expect(filteredEvents, equals(<ChecklistItemEvent>[auditEvent]));

      expect(
        seenRequests,
        equals(<String>[
          'PATCH /api/v1/checklists/runs/run-1/items/item-1',
          'GET /api/v1/checklists/runs/run-1/events',
          'GET /api/v1/checklists/runs/run-1/events?itemId=item-1',
        ]),
      );
    });

    test(
        'listChecklistRunItemPhotos, attachChecklistRunItemPhoto, and '
        'removeChecklistRunItemPhoto wire paths, methods, and Station acting '
        'headers', () async {
      final seenRequests = <String>[];
      final now = DateTime.utc(2026, 7, 6, 14, 30);
      final photo = ChecklistRunItemPhoto(
        id: 'photo-1',
        runItemId: 'item-1',
        mediaObjectId: 'media-1',
        contentType: MediaContentType.png,
        byteSize: 128,
        downloadUrl: mediaContentPath('media-1'),
        attachedByStaffMemberId: 'staff-1',
        attachedByStaffMemberName: 'Sam Cook',
        attachedAtStationId: 'station-1',
        attachedAtStationName: 'Main Kitchen',
        attachedAtUtc: now,
      );
      final summary = ChecklistRunSummary(
        id: 'run-1',
        templateId: 'tpl-1',
        templateVersion: 1,
        title: 'Opening Kitchen',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        runType: ChecklistRunType.scheduled,
        scheduledDate: '2026-07-06',
        status: ChecklistRunStatus.open,
        openedAtUtc: DateTime.utc(2026, 7, 6, 13),
        totalItemsCount: 1,
        requiredItemsCount: 1,
        resolvedRequiredItemsCount: 0,
        createdAtUtc: DateTime.utc(2026, 7, 6, 13),
        updatedAtUtc: now,
      );
      final detailWithPhoto = ChecklistRunDetail(
        run: summary,
        items: <ChecklistRunItem>[
          ChecklistRunItem(
            id: 'item-1',
            runId: 'run-1',
            sortOrder: 0,
            label: 'Clean grill hood',
            itemType: ChecklistItemType.checkbox,
            photoRequirement: ChecklistPhotoRequirement.required,
            isRequired: true,
            state: ChecklistRunItemState.pending,
            isOutOfRange: false,
            photos: <ChecklistRunItemPhoto>[photo],
          ),
        ],
      );
      final detailWithoutPhoto = ChecklistRunDetail(
        run: summary,
        items: const <ChecklistRunItem>[
          ChecklistRunItem(
            id: 'item-1',
            runId: 'run-1',
            sortOrder: 0,
            label: 'Clean grill hood',
            itemType: ChecklistItemType.checkbox,
            photoRequirement: ChecklistPhotoRequirement.required,
            isRequired: true,
            state: ChecklistRunItemState.pending,
            isOutOfRange: false,
          ),
        ],
      );

      final client = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.method == 'POST' &&
            request.url.path == checklistRunItemPhotosPath('run-1', 'item-1')) {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          expect(request.headers[actingStaffTokenHeader], 'acting-jwt-1');
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['mediaObjectId'], 'media-1');
          return http.Response(
            jsonEncode(detailWithPhoto.toJson()),
            HttpStatus.created,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == checklistRunItemPhotosPath('run-1', 'item-1')) {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          return http.Response(
            jsonEncode(
              ChecklistRunItemPhotoListResponse(
                runId: 'run-1',
                itemId: 'item-1',
                photos: <ChecklistRunItemPhoto>[photo],
              ).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'DELETE' &&
            request.url.path ==
                checklistRunItemPhotoPath('run-1', 'item-1', 'photo-1')) {
          expect(request.headers['authorization'], 'Bearer khs_device-1');
          expect(request.headers[actingStaffTokenHeader], 'acting-jwt-1');
          return http.Response(
            jsonEncode(detailWithoutPhoto.toJson()),
            HttpStatus.ok,
          );
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final attached = await transport.attachChecklistRunItemPhoto(
        token: 'khs_device-1',
        actingStaffToken: 'acting-jwt-1',
        runId: 'run-1',
        itemId: 'item-1',
        request: const AttachChecklistRunItemPhotoRequest(
          mediaObjectId: 'media-1',
        ),
      );
      expect(attached, equals(detailWithPhoto));

      final listed = await transport.listChecklistRunItemPhotos(
        token: 'khs_device-1',
        runId: 'run-1',
        itemId: 'item-1',
      );
      expect(listed, equals(<ChecklistRunItemPhoto>[photo]));

      final removed = await transport.removeChecklistRunItemPhoto(
        token: 'khs_device-1',
        actingStaffToken: 'acting-jwt-1',
        runId: 'run-1',
        itemId: 'item-1',
        photoId: 'photo-1',
      );
      expect(removed, equals(detailWithoutPhoto));

      expect(
        seenRequests,
        equals(<String>[
          'POST /api/v1/checklists/runs/run-1/items/item-1/photos',
          'GET /api/v1/checklists/runs/run-1/items/item-1/photos',
          'DELETE /api/v1/checklists/runs/run-1/items/item-1/photos/photo-1',
        ]),
      );

      transport.dispose();
    });

    test('calls Menu Item catalog CRUD, archive, and reactivate endpoints',
        () async {
      final now = DateTime.utc(2026, 12, 17, 14);
      const rule = PackRule(
        id: 'rule-1',
        sortOrder: 0,
        componentName: 'Cutlery Set',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.weightPerUnit,
        weightPerUnit: 18,
        unitLabel: 'g',
      );
      final menuItem = MenuItem(
        id: 'item-1',
        name: 'Bison Stew Buffet',
        skuOrInvoiceCode: 'CAT-BISON-01',
        category: 'Hot Entrees',
        defaultColdLeadMinutes: 50,
        defaultHotLeadMinutes: 25,
        isActive: true,
        packRules: const <PackRule>[rule],
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      final archivedItem = MenuItem(
        id: 'item-1',
        name: 'Bison Stew Buffet',
        skuOrInvoiceCode: 'CAT-BISON-01',
        category: 'Hot Entrees',
        defaultColdLeadMinutes: 50,
        defaultHotLeadMinutes: 25,
        isActive: false,
        packRules: const <PackRule>[rule],
        createdAtUtc: now,
        updatedAtUtc: now,
      );

      final seenRequests = <String>[];
      final client = MockClient((request) async {
        final query = request.url.query.isEmpty ? '' : '?${request.url.query}';
        seenRequests.add('${request.method} ${request.url.path}$query');
        expect(request.headers['authorization'], 'Bearer admin-token');
        if (request.method == 'POST' && request.url.path == menuItemsPath) {
          return http.Response(
            jsonEncode(menuItem.toJson()),
            HttpStatus.created,
          );
        }
        if (request.method == 'GET' && request.url.path == menuItemsPath) {
          return http.Response(
            jsonEncode(
              MenuItemListResponse(menuItems: <MenuItem>[menuItem]).toJson(),
            ),
            HttpStatus.ok,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == menuItemPath('item-1')) {
          return http.Response(jsonEncode(menuItem.toJson()), HttpStatus.ok);
        }
        if (request.method == 'PUT' &&
            request.url.path == menuItemPath('item-1')) {
          return http.Response(jsonEncode(menuItem.toJson()), HttpStatus.ok);
        }
        if (request.method == 'POST' &&
            request.url.path == menuItemDeactivatePath('item-1')) {
          return http.Response(
            jsonEncode(archivedItem.toJson()),
            HttpStatus.ok,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == menuItemReactivatePath('item-1')) {
          return http.Response(jsonEncode(menuItem.toJson()), HttpStatus.ok);
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final created = await transport.createMenuItem(
        accessToken: 'admin-token',
        request: CreateMenuItemRequest(
          name: menuItem.name,
          skuOrInvoiceCode: menuItem.skuOrInvoiceCode,
          category: menuItem.category,
          defaultColdLeadMinutes: menuItem.defaultColdLeadMinutes,
          defaultHotLeadMinutes: menuItem.defaultHotLeadMinutes,
          packRules: <PackRuleInput>[rule.toInput()],
        ),
      );
      expect(created, equals(menuItem));

      final listed = await transport.listMenuItems(
        accessToken: 'admin-token',
        includeInactive: true,
      );
      expect(listed, equals(<MenuItem>[menuItem]));

      final fetched = await transport.fetchMenuItem(
        accessToken: 'admin-token',
        menuItemId: 'item-1',
      );
      expect(fetched, equals(menuItem));

      final updated = await transport.updateMenuItem(
        accessToken: 'admin-token',
        menuItemId: 'item-1',
        request: UpdateMenuItemRequest(
          name: menuItem.name,
          packRules: <PackRuleInput>[rule.toInput()],
        ),
      );
      expect(updated, equals(menuItem));

      final archived = await transport.deactivateMenuItem(
        accessToken: 'admin-token',
        menuItemId: 'item-1',
      );
      expect(archived.isActive, isFalse);

      final reactivated = await transport.reactivateMenuItem(
        accessToken: 'admin-token',
        menuItemId: 'item-1',
      );
      expect(reactivated.isActive, isTrue);

      expect(
        seenRequests,
        equals(<String>[
          'POST /api/v1/catering/menu_items',
          'GET /api/v1/catering/menu_items?includeInactive=true',
          'GET /api/v1/catering/menu_items/item-1',
          'PUT /api/v1/catering/menu_items/item-1',
          'POST /api/v1/catering/menu_items/item-1/deactivate',
          'POST /api/v1/catering/menu_items/item-1/reactivate',
        ]),
      );

      transport.dispose();
    });

    test('forceCloseTrip sends POST to tripForceClosePath with payload',
        () async {
      final now = DateTime.utc(2026, 12, 23, 18);
      final closedTrip = Trip(
        id: 'trip-1',
        vehicleId: 'veh-1',
        vehicleName: 'Sprinter 1',
        vehicleLicensePlate: 'KH-101',
        vehicleStatus: VehicleStatus.parked,
        vehicleCurrentOdometer: 12100,
        driverStaffId: 'driver-1',
        driverName: 'Alex Driver',
        purpose: TripPurpose.cateringDelivery,
        stage: TripStage.forceClosed,
        startOdometer: 12050,
        endOdometer: 12100,
        lastRecordedOdometer: 12100,
        forceClosedAtUtc: now,
        forceClosedByStaffId: 'mgr-1',
        forceClosedByStaffName: 'Jordan Manager',
        forceCloseNote: 'Reconciled by manager',
        stops: const <TripStop>[],
        createdAtUtc: now,
        updatedAtUtc: now,
      );

      String? seenRequest;
      final client = MockClient((request) async {
        seenRequest = '${request.method} ${request.url.path}';
        expect(request.headers['authorization'], 'Bearer mgr-token');
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expect(body['forceCloseNote'], 'Reconciled by manager');
        expect(body['endOdometer'], 12100);
        return http.Response(jsonEncode(closedTrip.toJson()), HttpStatus.ok);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final result = await transport.forceCloseTrip(
        accessToken: 'mgr-token',
        tripId: 'trip-1',
        request: const ForceCloseTripRequest(
          forceCloseNote: 'Reconciled by manager',
          endOdometer: 12100,
          stopDispositions: <ForceCloseStopDispositionInput>[
            ForceCloseStopDispositionInput(
              stopId: 'stop-1',
              disposition: ForceCloseStopDisposition.returnToPacked,
            ),
          ],
        ),
      );
      expect(result, equals(closedTrip));
      expect(seenRequest, 'POST /api/v1/trips/trip-1/force_close');

      transport.dispose();
    });

    test(
        'Sprint 4: forwards optional idempotencyKey header on queueable '
        'operational mutations and omits it when null or blank', () async {
      final now = DateTime.utc(2026, 12, 23, 18);
      final seenHeaders = <String, String?>{};

      final sampleRun = ChecklistRunDetail(
        run: ChecklistRunSummary(
          id: 'run-1',
          templateId: 'tpl-1',
          templateVersion: 1,
          title: 'Opening Checklist',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          runType: ChecklistRunType.scheduled,
          scheduledDate: '2026-12-23',
          status: ChecklistRunStatus.open,
          openedAtUtc: now,
          totalItemsCount: 1,
          requiredItemsCount: 1,
          resolvedRequiredItemsCount: 1,
          createdAtUtc: now,
          updatedAtUtc: now,
        ),
        items: const <ChecklistRunItem>[],
      );

      final sampleOrder = CateringOrderDetail(
        order: CateringOrderSummary(
          id: 'order-1',
          orderNumber: 'CAT-100',
          status: CateringOrderStatus.inPrep,
          clientName: 'Acme Corp',
          fulfillmentType: FulfillmentType.delivery,
          handoffAtUtc: now,
          coldReadyTargetAtUtc: now,
          hotReadyTargetAtUtc: now,
          lineCount: 1,
          packItemCount: 1,
          createdAtUtc: now,
          updatedAtUtc: now,
        ),
        lines: const <CateringOrderLine>[],
        packItems: const <PackItem>[],
      );

      final sampleTrip = Trip(
        id: 'trip-1',
        vehicleId: 'veh-1',
        vehicleName: 'Sprinter 1',
        vehicleLicensePlate: 'KH-101',
        vehicleStatus: VehicleStatus.inTransit,
        vehicleCurrentOdometer: 12050,
        driverStaffId: 'driver-1',
        driverName: 'Alex Driver',
        purpose: TripPurpose.cateringDelivery,
        stage: TripStage.enRoute,
        startOdometer: 12050,
        lastRecordedOdometer: 12050,
        stops: const <TripStop>[],
        createdAtUtc: now,
        updatedAtUtc: now,
      );

      final client = MockClient((request) async {
        final key = '${request.method} ${request.url.path}';
        seenHeaders[key] = request.headers[idempotencyKeyHeader];
        if (request.url.path.startsWith('/api/v1/checklists/runs/')) {
          return http.Response(jsonEncode(sampleRun.toJson()), HttpStatus.ok);
        }
        if (request.url.path.startsWith('/api/v1/catering/orders/')) {
          return http.Response(jsonEncode(sampleOrder.toJson()), HttpStatus.ok);
        }
        if (request.url.path.startsWith('/api/v1/trips')) {
          return http.Response(jsonEncode(sampleTrip.toJson()), HttpStatus.ok);
        }
        return http.Response('not found', HttpStatus.notFound);
      });

      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      await transport.updateChecklistRunItem(
        token: 'tok',
        runId: 'run-1',
        itemId: 'item-1',
        request: const UpdateChecklistRunItemRequest(
          state: ChecklistRunItemState.checked,
        ),
        idempotencyKey: 'idem-checklist-1',
      );
      await transport.resolvePackItem(
        token: 'tok',
        orderId: 'order-1',
        packItemId: 'pack-1',
        request: const ResolvePackItemRequest(
          status: PackItemStatus.packed,
        ),
        idempotencyKey: 'idem-pack-1',
      );
      await transport.acknowledgeRemovedPackItem(
        token: 'tok',
        orderId: 'order-1',
        packItemId: 'pack-2',
        idempotencyKey: 'idem-ack-1',
      );
      await transport.markOrderPacked(
        token: 'tok',
        orderId: 'order-1',
        request: const MarkOrderPackedRequest(containerCount: 2),
        idempotencyKey: 'idem-packed-1',
      );
      await transport.recordClientPickup(
        token: 'tok',
        orderId: 'order-1',
        request: const RecordClientPickupRequest(recipientName: 'Jamie'),
        idempotencyKey: 'idem-pickup-1',
      );
      await transport.updateKitchenReadiness(
        token: 'tok',
        orderId: 'order-1',
        request: const UpdateKitchenReadinessRequest(
          zone: KitchenReadinessZone.cold,
          action: KitchenReadinessAction.markReady,
        ),
        idempotencyKey: 'idem-kitchen-1',
      );
      await transport.startDeliveryTrip(
        accessToken: 'tok',
        request: const StartDeliveryTripRequest(
          vehicleId: 'veh-1',
          stops: <TripStopInput>[],
          orderLoads: <DriverOrderLoadInput>[],
          startOdometer: 12050,
          conditionCheck: TripConditionCheckInput.passed(),
        ),
        idempotencyKey: 'idem-trip-delivery-1',
      );
      await transport.startAssignedTrip(
        accessToken: 'tok',
        tripId: 'trip-1',
        request: const StartAssignedTripRequest(
          orderLoads: <DriverOrderLoadInput>[],
          startOdometer: 12050,
          conditionCheck: TripConditionCheckInput.passed(),
        ),
        idempotencyKey: 'idem-trip-start-1',
      );
      await transport.updateTripStop(
        accessToken: 'tok',
        tripId: 'trip-1',
        stopId: 'stop-1',
        request: const UpdateTripStopRequest(
          stage: TripStopStage.arrived,
          arrivalOdometer: 12060,
        ),
        idempotencyKey: 'idem-trip-stop-1',
      );
      await transport.startNonDeliveryTrip(
        accessToken: 'tok',
        request: const StartNonDeliveryTripRequest(
          vehicleId: 'veh-1',
          purpose: TripPurpose.supplyRun,
          purposeNote: 'Produce pickup',
          startOdometer: 12060,
          conditionCheck: TripConditionCheckInput.passed(),
        ),
        idempotencyKey: 'idem-trip-nondelivery-1',
      );
      await transport.parkTrip(
        accessToken: 'tok',
        tripId: 'trip-1',
        request: const ParkTripRequest(
          endOdometer: 12080,
          conditionCheck: TripConditionCheckInput.passed(),
        ),
        idempotencyKey: '   ',
      );

      expect(
        seenHeaders['PATCH ${checklistRunItemPath('run-1', 'item-1')}'],
        'idem-checklist-1',
      );
      expect(
        seenHeaders['PATCH ${cateringOrderPackItemPath('order-1', 'pack-1')}'],
        'idem-pack-1',
      );
      final ackRemovalPath =
          cateringOrderPackItemAcknowledgeRemovalPath('order-1', 'pack-2');
      expect(
        seenHeaders['POST $ackRemovalPath'],
        'idem-ack-1',
      );
      expect(
        seenHeaders['POST ${cateringOrderPackPath('order-1')}'],
        'idem-packed-1',
      );
      expect(
        seenHeaders['POST ${cateringOrderClientPickupPath('order-1')}'],
        'idem-pickup-1',
      );
      expect(
        seenHeaders['POST ${cateringOrderKitchenReadinessPath('order-1')}'],
        'idem-kitchen-1',
      );
      expect(
        seenHeaders['POST $tripDeliveryPath'],
        'idem-trip-delivery-1',
      );
      expect(
        seenHeaders['POST ${tripStartPath('trip-1')}'],
        'idem-trip-start-1',
      );
      expect(
        seenHeaders['PATCH ${tripStopPath('trip-1', 'stop-1')}'],
        'idem-trip-stop-1',
      );
      expect(
        seenHeaders['POST $tripNonDeliveryPath'],
        'idem-trip-nondelivery-1',
      );
      expect(
        seenHeaders['POST ${tripParkPath('trip-1')}'],
        isNull,
      );

      transport.dispose();
    });

    test('Sprint 4: uploadMedia invokes optional onProgress callback',
        () async {
      final now = DateTime.utc(2026, 12, 23, 18);
      final summary = MediaObjectSummary(
        id: 'media-1',
        storageKey: 'media/media-1.png',
        contentType: MediaContentType.png,
        byteSize: 4,
        staffMemberId: 'staff-1',
        createdAtUtc: now,
        downloadUrl: '/api/v1/media/media-1/content',
      );
      final client = MockClient((request) async {
        return http.Response(jsonEncode(summary.toJson()), HttpStatus.created);
      });
      final transport = HttpKitchenHeroTransport(
        baseUrl: Uri.parse('http://localhost:8080'),
        httpClient: client,
      );

      final progressEvents = <double>[];
      final result = await transport.uploadMedia(
        token: 'tok',
        request: MediaUploadRequest(
          bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
          contentType: MediaContentType.png,
        ),
        onProgress: progressEvents.add,
      );

      expect(result, equals(summary));
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.first, greaterThanOrEqualTo(0.0));
      expect(progressEvents.last, equals(1.0));

      transport.dispose();
    });

    test(
      'Ticket 06: uploadMedia streams chunks and emits intermediate byte '
      'progress fractions before completion',
      () async {
        final now = DateTime.utc(2026, 12, 27, 12);
        final payload = Uint8List.fromList(
          List<int>.generate(40 * 1024, (i) => i % 256),
        );
        final summary = MediaObjectSummary(
          id: 'media-chunked-1',
          storageKey: 'media/media-chunked-1.jpg',
          contentType: MediaContentType.jpeg,
          byteSize: payload.length,
          staffMemberId: 'staff-1',
          createdAtUtc: now,
          downloadUrl: '/api/v1/media/media-chunked-1/content',
        );

        Uint8List? receivedBytes;
        String? receivedContentType;
        final client = MockClient((request) async {
          receivedBytes = request.bodyBytes;
          receivedContentType = request.headers['content-type'];
          return http.Response(
            jsonEncode(summary.toJson()),
            HttpStatus.created,
          );
        });
        final transport = HttpKitchenHeroTransport(
          baseUrl: Uri.parse('http://localhost:8080'),
          httpClient: client,
        );

        final progressEvents = <double>[];
        final result = await transport.uploadMedia(
          token: 'tok',
          request: MediaUploadRequest(
            bytes: payload,
            contentType: MediaContentType.jpeg,
          ),
          onProgress: progressEvents.add,
        );

        expect(result, equals(summary));
        expect(receivedBytes, equals(payload));
        expect(receivedContentType, MediaContentType.jpeg.wireValue);
        // Must report at least one strictly intermediate progress fraction.
        expect(
          progressEvents.any((f) => f > 0.0 && f < 1.0),
          isTrue,
          reason: 'Expected intermediate chunk progress in $progressEvents',
        );
        expect(progressEvents.last, equals(1.0));
        // Progress must be monotonically non-decreasing.
        for (var i = 1; i < progressEvents.length; i++) {
          expect(
            progressEvents[i],
            greaterThanOrEqualTo(progressEvents[i - 1]),
          );
        }

        transport.dispose();
      },
    );
  });
}
