import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

Map<String, Object?> _decodeJwtPayload(String jwt) {
  final parts = jwt.split('.');
  expect(parts, hasLength(3));
  final normalized = base64Url.normalize(parts[1]);
  return Map<String, Object?>.from(
    jsonDecode(utf8.decode(base64Url.decode(normalized))) as Map,
  );
}

Future<String> _insertStaffMember(
  ApiTestHarness harness, {
  required String displayName,
  required String email,
  required String password,
  required List<StaffRole> roles,
  bool isActive = true,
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
        @isActive,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'email': email.toLowerCase(),
      'passwordHash': hash,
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

void main() {
  group(
    'Individual Auth & RBAC API endpoints (Seam 1: live HTTP + Postgres)',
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
        'POST /api/v1/auth/login authenticates seeded Admin, mints JWT with '
        'roles and hashed refresh token, and GET /api/v1/auth/me returns '
        'identity',
        () async {
          final authConfig = harness.dependencies.config.auth;
          final loginResponse = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              IndividualLoginRequest(
                email: authConfig.bootstrapAdminEmail.toUpperCase(),
                password: authConfig.bootstrapAdminPassword,
                deviceLabel: 'Manager Web',
              ).toJson(),
            ),
          );

          expect(loginResponse.statusCode, HttpStatus.ok);
          final session = AuthSession.fromJson(
            jsonDecode(loginResponse.body) as Map<String, Object?>,
          );

          expect(
            session.staffMember.displayName,
            authConfig.bootstrapAdminName,
          );
          expect(
            session.staffMember.email,
            authConfig.bootstrapAdminEmail.toLowerCase(),
          );
          expect(
            session.staffMember.roles,
            equals(const <StaffRole>[StaffRole.admin]),
          );
          expect(session.staffMember.isActive, isTrue);
          expect(
            session.accessTokenExpiresAtUtc,
            equals(
              DateTime.utc(2026, 12, 6, 16).add(authConfig.accessTokenTtl),
            ),
          );
          expect(
            session.refreshTokenExpiresAtUtc,
            equals(
              DateTime.utc(2026, 12, 6, 16).add(authConfig.refreshTokenTtl),
            ),
          );

          // Verify JWT carries staffMemberId and assigned roles.
          final jwtPayload = _decodeJwtPayload(session.accessToken);
          expect(jwtPayload['sub'], session.staffMember.id);
          expect(jwtPayload['roles'], equals(<String>['admin']));

          // Verify refresh token is stored hashed, never in plaintext.
          final storedTokens = await harness.dependencies.pool.execute(
            'SELECT token_hash FROM refresh_tokens',
          );
          expect(storedTokens, hasLength(1));
          expect(storedTokens.first[0], isNot(session.refreshToken));

          // Verify GET /api/v1/auth/me returns authenticated individual identity.
          final meResponse = await harness.httpClient.get(
            harness.uri('/api/v1/auth/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${session.accessToken}',
            },
          );
          expect(meResponse.statusCode, HttpStatus.ok);
          final identity = AuthenticatedIdentity.fromJson(
            jsonDecode(meResponse.body) as Map<String, Object?>,
          );
          expect(identity.sessionType, AuthSessionType.individual);
          expect(identity.staffMember, equals(session.staffMember));
        },
      );

      test(
        'POST /api/v1/auth/login returns identical structured 401 for wrong '
        'password and nonexistent email without leaking email existence',
        () async {
          final authConfig = harness.dependencies.config.auth;

          final wrongPasswordResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              IndividualLoginRequest(
                email: authConfig.bootstrapAdminEmail,
                password: 'wrong-password',
              ).toJson(),
            ),
          );

          final unknownEmailResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              const IndividualLoginRequest(
                email: 'nobody@shellysbistro.local',
                password: 'wrong-password',
              ).toJson(),
            ),
          );

          expect(wrongPasswordResp.statusCode, HttpStatus.unauthorized);
          expect(unknownEmailResp.statusCode, HttpStatus.unauthorized);

          final wrongPasswordError = ApiErrorEnvelope.fromJson(
            jsonDecode(wrongPasswordResp.body) as Map<String, Object?>,
          );
          final unknownEmailError = ApiErrorEnvelope.fromJson(
            jsonDecode(unknownEmailResp.body) as Map<String, Object?>,
          );

          expect(
            wrongPasswordError.error.code,
            ApiErrorCodes.invalidCredentials,
          );
          expect(unknownEmailError, equals(wrongPasswordError));
        },
      );

      test(
        'access token expires deterministically with injectable clock',
        () async {
          final authConfig = harness.dependencies.config.auth;
          final loginResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              IndividualLoginRequest(
                email: authConfig.bootstrapAdminEmail,
                password: authConfig.bootstrapAdminPassword,
              ).toJson(),
            ),
          );
          final session = AuthSession.fromJson(
            jsonDecode(loginResp.body) as Map<String, Object?>,
          );

          harness.clock
              .advance(authConfig.accessTokenTtl + const Duration(seconds: 1));

          final meResp = await harness.httpClient.get(
            harness.uri('/api/v1/auth/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${session.accessToken}',
            },
          );
          expect(meResp.statusCode, HttpStatus.unauthorized);
          final envelope = ApiErrorEnvelope.fromJson(
            jsonDecode(meResp.body) as Map<String, Object?>,
          );
          expect(envelope.error.code, ApiErrorCodes.tokenExpired);
        },
      );

      test(
        'POST /api/v1/auth/refresh rotates refresh token, expires with clock, '
        'and revokes entire token family on reuse of an already-rotated token',
        () async {
          final authConfig = harness.dependencies.config.auth;
          final loginResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              IndividualLoginRequest(
                email: authConfig.bootstrapAdminEmail,
                password: authConfig.bootstrapAdminPassword,
              ).toJson(),
            ),
          );
          final initialSession = AuthSession.fromJson(
            jsonDecode(loginResp.body) as Map<String, Object?>,
          );

          // Advance 5 minutes and rotate refresh token.
          harness.clock.advance(const Duration(minutes: 5));
          final refreshResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              RefreshSessionRequest(
                refreshToken: initialSession.refreshToken,
              ).toJson(),
            ),
          );
          expect(refreshResp.statusCode, HttpStatus.ok);
          final rotatedSession = AuthSession.fromJson(
            jsonDecode(refreshResp.body) as Map<String, Object?>,
          );
          expect(
            rotatedSession.refreshToken,
            isNot(initialSession.refreshToken),
          );
          expect(
            rotatedSession.accessToken,
            isNot(initialSession.accessToken),
          );

          // Reuse of the old already-rotated refresh token must fail AND revoke
          // the entire token family (invalidating rotatedSession.refreshToken).
          final reuseResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              RefreshSessionRequest(
                refreshToken: initialSession.refreshToken,
              ).toJson(),
            ),
          );
          expect(reuseResp.statusCode, HttpStatus.unauthorized);
          final reuseError = ApiErrorEnvelope.fromJson(
            jsonDecode(reuseResp.body) as Map<String, Object?>,
          );
          expect(reuseError.error.code, ApiErrorCodes.tokenReuseDetected);

          // The rotated token from the same family is now revoked too.
          final victimResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              RefreshSessionRequest(
                refreshToken: rotatedSession.refreshToken,
              ).toJson(),
            ),
          );
          expect(victimResp.statusCode, HttpStatus.unauthorized);
          final victimError = ApiErrorEnvelope.fromJson(
            jsonDecode(victimResp.body) as Map<String, Object?>,
          );
          expect(victimError.error.code, ApiErrorCodes.tokenRevoked);

          // Fresh login then advance clock past refreshTokenTtl -> expired.
          final freshLoginResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              IndividualLoginRequest(
                email: authConfig.bootstrapAdminEmail,
                password: authConfig.bootstrapAdminPassword,
              ).toJson(),
            ),
          );
          final freshSession = AuthSession.fromJson(
            jsonDecode(freshLoginResp.body) as Map<String, Object?>,
          );
          harness.clock.advance(
            authConfig.refreshTokenTtl + const Duration(seconds: 1),
          );
          final expiredRefreshResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              RefreshSessionRequest(
                refreshToken: freshSession.refreshToken,
              ).toJson(),
            ),
          );
          expect(expiredRefreshResp.statusCode, HttpStatus.unauthorized);
          final expiredRefreshError = ApiErrorEnvelope.fromJson(
            jsonDecode(expiredRefreshResp.body) as Map<String, Object?>,
          );
          expect(expiredRefreshError.error.code, ApiErrorCodes.tokenExpired);
        },
      );

      test(
        'POST /api/v1/auth/logout revokes the current refresh token',
        () async {
          final authConfig = harness.dependencies.config.auth;
          final loginResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              IndividualLoginRequest(
                email: authConfig.bootstrapAdminEmail,
                password: authConfig.bootstrapAdminPassword,
              ).toJson(),
            ),
          );
          final session = AuthSession.fromJson(
            jsonDecode(loginResp.body) as Map<String, Object?>,
          );

          final logoutResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/logout'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              LogoutRequest(refreshToken: session.refreshToken).toJson(),
            ),
          );
          expect(logoutResp.statusCode, HttpStatus.noContent);

          final refreshAfterLogout = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              RefreshSessionRequest(
                refreshToken: session.refreshToken,
              ).toJson(),
            ),
          );
          expect(refreshAfterLogout.statusCode, HttpStatus.unauthorized);
          final error = ApiErrorEnvelope.fromJson(
            jsonDecode(refreshAfterLogout.body) as Map<String, Object?>,
          );
          expect(error.error.code, ApiErrorCodes.tokenRevoked);
        },
      );

      test(
        'deactivating a Staff Member immediately rejects authenticated '
        'requests and token refresh while preserving the Staff Member record',
        () async {
          final staffId = await _insertStaffMember(
            harness,
            displayName: 'Maya Driver',
            email: 'maya@shellysbistro.local',
            password: 'driver-password',
            roles: const <StaffRole>[StaffRole.driver],
          );

          final loginResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              const IndividualLoginRequest(
                email: 'maya@shellysbistro.local',
                password: 'driver-password',
              ).toJson(),
            ),
          );
          expect(loginResp.statusCode, HttpStatus.ok);
          final session = AuthSession.fromJson(
            jsonDecode(loginResp.body) as Map<String, Object?>,
          );

          // Deactivate Staff Member without deleting their record.
          await harness.dependencies.pool.execute(
            Sql.named(
              'UPDATE staff_members SET is_active = FALSE WHERE id = @id',
            ),
            parameters: <String, Object?>{'id': staffId},
          );

          // Unexpired access token is immediately rejected.
          final meResp = await harness.httpClient.get(
            harness.uri('/api/v1/auth/me'),
            headers: <String, String>{
              'authorization': 'Bearer ${session.accessToken}',
            },
          );
          expect(meResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(meResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.staffDeactivated,
          );

          // Refresh token is immediately rejected.
          final refreshResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{
              'content-type': 'application/json',
            },
            body: jsonEncode(
              RefreshSessionRequest(
                refreshToken: session.refreshToken,
              ).toJson(),
            ),
          );
          expect(refreshResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(refreshResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.staffDeactivated,
          );

          // Record remains in database for historical audit trails.
          final rows = await harness.dependencies.pool.execute(
            Sql.named('SELECT is_active FROM staff_members WHERE id = @id'),
            parameters: <String, Object?>{'id': staffId},
          );
          expect(rows, hasLength(1));
          expect(rows.first[0], isFalse);
        },
      );

      test(
        'RBAC middleware enforces multi-role claims, Admin/Manager role gates, '
        'and strict individual-session enforcement against Station tokens',
        () async {
          final authConfig = harness.dependencies.config.auth;

          Future<AuthSession> signIn(String email, String password) async {
            final resp = await harness.httpClient.post(
              harness.uri('/api/v1/auth/login'),
              headers: const <String, String>{
                'content-type': 'application/json',
              },
              body: jsonEncode(
                IndividualLoginRequest(
                  email: email,
                  password: password,
                ).toJson(),
              ),
            );
            expect(resp.statusCode, HttpStatus.ok);
            return AuthSession.fromJson(
              jsonDecode(resp.body) as Map<String, Object?>,
            );
          }

          await _insertStaffMember(
            harness,
            displayName: 'Jordan Manager',
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
            roles: const <StaffRole>[StaffRole.manager],
          );
          await _insertStaffMember(
            harness,
            displayName: 'Sam Multi',
            email: 'sam@shellysbistro.local',
            password: 'sam-password',
            roles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
          );

          final adminSession = await signIn(
            authConfig.bootstrapAdminEmail,
            authConfig.bootstrapAdminPassword,
          );
          final managerSession = await signIn(
            'manager@shellysbistro.local',
            'manager-password',
          );
          final cookPackagerSession = await signIn(
            'sam@shellysbistro.local',
            'sam-password',
          );

          // Multi-role JWT carries all assigned roles.
          expect(
            cookPackagerSession.staffMember.roles.toSet(),
            equals(<StaffRole>{StaffRole.cook, StaffRole.packager}),
          );
          final samClaims = _decodeJwtPayload(cookPackagerSession.accessToken);
          expect(
            (samClaims['roles']! as List<Object?>).toSet(),
            equals(<String>{'cook', 'packager'}),
          );

          // Admin-only endpoint: allows Admin, rejects Manager and Cook/Packager.
          final adminBootstrapResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/bootstrap'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(adminBootstrapResp.statusCode, HttpStatus.ok);
          final bootstrapStatus = AdminBootstrapStatus.fromJson(
            jsonDecode(adminBootstrapResp.body) as Map<String, Object?>,
          );
          expect(
            bootstrapStatus.canonicalRoles.toSet(),
            equals(StaffRole.values.toSet()),
          );

          final managerOnAdminResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/bootstrap'),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          );
          expect(managerOnAdminResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(managerOnAdminResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          final cookOnAdminResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/bootstrap'),
            headers: <String, String>{
              'authorization': 'Bearer ${cookPackagerSession.accessToken}',
            },
          );
          expect(cookOnAdminResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(cookOnAdminResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          // Unauthenticated request to role-gated endpoint returns 401.
          final unauthResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/bootstrap'),
          );
          expect(unauthResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(unauthResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.unauthenticated,
          );

          // Verify requireIndividualRoleMiddleware for Admin/Manager endpoints:
          // allows individual Admin & Manager, rejects Cook/Packager with 403
          // forbidden, and strictly rejects StationPrincipal (even with an
          // acting Admin Staff Member) with 403 individual_session_required.
          Future<Response> invokePrivilegedMiddleware(
            RequestPrincipal principal,
            Set<StaffRole> allowedRoles,
          ) async {
            final handler = const Pipeline()
                .addMiddleware(provider<RequestPrincipal>((_) => principal))
                .addMiddleware(requireIndividualRoleMiddleware(allowedRoles))
                .addHandler(
                  (_) =>
                      Response.json(body: const <String, Object?>{'ok': true}),
                );

            final server =
                await serve(handler, InternetAddress.loopbackIPv4, 0);
            try {
              final resp = await harness.httpClient.get(
                Uri(
                  scheme: 'http',
                  host: server.address.address,
                  port: server.port,
                  path: '/privileged',
                ),
              );
              return Response(
                statusCode: resp.statusCode,
                body: resp.body,
                headers: resp.headers,
              );
            } finally {
              await server.close(force: true);
            }
          }

          const managerAdminRoles = <StaffRole>{
            StaffRole.admin,
            StaffRole.manager,
          };

          final managerAllowed = await invokePrivilegedMiddleware(
            IndividualPrincipal(staffMember: managerSession.staffMember),
            managerAdminRoles,
          );
          expect(managerAllowed.statusCode, HttpStatus.ok);

          final cookRejected = await invokePrivilegedMiddleware(
            IndividualPrincipal(staffMember: cookPackagerSession.staffMember),
            managerAdminRoles,
          );
          expect(cookRejected.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(await cookRejected.body()) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          final stationRejected = await invokePrivilegedMiddleware(
            StationPrincipal(
              stationId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
              actingStaffMember: adminSession.staffMember,
            ),
            managerAdminRoles,
          );
          expect(stationRejected.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(await stationRejected.body()) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.individualSessionRequired,
          );
        },
      );
    },
  );
}
