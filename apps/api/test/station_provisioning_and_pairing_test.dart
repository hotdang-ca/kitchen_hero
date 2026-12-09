import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

Future<AuthSession> _loginAdmin(ApiTestHarness harness) async {
  final authConfig = harness.dependencies.config.auth;
  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/auth/login'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(
        email: authConfig.bootstrapAdminEmail,
        password: authConfig.bootstrapAdminPassword,
      ).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok);
  return AuthSession.fromJson(jsonDecode(resp.body) as Map<String, Object?>);
}

Future<AuthSession> _insertAndLoginStaff(
  ApiTestHarness harness, {
  required String displayName,
  required String email,
  required String password,
  required List<StaffRole> roles,
}) async {
  final now = harness.clock.nowUtc();
  final hash = harness.dependencies.passwordHasher.hash(password);
  final inserted = await harness.dependencies.pool.execute(
    Sql.named('''
      INSERT INTO staff_members (
        display_name,
        email,
        password_hash,
        is_active,
        created_at,
        updated_at
      )
      VALUES (
        @displayName,
        @email,
        @passwordHash,
        TRUE,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'email': email.toLowerCase(),
      'passwordHash': hash,
      'createdAt': now,
      'updatedAt': now,
    },
  );
  final staffId = inserted.first[0]! as String;
  for (final role in roles) {
    await harness.dependencies.pool.execute(
      Sql.named('''
        INSERT INTO staff_member_roles (staff_member_id, role_name, assigned_at)
        VALUES (@staffMemberId, @roleName, @assignedAt)
      '''),
      parameters: <String, Object?>{
        'staffMemberId': staffId,
        'roleName': role.wireValue,
        'assignedAt': now,
      },
    );
  }

  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/auth/login'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok);
  return AuthSession.fromJson(jsonDecode(resp.body) as Map<String, Object?>);
}

void main() {
  group(
    'Station Provisioning & Shared Tablet Pairing '
    '(Seam 1: live HTTP + Postgres)',
    () {
      late ApiTestHarness harness;

      setUpAll(() async {
        harness = await ApiTestHarness.start(
          initialTimeUtc: DateTime.utc(2026, 12, 6, 16),
        );
      });

      tearDownAll(() async {
        await harness.dispose();
      });

      setUp(() async {
        harness.clock.set(DateTime.utc(2026, 12, 6, 16));
        await harness.resetState();
      });

      test(
        'Admin creates and lists Stations with default 60s or custom idle '
        'timeout; Manager has read-only listing access while mutations and '
        'non-manager listing are rejected with 403',
        () async {
          final adminSession = await _loginAdmin(harness);
          final managerSession = await _insertAndLoginStaff(
            harness,
            displayName: 'Jordan Manager',
            email: 'jordan@shellysbistro.local',
            password: 'manager-password',
            roles: const <StaffRole>[StaffRole.manager],
          );
          final driverSession = await _insertAndLoginStaff(
            harness,
            displayName: 'Maya Driver',
            email: 'maya@shellysbistro.local',
            password: 'driver-password',
            roles: const <StaffRole>[StaffRole.driver],
          );

          // Manager cannot create Stations (Admin-only).
          final managerCreateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStationRequest(
                name: 'Unauthorized Station',
                defaultView: StationDefaultView.kitchen,
              ).toJson(),
            ),
          );
          expect(managerCreateResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(managerCreateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          // Admin creates Main Kitchen using default idle timeout (omitted).
          final createKitchenResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(const <String, Object?>{
              'name': 'Main Kitchen',
              'defaultView': 'kitchen',
            }),
          );
          expect(createKitchenResp.statusCode, HttpStatus.created);
          final kitchen = StationSummary.fromJson(
            jsonDecode(createKitchenResp.body) as Map<String, Object?>,
          );
          expect(kitchen.name, 'Main Kitchen');
          expect(kitchen.defaultView, StationDefaultView.kitchen);
          expect(kitchen.idleTimeoutSeconds, 60);
          expect(kitchen.status, StationStatus.unpaired);
          expect(kitchen.pairedAtUtc, isNull);
          expect(kitchen.revokedAtUtc, isNull);

          // Admin creates Packaging Station with custom idle timeout (90s).
          harness.clock.advance(const Duration(seconds: 5));
          final createPackagingResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStationRequest(
                name: 'Packaging Station',
                defaultView: StationDefaultView.packaging,
                idleTimeoutSeconds: 90,
              ).toJson(),
            ),
          );
          expect(createPackagingResp.statusCode, HttpStatus.created);
          final packaging = StationSummary.fromJson(
            jsonDecode(createPackagingResp.body) as Map<String, Object?>,
          );
          expect(packaging.idleTimeoutSeconds, 90);
          expect(packaging.defaultView, StationDefaultView.packaging);

          // Invalid view or non-positive idle timeout returns 400 validation.
          final invalidViewResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(const <String, Object?>{
              'name': 'Bad View',
              'defaultView': 'driver',
            }),
          );
          expect(invalidViewResp.statusCode, HttpStatus.badRequest);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(invalidViewResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.validationError,
          );

          final invalidTimeoutResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(const <String, Object?>{
              'name': 'Zero Timeout',
              'defaultView': 'kitchen',
              'idleTimeoutSeconds': 0,
            }),
          );
          expect(invalidTimeoutResp.statusCode, HttpStatus.badRequest);

          // Admin lists both Stations in deterministic order.
          final listResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(listResp.statusCode, HttpStatus.ok);
          final listed = StationListResponse.fromJson(
            jsonDecode(listResp.body) as Map<String, Object?>,
          );
          expect(
            listed.stations.map((s) => s.id).toList(),
            equals(<String>[kitchen.id, packaging.id]),
          );

          // Manager can list Stations read-only.
          final managerListResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          );
          expect(managerListResp.statusCode, HttpStatus.ok);
          final managerListed = StationListResponse.fromJson(
            jsonDecode(managerListResp.body) as Map<String, Object?>,
          );
          expect(
            managerListed.stations.map((s) => s.id).toList(),
            equals(<String>[kitchen.id, packaging.id]),
          );

          // Manager cannot generate pairing codes or revoke Stations.
          final managerPairingResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${kitchen.id}/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          );
          expect(managerPairingResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(managerPairingResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          final managerRevokeResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${kitchen.id}/revoke'),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          );
          expect(managerRevokeResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(managerRevokeResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          // Non-manager operational roles cannot list Stations.
          final driverListResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'authorization': 'Bearer ${driverSession.accessToken}',
            },
          );
          expect(driverListResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(driverListResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );
        },
      );

      test(
        'pairing code is single-use, stored hashed, exchanges for a hashed '
        'Station device token, and authenticates GET /api/v1/stations/me',
        () async {
          final adminSession = await _loginAdmin(harness);

          final createResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStationRequest(
                name: 'Main Kitchen',
                defaultView: StationDefaultView.kitchen,
              ).toJson(),
            ),
          );
          final station = StationSummary.fromJson(
            jsonDecode(createResp.body) as Map<String, Object?>,
          );

          // Generate single-use pairing code (default 15-minute expiry).
          final codeResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(codeResp.statusCode, HttpStatus.ok);
          final pairingCode = StationPairingCode.fromJson(
            jsonDecode(codeResp.body) as Map<String, Object?>,
          );
          expect(pairingCode.stationId, station.id);
          expect(pairingCode.pairingCode, isNotEmpty);
          expect(
            pairingCode.expiresAtUtc,
            equals(
              harness.clock.nowUtc().add(const Duration(minutes: 15)),
            ),
          );

          // Raw pairing code is never stored in PostgreSQL (only its hash).
          final prePairRows = await harness.dependencies.pool.execute(
            Sql.named(
              'SELECT pairing_code_hash, device_token_hash '
              'FROM stations WHERE id = @id',
            ),
            parameters: <String, Object?>{'id': station.id},
          );
          final storedCodeHash = prePairRows.first[0]! as String;
          expect(storedCodeHash, isNot(pairingCode.pairingCode));
          expect(
            storedCodeHash,
            isNot(normalizePairingCode(pairingCode.pairingCode)),
          );
          expect(prePairRows.first[1], isNull);

          // Unknown pairing code returns structured 401 invalid_pairing_code.
          final invalidPairResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              const PairStationRequest(pairingCode: 'ZZZZ-ZZZZ').toJson(),
            ),
          );
          expect(invalidPairResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(invalidPairResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.invalidPairingCode,
          );

          // Exchange valid pairing code (case & hyphen insensitive).
          harness.clock.advance(const Duration(minutes: 2));
          final lowercaseNoHyphen =
              pairingCode.pairingCode.replaceAll('-', '').toLowerCase();
          final pairResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: ' $lowercaseNoHyphen ').toJson(),
            ),
          );
          expect(pairResp.statusCode, HttpStatus.ok);
          final stationSession = StationSession.fromJson(
            jsonDecode(pairResp.body) as Map<String, Object?>,
          );
          expect(
            stationSession.deviceToken,
            startsWith(stationDeviceTokenPrefix),
          );
          expect(stationSession.station.id, station.id);
          expect(stationSession.station.name, 'Main Kitchen');
          expect(
            stationSession.station.defaultView,
            StationDefaultView.kitchen,
          );
          expect(stationSession.station.idleTimeoutSeconds, 60);
          expect(stationSession.station.status, StationStatus.active);
          expect(
            stationSession.station.pairedAtUtc,
            equals(harness.clock.nowUtc()),
          );
          expect(stationSession.station.pairingCodeExpiresAtUtc, isNull);

          // Pairing code hash is cleared immediately and device token is stored
          // hashed only.
          final postPairRows = await harness.dependencies.pool.execute(
            Sql.named(
              'SELECT pairing_code_hash, pairing_code_expires_at, '
              'device_token_hash FROM stations WHERE id = @id',
            ),
            parameters: <String, Object?>{'id': station.id},
          );
          expect(postPairRows.first[0], isNull);
          expect(postPairRows.first[1], isNull);
          final storedDeviceHash = postPairRows.first[2]! as String;
          expect(storedDeviceHash, isNot(stationSession.deviceToken));

          // Reusing the exact same pairing code must fail immediately.
          final reuseResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
            ),
          );
          expect(reuseResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(reuseResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.invalidPairingCode,
          );

          // Paired tablet authenticates against GET /api/v1/stations/me.
          final meResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
          );
          expect(meResp.statusCode, HttpStatus.ok);
          final currentStation = StationSummary.fromJson(
            jsonDecode(meResp.body) as Map<String, Object?>,
          );
          expect(currentStation.id, station.id);
          expect(currentStation.status, StationStatus.active);

          // Individual Admin session calling GET /api/v1/stations/me is
          // rejected with 403 station_session_required.
          final adminOnStationMeResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(adminOnStationMeResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(adminOnStationMeResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.stationSessionRequired,
          );
        },
      );

      test(
        'pairing code expires after 15 minutes via injectable clock and '
        'returns structured pairing_code_expired error',
        () async {
          final adminSession = await _loginAdmin(harness);

          final createResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStationRequest(
                name: 'Packaging Station',
                defaultView: StationDefaultView.packaging,
              ).toJson(),
            ),
          );
          final station = StationSummary.fromJson(
            jsonDecode(createResp.body) as Map<String, Object?>,
          );

          final codeResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          final pairingCode = StationPairingCode.fromJson(
            jsonDecode(codeResp.body) as Map<String, Object?>,
          );

          // Advance clock past the 15-minute default expiry.
          harness.clock.advance(const Duration(minutes: 15, seconds: 1));

          final expiredPairResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
            ),
          );
          expect(expiredPairResp.statusCode, HttpStatus.unauthorized);
          final envelope = ApiErrorEnvelope.fromJson(
            jsonDecode(expiredPairResp.body) as Map<String, Object?>,
          );
          expect(envelope.error.code, ApiErrorCodes.pairingCodeExpired);

          // Unknown station ID returns 404 not_found cleanly.
          final freshAdminSession = await _loginAdmin(harness);
          final missingResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/not-a-uuid/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${freshAdminSession.accessToken}',
            },
          );
          expect(missingResp.statusCode, HttpStatus.notFound);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(missingResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.notFound,
          );
        },
      );

      test(
        'revoking a Station immediately invalidates its device token, allows '
        're-pairing a replacement device, and Station tokens are strictly '
        'blocked with 403 on all Admin and Manager routes',
        () async {
          final adminSession = await _loginAdmin(harness);

          final createResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStationRequest(
                name: 'Main Kitchen',
                defaultView: StationDefaultView.kitchen,
              ).toJson(),
            ),
          );
          final station = StationSummary.fromJson(
            jsonDecode(createResp.body) as Map<String, Object?>,
          );

          final code1Resp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          final code1 = StationPairingCode.fromJson(
            jsonDecode(code1Resp.body) as Map<String, Object?>,
          );

          final pair1Resp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: code1.pairingCode).toJson(),
            ),
          );
          final session1 = StationSession.fromJson(
            jsonDecode(pair1Resp.body) as Map<String, Object?>,
          );

          // Active Station token is strictly blocked (403
          // individual_session_required) on all Admin endpoints.
          final blockedAdminRequests = <Future<http.Response>>[
            harness.httpClient.get(
              harness.uri('/api/v1/admin/bootstrap'),
              headers: <String, String>{
                'authorization': 'Bearer ${session1.deviceToken}',
              },
            ),
            harness.httpClient.get(
              harness.uri('/api/v1/admin/stations'),
              headers: <String, String>{
                'authorization': 'Bearer ${session1.deviceToken}',
              },
            ),
            harness.httpClient.post(
              harness.uri('/api/v1/admin/stations'),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${session1.deviceToken}',
              },
              body: jsonEncode(
                const CreateStationRequest(
                  name: 'Rogue Station',
                  defaultView: StationDefaultView.kitchen,
                ).toJson(),
              ),
            ),
            harness.httpClient.post(
              harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
              headers: <String, String>{
                'authorization': 'Bearer ${session1.deviceToken}',
              },
            ),
            harness.httpClient.post(
              harness.uri('/api/v1/admin/stations/${station.id}/revoke'),
              headers: <String, String>{
                'authorization': 'Bearer ${session1.deviceToken}',
              },
            ),
          ];

          for (final future in blockedAdminRequests) {
            final resp = await future;
            expect(resp.statusCode, HttpStatus.forbidden);
            final envelope = ApiErrorEnvelope.fromJson(
              jsonDecode(resp.body) as Map<String, Object?>,
            );
            expect(
              envelope.error.code,
              ApiErrorCodes.individualSessionRequired,
            );
          }

          // Active Station Bearer token is also strictly blocked on Manager
          // role-gated routes through full authenticateBearerMiddleware +
          // requireIndividualRoleMiddleware pipeline.
          final managerHandler = const Pipeline()
              .addMiddleware(
                provider<ApiDependencies>((_) => harness.dependencies),
              )
              .addMiddleware(authenticateBearerMiddleware())
              .addMiddleware(
                requireIndividualRoleMiddleware(
                  const <StaffRole>{StaffRole.admin, StaffRole.manager},
                ),
              )
              .addHandler(
                (_) => Response.json(body: const <String, Object?>{'ok': true}),
              );
          final managerServer = await serve(
            managerHandler,
            InternetAddress.loopbackIPv4,
            0,
          );
          try {
            final stationOnManagerResp = await harness.httpClient.get(
              Uri(
                scheme: 'http',
                host: managerServer.address.address,
                port: managerServer.port,
                path: '/api/v1/manager/check',
              ),
              headers: <String, String>{
                'authorization': 'Bearer ${session1.deviceToken}',
              },
            );
            expect(stationOnManagerResp.statusCode, HttpStatus.forbidden);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(stationOnManagerResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.individualSessionRequired,
            );
          } finally {
            await managerServer.close(force: true);
          }

          // Admin revokes the Station device token.
          harness.clock.advance(const Duration(minutes: 5));
          final revokeResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${station.id}/revoke'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(revokeResp.statusCode, HttpStatus.ok);
          final revokedSummary = StationSummary.fromJson(
            jsonDecode(revokeResp.body) as Map<String, Object?>,
          );
          expect(revokedSummary.status, StationStatus.revoked);
          expect(revokedSummary.revokedAtUtc, equals(harness.clock.nowUtc()));

          // Revoked tablet's subsequent requests fail immediately with
          // 401 token_revoked.
          final revokedMeResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${session1.deviceToken}',
            },
          );
          expect(revokedMeResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(revokedMeResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.tokenRevoked,
          );

          // Admin can generate a new pairing code for a replacement tablet;
          // new tablet works while old revoked token remains invalid.
          final code2Resp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          final code2 = StationPairingCode.fromJson(
            jsonDecode(code2Resp.body) as Map<String, Object?>,
          );
          final pair2Resp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: code2.pairingCode).toJson(),
            ),
          );
          expect(pair2Resp.statusCode, HttpStatus.ok);
          final session2 = StationSession.fromJson(
            jsonDecode(pair2Resp.body) as Map<String, Object?>,
          );
          expect(session2.station.status, StationStatus.active);
          expect(session2.station.revokedAtUtc, isNull);
          expect(session2.deviceToken, isNot(session1.deviceToken));

          final newMeResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${session2.deviceToken}',
            },
          );
          expect(newMeResp.statusCode, HttpStatus.ok);

          final oldTokenResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${session1.deviceToken}',
            },
          );
          expect(oldTokenResp.statusCode, HttpStatus.unauthorized);

          // Revoking an unpaired Station clears any pending pairing code
          // without marking a never-paired Station as revoked.
          final unpairedCreateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStationRequest(
                name: 'Unpaired Prep',
                defaultView: StationDefaultView.kitchen,
              ).toJson(),
            ),
          );
          final unpairedStation = StationSummary.fromJson(
            jsonDecode(unpairedCreateResp.body) as Map<String, Object?>,
          );
          final pendingCodeResp = await harness.httpClient.post(
            harness.uri(
              '/api/v1/admin/stations/${unpairedStation.id}/pairing_code',
            ),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          final pendingCode = StationPairingCode.fromJson(
            jsonDecode(pendingCodeResp.body) as Map<String, Object?>,
          );

          final revokeUnpairedResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/${unpairedStation.id}/revoke'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(revokeUnpairedResp.statusCode, HttpStatus.ok);
          final revokedUnpaired = StationSummary.fromJson(
            jsonDecode(revokeUnpairedResp.body) as Map<String, Object?>,
          );
          expect(revokedUnpaired.status, StationStatus.unpaired);
          expect(revokedUnpaired.revokedAtUtc, isNull);
          expect(revokedUnpaired.pairingCodeExpiresAtUtc, isNull);

          final invalidatedCodeResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: pendingCode.pairingCode).toJson(),
            ),
          );
          expect(invalidatedCodeResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(invalidatedCodeResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.invalidPairingCode,
          );
        },
      );
    },
  );
}
