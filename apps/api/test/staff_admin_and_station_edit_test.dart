import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

import 'helpers/api_test_harness.dart';

/// Minimal valid 1x1 PNG bytes for verifying historical media audit records
/// survive Staff Member deactivation.
final Uint8List _samplePngBytes = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _TestWsClient {
  _TestWsClient._(this._channel) {
    _subscription = _channel.stream.listen(
      (raw) {
        final decoded = jsonDecode(raw as String) as Map<String, Object?>;
        received.add(RealtimeServerMessage.fromJson(decoded));
      },
      onDone: () {
        if (!_doneCompleter.isCompleted) {
          _doneCompleter.complete();
        }
      },
      onError: (_, __) {
        if (!_doneCompleter.isCompleted) {
          _doneCompleter.complete();
        }
      },
    );
  }

  final IOWebSocketChannel _channel;
  final List<RealtimeServerMessage> received = <RealtimeServerMessage>[];
  final Completer<void> _doneCompleter = Completer<void>();
  late final StreamSubscription<Object?> _subscription;

  static Future<_TestWsClient> connect(
    ApiTestHarness harness, {
    required String bearerToken,
  }) async {
    final uri = harness.wsUri(realtimeEventsPath);
    final channel = IOWebSocketChannel.connect(
      uri,
      headers: <String, Object>{'authorization': 'Bearer $bearerToken'},
    );
    await channel.ready;
    return _TestWsClient._(channel);
  }

  Future<void> get done => _doneCompleter.future;

  int? get closeCode => _channel.closeCode;

  void send(RealtimeClientMessage message) {
    _channel.sink.add(jsonEncode(message.toJson()));
  }

  Future<void> close() async {
    await _subscription.cancel();
    await _channel.sink.close();
  }
}

Future<AuthSession> _loginAdmin(ApiTestHarness harness) async {
  final authConfig = harness.dependencies.config.auth;
  return _login(
    harness,
    email: authConfig.bootstrapAdminEmail,
    password: authConfig.bootstrapAdminPassword,
  );
}

Future<AuthSession> _login(
  ApiTestHarness harness, {
  required String email,
  required String password,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/auth/login'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok, reason: resp.body);
  return AuthSession.fromJson(jsonDecode(resp.body) as Map<String, Object?>);
}

Future<StationSession> _provisionAndPairStation(
  ApiTestHarness harness, {
  required String adminAccessToken,
  String name = 'Main Kitchen',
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
  expect(createResp.statusCode, HttpStatus.created, reason: createResp.body);
  final station = StationSummary.fromJson(
    jsonDecode(createResp.body) as Map<String, Object?>,
  );

  final codeResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
    headers: <String, String>{
      'authorization': 'Bearer $adminAccessToken',
    },
  );
  expect(codeResp.statusCode, HttpStatus.ok, reason: codeResp.body);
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
  expect(pairResp.statusCode, HttpStatus.ok, reason: pairResp.body);
  return StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
}

void main() {
  group(
    'Staff Admin CRUD & Station Edit/Re-pair '
    '(Seam 1: live HTTP + WebSocket + Postgres + MinIO)',
    () {
      late ApiTestHarness harness;

      setUpAll(() async {
        harness = await ApiTestHarness.start(
          initialTimeUtc: DateTime.utc(2026, 12, 9, 14),
        );
      });

      tearDownAll(() async {
        await harness.dispose();
      });

      setUp(() async {
        harness.clock.set(DateTime.utc(2026, 12, 9, 14));
        await harness.resetState();
      });

      test(
        'Admin creates PIN-only Cook/Packager and email+password '
        'Manager/Driver/Admin, rejects missing credentials or duplicate '
        'case-insensitive emails, and enforces Manager read-only & Station '
        'rejection on list/create',
        () async {
          final adminSession = await _loginAdmin(harness);
          final stationSession = await _provisionAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
          );

          // Create PIN-only Cook/Packager with no email and no password.
          final createCookResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Sam Cook',
                roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
                pin: '4829',
              ).toJson(),
            ),
          );
          expect(
            createCookResp.statusCode,
            HttpStatus.created,
            reason: createCookResp.body,
          );
          final cook = StaffMemberSummary.fromJson(
            jsonDecode(createCookResp.body) as Map<String, Object?>,
          );
          expect(cook.displayName, 'Sam Cook');
          expect(cook.email, isNull);
          expect(
            cook.roles,
            equals(const <StaffRole>[StaffRole.cook, StaffRole.packager]),
          );
          expect(cook.isActive, isTrue);
          expect(cook.hasPassword, isFalse);
          expect(cook.hasPin, isTrue);

          // PIN-only Cook immediately appears on Station roster and verifies
          // their 4-digit PIN cleanly.
          final rosterResp = await harness.httpClient.get(
            harness.uri('/api/v1/stations/roster'),
            headers: <String, String>{
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
          );
          expect(rosterResp.statusCode, HttpStatus.ok);
          final roster = StationRosterResponse.fromJson(
            jsonDecode(rosterResp.body) as Map<String, Object?>,
          );
          expect(roster.staffMembers.map((m) => m.id), contains(cook.id));

          final pinVerifyResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(
                staffMemberId: cook.id,
                pin: '4829',
              ).toJson(),
            ),
          );
          expect(pinVerifyResp.statusCode, HttpStatus.ok);

          // Creating Manager, Driver, or Admin without email+password fails
          // with 400 validation_error.
          for (final privilegedRole in const <StaffRole>[
            StaffRole.admin,
            StaffRole.manager,
            StaffRole.driver,
          ]) {
            final missingEmailResp = await harness.httpClient.post(
              harness.uri('/api/v1/admin/staff'),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${adminSession.accessToken}',
              },
              body: jsonEncode(
                CreateStaffMemberRequest(
                  displayName: 'Missing Email ${privilegedRole.displayName}',
                  roles: <StaffRole>[privilegedRole],
                  pin: '1111',
                ).toJson(),
              ),
            );
            expect(missingEmailResp.statusCode, HttpStatus.badRequest);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(missingEmailResp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.validationError,
            );
          }

          // Create Manager with email+password and optional PIN.
          final createManagerResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Jordan Manager',
                email: 'Jordan@ShellysBistro.Local',
                password: 'manager-password',
                pin: '7777',
                roles: <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          expect(createManagerResp.statusCode, HttpStatus.created);
          final manager = StaffMemberSummary.fromJson(
            jsonDecode(createManagerResp.body) as Map<String, Object?>,
          );
          expect(manager.email, 'jordan@shellysbistro.local');
          expect(manager.hasPassword, isTrue);
          expect(manager.hasPin, isTrue);

          // Duplicate case-insensitive email is rejected with 409
          // email_already_in_use.
          final duplicateEmailResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Duplicate Jordan',
                email: 'JORDAN@shellysbistro.local',
                password: 'another-password',
                roles: <StaffRole>[StaffRole.driver],
              ).toJson(),
            ),
          );
          expect(duplicateEmailResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(duplicateEmailResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.emailAlreadyInUse,
          );

          // Create Driver without PIN (email + password only).
          final createDriverResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Maya Driver',
                email: 'maya@shellysbistro.local',
                password: 'driver-password',
                roles: <StaffRole>[StaffRole.driver],
              ).toJson(),
            ),
          );
          expect(createDriverResp.statusCode, HttpStatus.created);
          final driver = StaffMemberSummary.fromJson(
            jsonDecode(createDriverResp.body) as Map<String, Object?>,
          );
          expect(driver.hasPassword, isTrue);
          expect(driver.hasPin, isFalse);

          // Admin and Manager can list all Staff Members; Driver gets 403
          // forbidden; Station token gets 403 individual_session_required.
          final adminListResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(adminListResp.statusCode, HttpStatus.ok);
          final adminList = StaffMemberListResponse.fromJson(
            jsonDecode(adminListResp.body) as Map<String, Object?>,
          );
          expect(
            adminList.staffMembers.map((m) => m.id).toSet(),
            equals(<String>{
              adminSession.staffMember.id,
              cook.id,
              manager.id,
              driver.id,
            }),
          );

          final managerSession = await _login(
            harness,
            email: 'jordan@shellysbistro.local',
            password: 'manager-password',
          );
          final managerListResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          );
          expect(managerListResp.statusCode, HttpStatus.ok);

          // Manager cannot create Staff Members.
          final managerCreateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Blocked Cook',
                roles: <StaffRole>[StaffRole.cook],
                pin: '2222',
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

          // Driver cannot list Staff Members.
          final driverSession = await _login(
            harness,
            email: 'maya@shellysbistro.local',
            password: 'driver-password',
          );
          final driverListResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/staff'),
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

          // Station token is rejected on both GET and POST /api/v1/admin/staff.
          final stationListResp = await harness.httpClient.get(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
          );
          expect(stationListResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stationListResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.individualSessionRequired,
          );

          final stationCreateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Station Rogue',
                roles: <StaffRole>[StaffRole.cook],
                pin: '3333',
              ).toJson(),
            ),
          );
          expect(stationCreateResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stationCreateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.individualSessionRequired,
          );
        },
      );

      test(
        'Admin directly sets/resets 4-digit PINs without enforcing global PIN '
        'uniqueness, updates profile/email/Roles with duplicate email guard, '
        'and password reset or Role change immediately revokes refresh tokens '
        'and drops live individual WebSockets',
        () async {
          final adminSession = await _loginAdmin(harness);
          final stationSession = await _provisionAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
          );

          // Create two Cooks; give Cook A PIN 1357 and Cook B PIN 2468, then
          // reset Cook B to the exact same PIN 1357 (allowed by spec).
          final cookAResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Cook Alpha',
                roles: <StaffRole>[StaffRole.cook],
                pin: '1357',
              ).toJson(),
            ),
          );
          final cookA = StaffMemberSummary.fromJson(
            jsonDecode(cookAResp.body) as Map<String, Object?>,
          );

          final cookBResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Cook Beta',
                roles: <StaffRole>[StaffRole.packager],
                pin: '2468',
              ).toJson(),
            ),
          );
          final cookB = StaffMemberSummary.fromJson(
            jsonDecode(cookBResp.body) as Map<String, Object?>,
          );

          // Reset Cook B's PIN to match Cook A's PIN ('1357').
          final resetPinResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${cookB.id}/reset_pin'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(const ResetStaffPinRequest(pin: '1357').toJson()),
          );
          expect(
            resetPinResp.statusCode,
            HttpStatus.ok,
            reason: resetPinResp.body,
          );
          final updatedCookB = StaffMemberSummary.fromJson(
            jsonDecode(resetPinResp.body) as Map<String, Object?>,
          );
          expect(updatedCookB.hasPin, isTrue);

          // Both Cook A and Cook B verify PIN '1357' on the shared Station.
          for (final id in <String>[cookA.id, cookB.id]) {
            final verifyResp = await harness.httpClient.post(
              harness.uri('/api/v1/stations/pin/verify'),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${stationSession.deviceToken}',
              },
              body: jsonEncode(
                VerifyStationPinRequest(staffMemberId: id, pin: '1357')
                    .toJson(),
              ),
            );
            expect(verifyResp.statusCode, HttpStatus.ok);
          }

          // Invalid PIN rejected with 400 validation_error.
          final badPinResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${cookB.id}/reset_pin'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(const ResetStaffPinRequest(pin: '12a4').toJson()),
          );
          expect(badPinResp.statusCode, HttpStatus.badRequest);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(badPinResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.validationError,
          );

          // Upgrading PIN-only Cook A to Driver without password fails until a
          // password is set.
          final upgradeWithoutPasswordResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/${cookA.id}'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStaffMemberRequest(
                displayName: 'Cook Alpha',
                email: 'alpha@shellysbistro.local',
                roles: <StaffRole>[StaffRole.cook, StaffRole.driver],
              ).toJson(),
            ),
          );
          expect(upgradeWithoutPasswordResp.statusCode, HttpStatus.badRequest);

          // Create a Manager with email+password, log in, and connect a live
          // individual WebSocket.
          final createManagerResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Jordan Manager',
                email: 'jordan@shellysbistro.local',
                password: 'initial-password',
                roles: <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          final manager = StaffMemberSummary.fromJson(
            jsonDecode(createManagerResp.body) as Map<String, Object?>,
          );

          final managerSession1 = await _login(
            harness,
            email: 'jordan@shellysbistro.local',
            password: 'initial-password',
          );
          final ws1 = await _TestWsClient.connect(
            harness,
            bearerToken: managerSession1.accessToken,
          );
          addTearDown(ws1.close);
          ws1.send(
            const SubscribeTopicsMessage(
              topics: <EventTopic>[EventTopic.checklists],
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));

          // Duplicate email conflict on PATCH returns 409 email_already_in_use.
          final dupUpdateResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/${manager.id}'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              UpdateStaffMemberRequest(
                displayName: 'Jordan Manager',
                email: harness.dependencies.config.auth.bootstrapAdminEmail
                    .toUpperCase(),
                roles: const <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          expect(dupUpdateResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(dupUpdateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.emailAlreadyInUse,
          );

          // Modifying Roles immediately revokes active refresh tokens and drops
          // live individual WebSocket connections.
          final roleChangeResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/${manager.id}'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStaffMemberRequest(
                displayName: 'Jordan Senior',
                email: 'jordan@shellysbistro.local',
                roles: <StaffRole>[StaffRole.manager, StaffRole.cook],
              ).toJson(),
            ),
          );
          expect(roleChangeResp.statusCode, HttpStatus.ok);
          final updatedManager = StaffMemberSummary.fromJson(
            jsonDecode(roleChangeResp.body) as Map<String, Object?>,
          );
          expect(updatedManager.displayName, 'Jordan Senior');
          expect(
            updatedManager.roles,
            equals(const <StaffRole>[StaffRole.manager, StaffRole.cook]),
          );

          await ws1.done.timeout(const Duration(seconds: 2));
          expect(ws1.closeCode, realtimeAuthRevokedCloseCode);
          expect(
            ws1.received.whereType<RealtimeErrorMessage>().any(
                  (msg) => msg.error.code == ApiErrorCodes.tokenRevoked,
                ),
            isTrue,
          );

          final revokedRefreshAfterRoleResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              RefreshSessionRequest(refreshToken: managerSession1.refreshToken)
                  .toJson(),
            ),
          );
          expect(
            revokedRefreshAfterRoleResp.statusCode,
            HttpStatus.unauthorized,
          );
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(revokedRefreshAfterRoleResp.body)
                  as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.tokenRevoked,
          );

          // Log back in, open a new WebSocket, and reset password -> old
          // password fails, new password works, refresh token revoked, and
          // WebSocket immediately drops.
          final managerSession2 = await _login(
            harness,
            email: 'jordan@shellysbistro.local',
            password: 'initial-password',
          );
          final ws2 = await _TestWsClient.connect(
            harness,
            bearerToken: managerSession2.accessToken,
          );
          addTearDown(ws2.close);

          final resetPasswordResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${manager.id}/reset_password'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const ResetStaffPasswordRequest(password: 'updated-password-99')
                  .toJson(),
            ),
          );
          expect(resetPasswordResp.statusCode, HttpStatus.ok);

          await ws2.done.timeout(const Duration(seconds: 2));
          expect(ws2.closeCode, realtimeAuthRevokedCloseCode);

          final revokedRefreshAfterPwResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              RefreshSessionRequest(refreshToken: managerSession2.refreshToken)
                  .toJson(),
            ),
          );
          expect(revokedRefreshAfterPwResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(revokedRefreshAfterPwResp.body)
                  as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.tokenRevoked,
          );

          // Old password fails; new password succeeds.
          final oldPasswordResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              const IndividualLoginRequest(
                email: 'jordan@shellysbistro.local',
                password: 'initial-password',
              ).toJson(),
            ),
          );
          expect(oldPasswordResp.statusCode, HttpStatus.unauthorized);

          final managerSession3 = await _login(
            harness,
            email: 'jordan@shellysbistro.local',
            password: 'updated-password-99',
          );
          expect(managerSession3.staffMember.id, manager.id);
        },
      );

      test(
        'deactivating a Staff Member revokes refresh tokens, drops live '
        'WebSockets, hides them from Station rosters while preserving '
        'historical audit records, and reactivation restores login and roster',
        () async {
          final adminSession = await _loginAdmin(harness);
          final stationSession = await _provisionAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
          );

          final createResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Alex Line',
                email: 'alex@shellysbistro.local',
                password: 'alex-password-1',
                pin: '5678',
                roles: <StaffRole>[StaffRole.cook, StaffRole.driver],
              ).toJson(),
            ),
          );
          expect(createResp.statusCode, HttpStatus.created);
          final staff = StaffMemberSummary.fromJson(
            jsonDecode(createResp.body) as Map<String, Object?>,
          );

          final staffSession = await _login(
            harness,
            email: 'alex@shellysbistro.local',
            password: 'alex-password-1',
          );

          // Upload a media object attributed to Alex to verify historical
          // audit records survive deactivation intact.
          final uploadResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${staffSession.accessToken}',
              'content-type': MediaContentType.png.wireValue,
            },
            body: _samplePngBytes,
          );
          expect(uploadResp.statusCode, HttpStatus.created);
          final uploadedMedia = MediaObjectSummary.fromJson(
            jsonDecode(uploadResp.body) as Map<String, Object?>,
          );
          expect(uploadedMedia.staffMemberId, staff.id);

          final ws = await _TestWsClient.connect(
            harness,
            bearerToken: staffSession.accessToken,
          );
          addTearDown(ws.close);

          // Confirm Alex appears on Station roster before deactivation.
          final rosterBefore = StationRosterResponse.fromJson(
            jsonDecode(
              (await harness.httpClient.get(
                harness.uri('/api/v1/stations/roster'),
                headers: <String, String>{
                  'authorization': 'Bearer ${stationSession.deviceToken}',
                },
              ))
                  .body,
            ) as Map<String, Object?>,
          );
          expect(
            rosterBefore.staffMembers.map((m) => m.id),
            contains(staff.id),
          );

          // Deactivate Alex.
          final deactivateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${staff.id}/deactivate'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(
            deactivateResp.statusCode,
            HttpStatus.ok,
            reason: deactivateResp.body,
          );
          final deactivated = StaffMemberSummary.fromJson(
            jsonDecode(deactivateResp.body) as Map<String, Object?>,
          );
          expect(deactivated.isActive, isFalse);

          // Live individual WebSocket immediately drops.
          await ws.done.timeout(const Duration(seconds: 2));
          expect(ws.closeCode, realtimeAuthRevokedCloseCode);

          // Refresh token is revoked and login fails with staff_deactivated.
          final refreshResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/refresh'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              RefreshSessionRequest(refreshToken: staffSession.refreshToken)
                  .toJson(),
            ),
          );
          expect(refreshResp.statusCode, HttpStatus.unauthorized);

          final loginAfterDeactivateResp = await harness.httpClient.post(
            harness.uri('/api/v1/auth/login'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              const IndividualLoginRequest(
                email: 'alex@shellysbistro.local',
                password: 'alex-password-1',
              ).toJson(),
            ),
          );
          expect(loginAfterDeactivateResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(loginAfterDeactivateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.staffDeactivated,
          );

          // Hidden from Station roster & Station PIN verify fails.
          final rosterAfter = StationRosterResponse.fromJson(
            jsonDecode(
              (await harness.httpClient.get(
                harness.uri('/api/v1/stations/roster'),
                headers: <String, String>{
                  'authorization': 'Bearer ${stationSession.deviceToken}',
                },
              ))
                  .body,
            ) as Map<String, Object?>,
          );
          expect(
            rosterAfter.staffMembers.map((m) => m.id),
            isNot(contains(staff.id)),
          );

          final pinWhileDeactivatedResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(staffMemberId: staff.id, pin: '5678')
                  .toJson(),
            ),
          );
          expect(pinWhileDeactivatedResp.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(pinWhileDeactivatedResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.staffDeactivated,
          );

          // Historical media audit record remains intact.
          final mediaMetaResp = await harness.httpClient.get(
            harness.uri(mediaMetadataPath(uploadedMedia.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(mediaMetaResp.statusCode, HttpStatus.ok);
          expect(
            MediaObjectSummary.fromJson(
              jsonDecode(mediaMetaResp.body) as Map<String, Object?>,
            ).staffMemberId,
            staff.id,
          );

          // Reactivate Alex -> login and Station roster eligibility restored.
          final reactivateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${staff.id}/reactivate'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(reactivateResp.statusCode, HttpStatus.ok);
          final reactivated = StaffMemberSummary.fromJson(
            jsonDecode(reactivateResp.body) as Map<String, Object?>,
          );
          expect(reactivated.isActive, isTrue);

          final reloggedIn = await _login(
            harness,
            email: 'alex@shellysbistro.local',
            password: 'alex-password-1',
          );
          expect(reloggedIn.staffMember.id, staff.id);

          final rosterRestored = StationRosterResponse.fromJson(
            jsonDecode(
              (await harness.httpClient.get(
                harness.uri('/api/v1/stations/roster'),
                headers: <String, String>{
                  'authorization': 'Bearer ${stationSession.deviceToken}',
                },
              ))
                  .body,
            ) as Map<String, Object?>,
          );
          expect(
            rosterRestored.staffMembers.map((m) => m.id),
            contains(staff.id),
          );

          final pinRestoredResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pin/verify'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
            body: jsonEncode(
              VerifyStationPinRequest(staffMemberId: staff.id, pin: '5678')
                  .toJson(),
            ),
          );
          expect(pinRestoredResp.statusCode, HttpStatus.ok);
        },
      );

      test(
        'enforces cannot_deactivate_self and last_admin_required guards, and '
        'rejects Manager and Station tokens on all Staff mutation endpoints',
        () async {
          final admin1Session = await _loginAdmin(harness);
          final admin1Id = admin1Session.staffMember.id;
          final stationSession = await _provisionAndPairStation(
            harness,
            adminAccessToken: admin1Session.accessToken,
          );

          // Self-deactivation is rejected with 409 cannot_deactivate_self.
          final selfDeactivateResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/$admin1Id/deactivate'),
            headers: <String, String>{
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
          );
          expect(selfDeactivateResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(selfDeactivateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.cannotDeactivateSelf,
          );

          // Removing Admin role from the last active Admin returns 409
          // last_admin_required.
          final demoteLastAdminResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/$admin1Id'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
            body: jsonEncode(
              UpdateStaffMemberRequest(
                displayName: 'Bistro Admin',
                email: admin1Session.staffMember.email,
                roles: const <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          expect(demoteLastAdminResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(demoteLastAdminResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.lastAdminRequired,
          );

          // Create a second active Admin; now Admin 1 can deactivate Admin 2,
          // and Admin 2 can also be demoted when another active Admin exists.
          final createAdmin2Resp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Second Admin',
                email: 'admin2@shellysbistro.local',
                password: 'admin2-password',
                roles: <StaffRole>[StaffRole.admin],
              ).toJson(),
            ),
          );
          final admin2 = StaffMemberSummary.fromJson(
            jsonDecode(createAdmin2Resp.body) as Map<String, Object?>,
          );

          // Admin 1 still cannot deactivate themselves even when a second
          // Admin exists.
          final stillSelfResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/$admin1Id/deactivate'),
            headers: <String, String>{
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
          );
          expect(stillSelfResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stillSelfResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.cannotDeactivateSelf,
          );

          // Admin 1 deactivates Admin 2 cleanly.
          final deactivateAdmin2Resp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${admin2.id}/deactivate'),
            headers: <String, String>{
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
          );
          expect(deactivateAdmin2Resp.statusCode, HttpStatus.ok);

          // With Admin 2 deactivated, Admin 1 is once again the last active
          // Admin and cannot lose the Admin role.
          final stillLastAdminResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/$admin1Id'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
            body: jsonEncode(
              UpdateStaffMemberRequest(
                displayName: 'Bistro Admin',
                email: admin1Session.staffMember.email,
                roles: const <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          expect(stillLastAdminResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stillLastAdminResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.lastAdminRequired,
          );

          // Create a Manager and verify Manager (403 forbidden) and Station
          // (403 individual_session_required) are rejected across every Staff
          // mutation route.
          final createManagerResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin1Session.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Read-Only Manager',
                email: 'manager@shellysbistro.local',
                password: 'manager-password',
                roles: <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          final manager = StaffMemberSummary.fromJson(
            jsonDecode(createManagerResp.body) as Map<String, Object?>,
          );
          final managerSession = await _login(
            harness,
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
          );

          Future<List<http.Response>> sendAllStaffMutations(
            String bearerToken,
          ) async {
            final headers = <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer $bearerToken',
            };
            return <http.Response>[
              await harness.httpClient.patch(
                harness.uri('/api/v1/admin/staff/${manager.id}'),
                headers: headers,
                body: jsonEncode(
                  const UpdateStaffMemberRequest(
                    displayName: 'Tampered',
                    email: 'manager@shellysbistro.local',
                    roles: <StaffRole>[StaffRole.manager],
                  ).toJson(),
                ),
              ),
              await harness.httpClient.post(
                harness.uri('/api/v1/admin/staff/${manager.id}/reset_pin'),
                headers: headers,
                body: jsonEncode(
                  const ResetStaffPinRequest(pin: '1111').toJson(),
                ),
              ),
              await harness.httpClient.post(
                harness.uri('/api/v1/admin/staff/${manager.id}/reset_password'),
                headers: headers,
                body: jsonEncode(
                  const ResetStaffPasswordRequest(password: 'hacked-password-1')
                      .toJson(),
                ),
              ),
              await harness.httpClient.post(
                harness.uri('/api/v1/admin/staff/${manager.id}/deactivate'),
                headers: headers,
              ),
              await harness.httpClient.post(
                harness.uri('/api/v1/admin/staff/${admin2.id}/reactivate'),
                headers: headers,
              ),
            ];
          }

          for (final resp in await sendAllStaffMutations(
            managerSession.accessToken,
          )) {
            expect(resp.statusCode, HttpStatus.forbidden);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(resp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.forbidden,
            );
          }

          for (final resp in await sendAllStaffMutations(
            stationSession.deviceToken,
          )) {
            expect(resp.statusCode, HttpStatus.forbidden);
            expect(
              ApiErrorEnvelope.fromJson(
                jsonDecode(resp.body) as Map<String, Object?>,
              ).error.code,
              ApiErrorCodes.individualSessionRequired,
            );
          }
        },
      );

      test(
        'Admin edits existing Station config (name, defaultView, idle timeout) '
        'and re-pairs a revoked Station onto a replacement tablet; Manager and '
        'Station tokens are rejected on PATCH',
        () async {
          final adminSession = await _loginAdmin(harness);
          final stationSession = await _provisionAndPairStation(
            harness,
            adminAccessToken: adminSession.accessToken,
          );
          final stationId = stationSession.station.id;

          // Create a Manager to verify read-only boundary on Station edit.
          await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Station Viewer',
                email: 'viewer@shellysbistro.local',
                password: 'viewer-password-1',
                roles: <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          final managerSession = await _login(
            harness,
            email: 'viewer@shellysbistro.local',
            password: 'viewer-password-1',
          );

          // Manager gets 403 forbidden on PATCH /api/v1/admin/stations/:id.
          final managerEditResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/stations/$stationId'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStationRequest(
                name: 'Blocked Edit',
                defaultView: StationDefaultView.packaging,
                idleTimeoutSeconds: 90,
              ).toJson(),
            ),
          );
          expect(managerEditResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(managerEditResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          // Station token gets 403 individual_session_required.
          final stationEditResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/stations/$stationId'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${stationSession.deviceToken}',
            },
            body: jsonEncode(
              const UpdateStationRequest(
                name: 'Rogue Edit',
                defaultView: StationDefaultView.packaging,
                idleTimeoutSeconds: 90,
              ).toJson(),
            ),
          );
          expect(stationEditResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stationEditResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.individualSessionRequired,
          );

          // Invalid inputs return 400 validation_error; unknown ID returns 404.
          final badTimeoutResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/stations/$stationId'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStationRequest(
                name: 'Main Kitchen',
                defaultView: StationDefaultView.kitchen,
                idleTimeoutSeconds: 0,
              ).toJson(),
            ),
          );
          expect(badTimeoutResp.statusCode, HttpStatus.badRequest);

          final missingStationResp = await harness.httpClient.patch(
            harness.uri(
              '/api/v1/admin/stations/99999999-9999-4999-8999-999999999999',
            ),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStationRequest(
                name: 'Missing',
                defaultView: StationDefaultView.kitchen,
                idleTimeoutSeconds: 60,
              ).toJson(),
            ),
          );
          expect(missingStationResp.statusCode, HttpStatus.notFound);

          // Admin edits Station name, defaultView, and idleTimeoutSeconds.
          harness.clock.advance(const Duration(minutes: 1));
          final editResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/stations/$stationId'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStationRequest(
                name: 'Line 2 Packaging',
                defaultView: StationDefaultView.packaging,
                idleTimeoutSeconds: 120,
              ).toJson(),
            ),
          );
          expect(editResp.statusCode, HttpStatus.ok, reason: editResp.body);
          final edited = StationSummary.fromJson(
            jsonDecode(editResp.body) as Map<String, Object?>,
          );
          expect(edited.id, stationId);
          expect(edited.name, 'Line 2 Packaging');
          expect(edited.defaultView, StationDefaultView.packaging);
          expect(edited.idleTimeoutSeconds, 120);
          expect(edited.status, StationStatus.active);

          // Paired Station sees the updated configuration on GET /stations/me.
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
          expect(currentStation.name, 'Line 2 Packaging');
          expect(currentStation.defaultView, StationDefaultView.packaging);
          expect(currentStation.idleTimeoutSeconds, 120);

          // Revoke the Station, generate a fresh pairing code, and re-pair a
          // replacement tablet without deleting or replacing the Station ID.
          final revokeResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/$stationId/revoke'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(revokeResp.statusCode, HttpStatus.ok);
          expect(
            StationSummary.fromJson(
              jsonDecode(revokeResp.body) as Map<String, Object?>,
            ).status,
            StationStatus.revoked,
          );

          final repairCodeResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/stations/$stationId/pairing_code'),
            headers: <String, String>{
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
          );
          expect(repairCodeResp.statusCode, HttpStatus.ok);
          final repairCode = StationPairingCode.fromJson(
            jsonDecode(repairCodeResp.body) as Map<String, Object?>,
          );

          final repairPairResp = await harness.httpClient.post(
            harness.uri('/api/v1/stations/pair'),
            headers: const <String, String>{'content-type': 'application/json'},
            body: jsonEncode(
              PairStationRequest(pairingCode: repairCode.pairingCode).toJson(),
            ),
          );
          expect(repairPairResp.statusCode, HttpStatus.ok);
          final repairedSession = StationSession.fromJson(
            jsonDecode(repairPairResp.body) as Map<String, Object?>,
          );
          expect(repairedSession.station.id, stationId);
          expect(repairedSession.station.name, 'Line 2 Packaging');
          expect(
            repairedSession.station.defaultView,
            StationDefaultView.packaging,
          );
          expect(repairedSession.station.idleTimeoutSeconds, 120);
          expect(repairedSession.station.status, StationStatus.active);
          expect(repairedSession.station.revokedAtUtc, isNull);
          expect(
            repairedSession.deviceToken,
            isNot(stationSession.deviceToken),
          );
        },
      );

      test(
        'Admin cannot update an email-only Manager to Cook while clearing '
        'their email when no PIN is configured, but can after setting a PIN',
        () async {
          final adminSession = await _loginAdmin(harness);

          final createManagerResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const CreateStaffMemberRequest(
                displayName: 'Email Only Manager',
                email: 'email-only-manager@shellysbistro.local',
                password: 'manager-password-1',
                roles: <StaffRole>[StaffRole.manager],
              ).toJson(),
            ),
          );
          expect(
            createManagerResp.statusCode,
            HttpStatus.created,
            reason: createManagerResp.body,
          );
          final manager = StaffMemberSummary.fromJson(
            jsonDecode(createManagerResp.body) as Map<String, Object?>,
          );
          expect(manager.hasPassword, isTrue);
          expect(manager.hasPin, isFalse);

          // Changing to Cook and clearing email leaves neither email+password
          // nor PIN, so the update must fail with 400 validation_error.
          final orphanedUpdateResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/${manager.id}'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStaffMemberRequest(
                displayName: 'Email Only Manager',
                roles: <StaffRole>[StaffRole.cook],
              ).toJson(),
            ),
          );
          expect(
            orphanedUpdateResp.statusCode,
            HttpStatus.badRequest,
            reason: orphanedUpdateResp.body,
          );
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(orphanedUpdateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.validationError,
          );

          // Once a PIN is configured, changing to Cook and clearing email
          // succeeds cleanly.
          final setPinResp = await harness.httpClient.post(
            harness.uri('/api/v1/admin/staff/${manager.id}/reset_pin'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(const ResetStaffPinRequest(pin: '4321').toJson()),
          );
          expect(setPinResp.statusCode, HttpStatus.ok, reason: setPinResp.body);

          final validUpdateResp = await harness.httpClient.patch(
            harness.uri('/api/v1/admin/staff/${manager.id}'),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminSession.accessToken}',
            },
            body: jsonEncode(
              const UpdateStaffMemberRequest(
                displayName: 'Email Only Manager',
                roles: <StaffRole>[StaffRole.cook],
              ).toJson(),
            ),
          );
          expect(
            validUpdateResp.statusCode,
            HttpStatus.ok,
            reason: validUpdateResp.body,
          );
          final updated = StaffMemberSummary.fromJson(
            jsonDecode(validUpdateResp.body) as Map<String, Object?>,
          );
          expect(updated.email, isNull);
          expect(updated.roles, equals(const <StaffRole>[StaffRole.cook]));
          expect(updated.hasPin, isTrue);
        },
      );
    },
  );
}
