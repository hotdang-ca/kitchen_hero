import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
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

Future<StationSession> _createAndPairStation(
  ApiTestHarness harness, {
  required String adminAccessToken,
  required String name,
  StationDefaultView defaultView = StationDefaultView.kitchen,
  int idleTimeoutSeconds = 60,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminAccessToken',
    },
    body: jsonEncode(
      CreateStationRequest(
        name: name,
        defaultView: defaultView,
        idleTimeoutSeconds: idleTimeoutSeconds,
      ).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created);
  final station = StationSummary.fromJson(
    jsonDecode(createResp.body) as Map<String, Object?>,
  );

  final codeResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
    headers: <String, String>{
      'authorization': 'Bearer $adminAccessToken',
    },
  );
  expect(codeResp.statusCode, HttpStatus.ok);
  final code = StationPairingCode.fromJson(
    jsonDecode(codeResp.body) as Map<String, Object?>,
  );

  final pairResp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pair'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: code.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok);
  return StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
}

Future<String> _insertStaffMember(
  ApiTestHarness harness, {
  required String displayName,
  required List<StaffRole> roles,
  String? email,
  String? password,
  String? pin,
  bool isActive = true,
}) async {
  final now = harness.clock.nowUtc();
  final passwordHash = password == null
      ? null
      : harness.dependencies.passwordHasher.hash(password);
  final pinHash =
      pin == null ? null : harness.dependencies.passwordHasher.hash(pin);

  final inserted = await harness.dependencies.pool.execute(
    Sql.named('''
      INSERT INTO staff_members (
        display_name,
        email,
        password_hash,
        pin_hash,
        is_active,
        created_at,
        updated_at
      )
      VALUES (
        @displayName,
        @email,
        @passwordHash,
        @pinHash,
        @isActive,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'email': email?.toLowerCase(),
      'passwordHash': passwordHash,
      'pinHash': pinHash,
      'isActive': isActive,
      'createdAt': now,
      'updatedAt': now,
    },
  );

  final id = inserted.first[0]! as String;
  for (final role in roles) {
    await harness.dependencies.pool.execute(
      Sql.named('''
        INSERT INTO staff_member_roles (staff_member_id, role_name, assigned_at)
        VALUES (@staffMemberId, @roleName, @assignedAt)
      '''),
      parameters: <String, Object?>{
        'staffMemberId': id,
        'roleName': role.wireValue,
        'assignedAt': now,
      },
    );
  }
  return id;
}

Map<String, Object?> _decodeJwtPayload(String jwt) {
  final parts = jwt.split('.');
  expect(parts, hasLength(3));
  final normalized = base64Url.normalize(parts[1]);
  return Map<String, Object?>.from(
    jsonDecode(utf8.decode(base64Url.decode(normalized))) as Map,
  );
}

void main() {
  group(
    'Station Roster & 4-Digit PIN Attribution '
    '(Seam 1: live HTTP + Postgres)',
    () {
      late ApiTestHarness harness;

      setUpAll(() async {
        harness = await ApiTestHarness.start(
          initialTimeUtc: DateTime.utc(2026, 12, 6, 17),
        );
      });

      tearDownAll(() async {
        await harness.dispose();
      });

      setUp(() async {
        harness.clock.set(DateTime.utc(2026, 12, 6, 17));
        await harness.resetState();
      });

      test(
        'GET /api/v1/stations/roster returns only active PIN-eligible Staff '
        'Members with safe display fields and rejects non-Station sessions',
        () async {
          final adminSession = await _loginAdmin(harness);
          final stationSession = await _createAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
            name: 'Main Kitchen',
          );

          final samId = await _insertStaffMember(
            harness,
            displayName: 'Sam Cook',
            email: 'sam@shellysbistro.local',
            pin: '1234',
            roles: const <StaffRole>[StaffRole.packager, StaffRole.cook],
          );
          final mayaId = await _insertStaffMember(
            harness,
            displayName: 'Maya Prep',
            pin: '5678',
            roles: const <StaffRole>[StaffRole.cook],
          );
          // Deactivated staff with a PIN must never appear in the roster.
          await _insertStaffMember(
            harness,
            displayName: 'Former Cook',
            email: 'former@shellysbistro.local',
            pin: '9999',
            roles: const <StaffRole>[StaffRole.cook],
            isActive: false,
          );
          // Active staff without a PIN must not appear in the PIN roster.
          await _insertStaffMember(
            harness,
            displayName: 'Driver Without PIN',
            email: 'driver@shellysbistro.local',
            password: 'driver-password',
            roles: const <StaffRole>[StaffRole.driver],
          );

          // Individual Admin session is rejected with 403
          // station_session_required.
          final adminRosterResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/roster'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(adminRosterResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(adminRosterResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.stationSessionRequired,
          );

          // Paired Station receives active PIN-eligible Staff Members sorted
          // deterministically with ONLY id, displayName, and roles.
          final rosterResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/roster'),
            headers: <String, String>{
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
          );
          expect(rosterResp.statusCode, HttpStatus.ok);

          final rawJson = jsonDecode(rosterResp.body) as Map<String, Object?>;
          final rawMembers = rawJson['staffMembers']! as List<Object?>;
          expect(rawMembers, hasLength(2));
          for (final rawMember in rawMembers) {
            final map = Map<String, Object?>.from(
              rawMember! as Map<Object?, Object?>,
            );
            expect(
              map.keys.toSet(),
              equals(<String>{'id', 'displayName', 'roles'}),
            );
            expect(map.containsKey('email'), isFalse);
            expect(map.containsKey('pinHash'), isFalse);
            expect(map.containsKey('pin_hash'), isFalse);
            expect(map.containsKey('passwordHash'), isFalse);
          }

          final roster = StationRosterResponse.fromJson(rawJson);
          expect(
            roster.staffMembers.map((m) => m.id).toList(),
            equals(<String>[mayaId, samId]),
          );
          expect(
            roster.staffMembers[1].roles,
            equals(const <StaffRole>[StaffRole.cook, StaffRole.packager]),
          );
        },
      );

      test(
        'POST /api/v1/stations/pin/verify validates 4-digit PIN, issues a '
        'short-lived token bound to stationId and staffMemberId, rejects '
        'deactivated staff, and enforces per-Station rate limiting',
        () async {
          final adminSession = await _loginAdmin(harness);
          final kitchenSession = await _createAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
            name: 'Main Kitchen',
          );
          final packagingSession = await _createAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
            name: 'Packaging Station',
            defaultView: StationDefaultView.packaging,
          );

          final cookId = await _insertStaffMember(
            harness,
            displayName: 'Sam Cook',
            pin: '4829',
            roles: const <StaffRole>[StaffRole.cook],
          );
          final colleagueId = await _insertStaffMember(
            harness,
            displayName: 'Maya Prep',
            pin: '1357',
            roles: const <StaffRole>[StaffRole.cook],
          );
          final deactivatedId = await _insertStaffMember(
            harness,
            displayName: 'Deactivated Staff',
            pin: '1111',
            roles: const <StaffRole>[StaffRole.cook],
            isActive: false,
          );

          // Malformed PIN (not 4 digits) returns 400 validation_error.
          final badFormatResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cookId,
                pin: '12a',
              ).toJson(),
            ),
          );
          expect(badFormatResp.statusCode, HttpStatus.badRequest);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(badFormatResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.validationError,
          );

          // Deactivated Staff Member is rejected even with matching PIN.
          final deactivatedResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: deactivatedId,
                pin: '1111',
              ).toJson(),
            ),
          );
          expect(deactivatedResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(deactivatedResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.staffDeactivated,
          );

          // Four failed guesses against Sam Cook followed by a valid PIN login
          // by Maya Prep must NOT reset Sam Cook's failed attempts (preventing
          // colleague brute-force bypass); the 5th failed attempt still locks
          // the Station on the next attempt.
          for (var attempt = 0; attempt < 4; attempt++) {
            final wrongResp = await harness.httpClient.post(
              harness.uri('/api/v1/stations/pin/verify'),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
              },
              body: jsonEncode(
                VerifyStationPinRequest(
                  staffMemberId: cookId,
                  pin: '0000',
                ).toJson(),
              ),
            );
            expect(wrongResp.statusCode, HttpStatus.unauthorized);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(wrongResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.invalidPin,
            );
          }

          final colleagueValidResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: colleagueId,
                pin: '1357',
              ).toJson(),
            ),
          );
          expect(colleagueValidResp.statusCode, HttpStatus.ok);

          final fifthWrongResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cookId,
                pin: '0000',
              ).toJson(),
            ),
          );
          expect(fifthWrongResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(fifthWrongResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.invalidPin,
          );

          // 6th attempt at the same Station (even with the valid PIN) is
          // blocked with 429 pin_rate_limited.
          final lockedResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cookId,
                pin: '4829',
              ).toJson(),
            ),
          );
          expect(lockedResp.statusCode, HttpStatus.tooManyRequests);
          final lockedEnvelope = ApiErrorEnvelope.fromJson(
            jsonDecode(lockedResp.body) as Map<String, Object?>,
          );
          expect(lockedEnvelope.error.code, ApiErrorCodes.pinRateLimited);
          expect(
            lockedEnvelope.error.details?[retryAfterSecondsDetailKey],
            isA<int>().having((v) => v, 'positive', greaterThan(0)),
          );

          // A different Station is unaffected by Main Kitchen's rate limit.
          final otherStationResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${packagingSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cookId,
                pin: '4829',
              ).toJson(),
            ),
          );
          expect(otherStationResp.statusCode, HttpStatus.ok);

          // Advance clock past the 5-minute rate-limit window; Main Kitchen
          // unlocks and valid PIN succeeds.
          harness.clock.advance(const Duration(minutes: 5, seconds: 1));
          final verifyResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cookId,
                pin: '4829',
              ).toJson(),
            ),
          );
          expect(verifyResp.statusCode, HttpStatus.ok);
          final actingSession = StationActingSession.fromJson(
            jsonDecode(verifyResp.body) as Map<String, Object?>,
          );
          expect(actingSession.stationId, kitchenSession.station.id);
          expect(actingSession.staffMember.id, cookId);
          expect(actingSession.staffMember.displayName, 'Sam Cook');
          expect(
            actingSession.expiresAtUtc,
            equals(harness.clock.nowUtc().add(const Duration(minutes: 15))),
          );

          final claims = _decodeJwtPayload(actingSession.actingToken);
          expect(claims['sub'], cookId);
          expect(claims['stationId'], kitchenSession.station.id);
          expect(claims['tokenType'], 'acting_staff');
        },
      );

      test(
        'requireActingStaff accepts individual sessions and Station+acting '
        'token pairs with both stationId and actingStaffMemberId, and rejects '
        'unattributed, mismatched, expired, deactivated, or revoked requests',
        () async {
          final adminSession = await _loginAdmin(harness);
          final kitchenSession = await _createAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
            name: 'Main Kitchen',
          );
          final packagingSession = await _createAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
            name: 'Packaging Station',
            defaultView: StationDefaultView.packaging,
          );

          final cookId = await _insertStaffMember(
            harness,
            displayName: 'Sam Cook',
            pin: '4829',
            roles: const <StaffRole>[StaffRole.cook],
          );

          // Verify PIN at Main Kitchen to obtain an acting attribution token.
          final pinResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cookId,
                pin: '4829',
              ).toJson(),
            ),
          );
          expect(pinResp.statusCode, HttpStatus.ok);
          final actingSession = StationActingSession.fromJson(
            jsonDecode(pinResp.body) as Map<String, Object?>,
          );

          // Mount a real HTTP mutation endpoint guarded by withActingStaff
          // (which chains authenticateBearerMiddleware + requireActingStaff).
          final mutationHandler = const Pipeline()
              .addMiddleware(
                provider<ApiDependencies>((_) => harness.dependencies),
              )
              .addMiddleware(apiMiddleware)
              .addHandler((context) {
            return withActingStaff(context,
                (authenticatedContext, attribution) async {
              final principal = authenticatedContext.read<RequestPrincipal>();
              return Response.json(
                body: <String, Object?>{
                  'sessionType': attribution.sessionType.wireValue,
                  'stationId': attribution.stationId,
                  'actingStaffMemberId': attribution.actingStaffMemberId,
                  'principalActingStaffId': principal.actingStaffMember?.id,
                },
              );
            });
          });

          final mutationServer = await serve(
            mutationHandler,
            InternetAddress.loopbackIPv4,
            0,
          );
          final mutationUri = Uri(
            scheme: 'http',
            host: mutationServer.address.address,
            port: mutationServer.port,
            path: '/api/v1/mutations/check',
          );

          try {
            // 1. Individual session succeeds with null stationId and
            // actingStaffMemberId set to the authenticated Staff Member.
            final individualResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${adminSession.accessToken}',
              },
            );
            expect(individualResp.statusCode, HttpStatus.ok);
            final individualBody =
                jsonDecode(individualResp.body) as Map<String, Object?>;
            expect(individualBody['sessionType'], 'individual');
            expect(individualBody['stationId'], isNull);
            expect(
              individualBody['actingStaffMemberId'],
              adminSession.staffMember.id,
            );
            expect(
              individualBody['principalActingStaffId'],
              adminSession.staffMember.id,
            );

            // 2. Unattributed Station mutation (missing X-Acting-Staff-Token)
            // is rejected with 403 acting_staff_required.
            final unattributedResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
              },
            );
            expect(unattributedResp.statusCode, HttpStatus.forbidden);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(unattributedResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.actingStaffRequired,
            );

            // 3. Valid Station token + matching acting attribution token
            // succeeds and exposes BOTH stationId and actingStaffMemberId.
            final stationAttributedResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
                actingStaffTokenHeader: actingSession.actingToken,
              },
            );
            expect(stationAttributedResp.statusCode, HttpStatus.ok);
            final stationBody =
                jsonDecode(stationAttributedResp.body) as Map<String, Object?>;
            expect(stationBody['sessionType'], 'station');
            expect(stationBody['stationId'], kitchenSession.station.id);
            expect(stationBody['actingStaffMemberId'], cookId);
            expect(stationBody['principalActingStaffId'], cookId);

            // 4. Acting token issued for Main Kitchen presented with Packaging
            // Station's device token is rejected with 403
            // acting_staff_station_mismatch.
            final mismatchedStationResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${packagingSession.deviceToken}',
                actingStaffTokenHeader: actingSession.actingToken,
              },
            );
            expect(mismatchedStationResp.statusCode, HttpStatus.forbidden);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(mismatchedStationResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.actingStaffStationMismatch,
            );

            // 5. Passing an individual JWT as X-Acting-Staff-Token is rejected
            // with 401 unauthenticated.
            final wrongTokenTypeResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
                actingStaffTokenHeader: adminSession.accessToken,
              },
            );
            expect(wrongTokenTypeResp.statusCode, HttpStatus.unauthorized);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(wrongTokenTypeResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.unauthenticated,
            );

            // 6. Acting token cannot be used as an individual Bearer token.
            final actingAsBearerResp = await harness.httpClient.get(
              harness.uri('/api/v1/auth/me'),
              headers: <String, String>{
                'authorization': 'Bearer ${actingSession.actingToken}',
              },
            );
            expect(actingAsBearerResp.statusCode, HttpStatus.unauthorized);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(actingAsBearerResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.unauthenticated,
            );

            // 7. Deactivating the Staff Member immediately invalidates their
            // in-flight acting token.
            await harness.dependencies.pool.execute(
              Sql.named(
                'UPDATE staff_members SET is_active = FALSE WHERE id = @id',
              ),
              parameters: <String, Object?>{'id': cookId},
            );
            final deactivatedActingResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
                actingStaffTokenHeader: actingSession.actingToken,
              },
            );
            expect(deactivatedActingResp.statusCode, HttpStatus.unauthorized);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(deactivatedActingResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.staffDeactivated,
            );

            // Re-activate staff member, then advance clock past acting token
            // TTL (15m) -> 401 token_expired.
            await harness.dependencies.pool.execute(
              Sql.named(
                'UPDATE staff_members SET is_active = TRUE WHERE id = @id',
              ),
              parameters: <String, Object?>{'id': cookId},
            );
            harness.clock.advance(const Duration(minutes: 15, seconds: 1));
            final expiredActingResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
                actingStaffTokenHeader: actingSession.actingToken,
              },
            );
            expect(expiredActingResp.statusCode, HttpStatus.unauthorized);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(expiredActingResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.tokenExpired,
            );

            // 8. Re-issue a fresh acting token, then revoke the Station device
            // token -> 401 token_revoked even with a valid acting token.
            final freshPinResp = await harness.httpClient.post(
              harness.uri('/api/v1/stations/pin/verify'),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
              },
              body: jsonEncode(
                VerifyStationPinRequest(
                  staffMemberId: cookId,
                  pin: '4829',
                ).toJson(),
              ),
            );
            expect(freshPinResp.statusCode, HttpStatus.ok);
            final freshActing = StationActingSession.fromJson(
              jsonDecode(freshPinResp.body) as Map<String, Object?>,
            );

            final freshAdminSession = await _loginAdmin(harness);
            final revokeResp = await harness.httpClient.post(
              harness.uri(
                '/api/v1/admin/stations/${kitchenSession.station.id}/revoke',
              ),
              headers: <String, String>{
                'authorization': 'Bearer ${freshAdminSession.accessToken}',
              },
            );
            expect(revokeResp.statusCode, HttpStatus.ok);

            final revokedStationResp = await harness.httpClient.post(
              mutationUri,
              headers: <String, String>{
                'authorization': 'Bearer ${kitchenSession.deviceToken}',
                actingStaffTokenHeader: freshActing.actingToken,
              },
            );
            expect(revokedStationResp.statusCode, HttpStatus.unauthorized);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(revokedStationResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.tokenRevoked,
            );
          } finally {
            await mutationServer.close(force: true);
          }
        },
      );
    },
  );
}
