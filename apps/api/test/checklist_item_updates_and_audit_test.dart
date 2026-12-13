import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

import 'helpers/api_test_harness.dart';

Future<AuthSession> _loginStaff(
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
  expect(resp.statusCode, HttpStatus.ok);
  return AuthSession.fromJson(jsonDecode(resp.body) as Map<String, Object?>);
}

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

Future<({String id, AuthSession? session})> _insertStaff(
  ApiTestHarness harness, {
  required String displayName,
  required List<StaffRole> roles,
  String? email,
  String? password,
  String? pin,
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
        TRUE,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'email': TypedValue(Type.text, email?.toLowerCase()),
      'passwordHash': TypedValue(Type.text, passwordHash),
      'pinHash': TypedValue(Type.text, pinHash),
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

  AuthSession? session;
  if (email != null && password != null) {
    final resp = await harness.httpClient.post(
      harness.uri('/api/v1/auth/login'),
      headers: const <String, String>{'content-type': 'application/json'},
      body: jsonEncode(
        IndividualLoginRequest(email: email, password: password).toJson(),
      ),
    );
    expect(resp.statusCode, HttpStatus.ok);
    session = AuthSession.fromJson(
      jsonDecode(resp.body) as Map<String, Object?>,
    );
  }
  return (id: staffId, session: session);
}

Future<StationSession> _createAndPairStation(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
  required StationDefaultView defaultView,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateStationRequest(name: name, defaultView: defaultView).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created);
  final station = StationSummary.fromJson(
    jsonDecode(createResp.body) as Map<String, Object?>,
  );

  final codeResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
    headers: <String, String>{'authorization': 'Bearer $adminToken'},
  );
  expect(codeResp.statusCode, HttpStatus.ok);
  final code = StationPairingCode.fromJson(
    jsonDecode(codeResp.body) as Map<String, Object?>,
  );

  final pairResp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pair'),
    headers: const <String, String>{'content-type': 'application/json'},
    body:
        jsonEncode(PairStationRequest(pairingCode: code.pairingCode).toJson()),
  );
  expect(pairResp.statusCode, HttpStatus.ok);
  return StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
}

Future<StationActingSession> _verifyPin(
  ApiTestHarness harness, {
  required String deviceToken,
  required String staffMemberId,
  required String pin,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pin/verify'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $deviceToken',
    },
    body: jsonEncode(
      VerifyStationPinRequest(staffMemberId: staffMemberId, pin: pin).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok);
  return StationActingSession.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<ChecklistTemplate> _createTemplate(
  ApiTestHarness harness, {
  required String adminToken,
  required CreateChecklistTemplateRequest request,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri(checklistTemplatesPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(request.toJson()),
  );
  expect(resp.statusCode, HttpStatus.created, reason: resp.body);
  return ChecklistTemplate.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<ChecklistRunDetail> _startAdHocRun(
  ApiTestHarness harness, {
  required String token,
  required String templateId,
  DateTime? dueAtUtc,
  String? actingStaffToken,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri(checklistRunsPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $token',
      if (actingStaffToken != null) actingStaffTokenHeader: actingStaffToken,
    },
    body: jsonEncode(
      StartAdHocChecklistRunRequest(
        templateId: templateId,
        dueAtUtc: dueAtUtc,
      ).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.created, reason: resp.body);
  return ChecklistRunDetail.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<({IOWebSocketChannel channel, Stream<RealtimeServerMessage> messages})>
    _subscribeTopics(
  ApiTestHarness harness, {
  required String token,
  required List<EventTopic> topics,
}) async {
  final wsUri = harness.wsUri(
    realtimeEventsPath,
    queryParameters: <String, String>{realtimeAuthTokenQueryParam: token},
  );
  final channel = IOWebSocketChannel.connect(wsUri);
  await channel.ready;
  final stream = channel.stream
      .map(
        (raw) => RealtimeServerMessage.fromJson(
          jsonDecode(raw as String) as Map<String, Object?>,
        ),
      )
      .asBroadcastStream();
  channel.sink.add(jsonEncode(SubscribeTopicsMessage(topics: topics).toJson()));
  final ack = await stream.firstWhere((msg) => msg is SubscribedMessage);
  expect(ack, isA<SubscribedMessage>());
  return (channel: channel, messages: stream);
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      // 2026-07-06 08:30 America/Winnipeg (CDT, UTC-5) = 13:30 UTC
      initialTimeUtc: DateTime.utc(2026, 7, 6, 13, 30),
    );
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 7, 6, 13, 30));
    await harness.resetState();
  });

  group(
    'Collaborative Checklist Run item updates, RBAC & validation '
    '(Seam 1: real PostgreSQL)',
    () {
      test(
        'enforces requireActingStaff, cross-Station mismatch, and role '
        'authorization while permitting Admin/Manager and eligible Staff '
        'Members',
        () async {
          final admin = await _loginAdmin(harness);
          final cook = await _insertStaff(
            harness,
            displayName: 'Sam Cook',
            roles: const <StaffRole>[StaffRole.cook],
            email: 'sam@shellysbistro.local',
            password: 'cook-password-1',
            pin: '1111',
          );
          final packager = await _insertStaff(
            harness,
            displayName: 'Pat Packager',
            roles: const <StaffRole>[StaffRole.packager],
            email: 'pat@shellysbistro.local',
            password: 'pack-password-1',
            pin: '2222',
          );
          final manager = await _insertStaff(
            harness,
            displayName: 'Jordan Manager',
            roles: const <StaffRole>[StaffRole.manager],
            email: 'jordan@shellysbistro.local',
            password: 'mgr-password-1',
          );

          final kitchenStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );
          final packStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Pack Line',
            defaultView: StationDefaultView.packaging,
          );

          final template = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Kitchen Opening',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Turn on ovens',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Check cooler temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 0,
                  maxValue: 4,
                ),
              ],
            ),
          );

          final run = await _startAdHocRun(
            harness,
            token: cook.session!.accessToken,
            templateId: template.id,
          );
          final firstItem = run.items.first;
          final patchUri = harness.uri(
            checklistRunItemPath(run.run.id, firstItem.id),
          );

          // Unattributed Station token -> 403 acting_staff_required
          final unattributedResp = await harness.httpClient.patch(
            patchUri,
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
              ).toJson(),
            ),
          );
          expect(unattributedResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(unattributedResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.actingStaffRequired),
          );

          // Cross-station acting token -> 403 acting_staff_station_mismatch
          final packStationCookPin = await _verifyPin(
            harness,
            deviceToken: packStation.deviceToken,
            staffMemberId: cook.id,
            pin: '1111',
          );
          final mismatchResp = await harness.httpClient.patch(
            patchUri,
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: packStationCookPin.actingToken,
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
              ).toJson(),
            ),
          );
          expect(mismatchResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(mismatchResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.actingStaffStationMismatch),
          );

          // Role-mismatch individual Staff Member (Packager on Cook-only run)
          final packagerResp = await harness.httpClient.patch(
            patchUri,
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${packager.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
              ).toJson(),
            ),
          );
          expect(packagerResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(packagerResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.forbidden),
          );

          // Role-mismatch PIN-verified Staff Member at Station
          final kitchenStationPackagerPin = await _verifyPin(
            harness,
            deviceToken: kitchenStation.deviceToken,
            staffMemberId: packager.id,
            pin: '2222',
          );
          final stationRoleMismatchResp = await harness.httpClient.patch(
            patchUri,
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: kitchenStationPackagerPin.actingToken,
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
              ).toJson(),
            ),
          );
          expect(stationRoleMismatchResp.statusCode, HttpStatus.forbidden);

          // Manager can update even without holding Cook role
          final managerResp = await harness.httpClient.patch(
            patchUri,
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${manager.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
                note: 'Preheated early',
              ).toJson(),
            ),
          );
          expect(
            managerResp.statusCode,
            HttpStatus.ok,
            reason: managerResp.body,
          );
          final updatedByManager = ChecklistRunDetail.fromJson(
            jsonDecode(managerResp.body) as Map<String, Object?>,
          );
          expect(
            updatedByManager.items.first.state,
            ChecklistRunItemState.checked,
          );
          expect(
            updatedByManager.items.first.updatedByStaffMemberId,
            manager.id,
          );
          expect(
            updatedByManager.items.first.updatedByStaffMemberName,
            'Jordan Manager',
          );
          expect(updatedByManager.items.first.note, 'Preheated early');
        },
      );

      test(
        'supports multi-staff last-write-wins collaboration (individual & '
        'Station+PIN), enforces item state validation, and broadcasts '
        'checklist.item_updated on checklists topic',
        () async {
          final admin = await _loginAdmin(harness);
          final cookA = await _insertStaff(
            harness,
            displayName: 'Alex Cook',
            roles: const <StaffRole>[StaffRole.cook],
            email: 'alex@shellysbistro.local',
            password: 'alex-password-1',
          );
          final cookB = await _insertStaff(
            harness,
            displayName: 'Bailey Cook',
            roles: const <StaffRole>[StaffRole.cook],
            pin: '3456',
          );
          final kitchenStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );
          final cookBActing = await _verifyPin(
            harness,
            deviceToken: kitchenStation.deviceToken,
            staffMemberId: cookB.id,
            pin: '3456',
          );

          final template = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Collaborative Line Setup',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Sanitize counters',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Walk-in cooler temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 0,
                  maxValue: 4,
                ),
                ChecklistTemplateItemInput(
                  label: 'Deep fryer check',
                  itemType: ChecklistItemType.checkbox,
                  isRequired: false,
                ),
              ],
            ),
          );

          final run = await _startAdHocRun(
            harness,
            token: cookA.session!.accessToken,
            templateId: template.id,
          );
          final checkboxItem = run.items[0];
          final measurementItem = run.items[1];
          final optionalItem = run.items[2];

          // Validation rejections:
          // 1. Checkbox item cannot be marked measured
          final badCheckboxResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, checkboxItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cookA.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: 3,
              ).toJson(),
            ),
          );
          expect(badCheckboxResp.statusCode, HttpStatus.badRequest);

          // 2. Measurement item cannot be marked checked
          final badMeasureResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, measurementItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cookA.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
              ).toJson(),
            ),
          );
          expect(badMeasureResp.statusCode, HttpStatus.badRequest);

          // 3. N/A requires non-empty reason
          final badNaResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, optionalItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cookA.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.notApplicable,
                reason: '   ',
              ).toJson(),
            ),
          );
          expect(badNaResp.statusCode, HttpStatus.badRequest);

          // Connect WebSocket listener on checklists topic
          final ws = await _subscribeTopics(
            harness,
            token: admin.accessToken,
            topics: const <EventTopic>[EventTopic.checklists],
          );
          addTearDown(() => ws.channel.sink.close());

          // Cook A (individual) checks item 1
          final eventFuture1 = ws.messages
              .where((msg) => msg is EventServerMessage)
              .cast<EventServerMessage>()
              .first;
          final checkResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, checkboxItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cookA.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
                note: 'Fresh sanitizer',
              ).toJson(),
            ),
          );
          expect(checkResp.statusCode, HttpStatus.ok, reason: checkResp.body);
          final wsEvent1 = await eventFuture1.timeout(
            const Duration(seconds: 3),
          );
          expect(wsEvent1.event.topic, EventTopic.checklists);
          expect(
            wsEvent1.event.eventType,
            RealtimeEventTypes.checklistItemUpdated,
          );
          expect(wsEvent1.event.payload['runId'], run.run.id);
          expect(wsEvent1.event.payload['itemId'], checkboxItem.id);
          expect(wsEvent1.event.payload['staffMemberId'], cookA.id);

          // Cook B (Station + PIN) overwrites item 1 via last-write-wins
          // (unchecking with optional reason) and marks optional item N/A
          harness.clock.advance(const Duration(minutes: 2));
          final uncheckResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, checkboxItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: cookBActing.actingToken,
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.pending,
                reason: 'Re-wiping prep surface',
              ).toJson(),
            ),
          );
          expect(uncheckResp.statusCode, HttpStatus.ok);
          final afterLww = ChecklistRunDetail.fromJson(
            jsonDecode(uncheckResp.body) as Map<String, Object?>,
          );
          expect(afterLww.items[0].state, ChecklistRunItemState.pending);
          expect(afterLww.items[0].updatedByStaffMemberId, cookB.id);
          expect(afterLww.items[0].updatedByStaffMemberName, 'Bailey Cook');
          expect(
            afterLww.items[0].updatedAtStationId,
            kitchenStation.station.id,
          );
          expect(afterLww.items[0].updatedAtStationName, 'Main Kitchen');

          // Mark optional item N/A with reason and note
          harness.clock.advance(const Duration(minutes: 1));
          final naResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, optionalItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: cookBActing.actingToken,
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.notApplicable,
                reason: 'Fryer off for Tuesday menu',
                note: 'Confirmed with Chef',
              ).toJson(),
            ),
          );
          expect(naResp.statusCode, HttpStatus.ok);
          final afterNa = ChecklistRunDetail.fromJson(
            jsonDecode(naResp.body) as Map<String, Object?>,
          );
          expect(afterNa.items[2].state, ChecklistRunItemState.notApplicable);
          expect(afterNa.items[2].naReason, 'Fryer off for Tuesday menu');
          expect(afterNa.items[2].note, 'Confirmed with Chef');
        },
      );

      test(
        'evaluates one- and two-sided measurement bounds, persists '
        'out-of-range readings as resolved, and publishes '
        'alert.measurement_out_of_range on alerts WebSocket topic',
        () async {
          final admin = await _loginAdmin(harness);
          final cook = await _insertStaff(
            harness,
            displayName: 'Sam Cook',
            roles: const <StaffRole>[StaffRole.cook],
            email: 'sam@shellysbistro.local',
            password: 'cook-password-1',
          );

          final template = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Temp Safety Checks',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Walk-in cooler',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 0,
                  maxValue: 4,
                ),
                ChecklistTemplateItemInput(
                  label: 'Hot holding soup',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 60,
                ),
                ChecklistTemplateItemInput(
                  label: 'Prep fridge',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  maxValue: 4,
                ),
              ],
            ),
          );

          final run = await _startAdHocRun(
            harness,
            token: cook.session!.accessToken,
            templateId: template.id,
          );
          final coolerItem = run.items[0];
          final soupItem = run.items[1];
          final prepFridgeItem = run.items[2];

          final alertWs = await _subscribeTopics(
            harness,
            token: admin.accessToken,
            topics: const <EventTopic>[EventTopic.alerts],
          );
          addTearDown(() => alertWs.channel.sink.close());

          final receivedAlerts = <RealtimeEventEnvelope>[];
          final sub = alertWs.messages
              .where((msg) => msg is EventServerMessage)
              .cast<EventServerMessage>()
              .listen((msg) => receivedAlerts.add(msg.event));
          addTearDown(sub.cancel);

          // Exact boundary values are IN RANGE (no alerts)
          final boundaryResp1 = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, coolerItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: 4,
              ).toJson(),
            ),
          );
          expect(boundaryResp1.statusCode, HttpStatus.ok);
          final detail1 = ChecklistRunDetail.fromJson(
            jsonDecode(boundaryResp1.body) as Map<String, Object?>,
          );
          expect(detail1.items[0].isOutOfRange, isFalse);
          expect(detail1.run.outOfRangeItemsCount, 0);

          // Out-of-range two-sided reading (9°C > 4°C)
          final alert1Future = alertWs.messages
              .where((msg) => msg is EventServerMessage)
              .cast<EventServerMessage>()
              .first;
          final oobResp1 = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, coolerItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: 9,
                note: 'Door left ajar during delivery',
              ).toJson(),
            ),
          );
          expect(oobResp1.statusCode, HttpStatus.ok);
          final oobDetail1 = ChecklistRunDetail.fromJson(
            jsonDecode(oobResp1.body) as Map<String, Object?>,
          );
          expect(oobDetail1.items[0].state, ChecklistRunItemState.measured);
          expect(oobDetail1.items[0].measurementValue, 9);
          expect(oobDetail1.items[0].isOutOfRange, isTrue);
          expect(oobDetail1.run.outOfRangeItemsCount, 1);
          expect(oobDetail1.run.resolvedRequiredItemsCount, 1);

          final alert1 = await alert1Future.timeout(const Duration(seconds: 3));
          expect(alert1.event.topic, EventTopic.alerts);
          expect(
            alert1.event.eventType,
            RealtimeEventTypes.alertMeasurementOutOfRange,
          );
          expect(alert1.event.payload['runId'], run.run.id);
          expect(alert1.event.payload['itemId'], coolerItem.id);
          expect(alert1.event.payload['itemLabel'], 'Walk-in cooler');
          expect(alert1.event.payload['measurementValue'], 9);
          expect(alert1.event.payload['measurementUnit'], '°C');
          expect(alert1.event.payload['minValue'], 0);
          expect(alert1.event.payload['maxValue'], 4);
          expect(alert1.event.payload['staffMemberId'], cook.id);

          // Out-of-range one-sided min reading (55°C < 60°C)
          final alert2Future = alertWs.messages
              .where((msg) => msg is EventServerMessage)
              .cast<EventServerMessage>()
              .first;
          final oobResp2 = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, soupItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: 55,
              ).toJson(),
            ),
          );
          expect(oobResp2.statusCode, HttpStatus.ok);
          final oobDetail2 = ChecklistRunDetail.fromJson(
            jsonDecode(oobResp2.body) as Map<String, Object?>,
          );
          expect(oobDetail2.items[1].isOutOfRange, isTrue);
          expect(oobDetail2.run.outOfRangeItemsCount, 2);
          final alert2 = await alert2Future.timeout(const Duration(seconds: 3));
          expect(alert2.event.payload['itemId'], soupItem.id);
          expect(alert2.event.payload['minValue'], 60);
          expect(alert2.event.payload.containsKey('maxValue'), isFalse);

          // Out-of-range one-sided max reading (5.5°C > 4°C) also resolves
          // final required item -> run completes even with out-of-range items!
          final alert3Future = alertWs.messages
              .where((msg) => msg is EventServerMessage)
              .cast<EventServerMessage>()
              .first;
          final oobResp3 = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, prepFridgeItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: 5.5,
              ).toJson(),
            ),
          );
          expect(oobResp3.statusCode, HttpStatus.ok);
          final oobDetail3 = ChecklistRunDetail.fromJson(
            jsonDecode(oobResp3.body) as Map<String, Object?>,
          );
          expect(oobDetail3.items[2].isOutOfRange, isTrue);
          expect(oobDetail3.run.outOfRangeItemsCount, 3);
          expect(oobDetail3.run.status, ChecklistRunStatus.completed);
          await alert3Future.timeout(const Duration(seconds: 3));

          // Re-measuring cooler back to 2.5°C clears isOutOfRange
          final fixedResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, coolerItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: 2.5,
              ).toJson(),
            ),
          );
          expect(fixedResp.statusCode, HttpStatus.ok);
          final fixedDetail = ChecklistRunDetail.fromJson(
            jsonDecode(fixedResp.body) as Map<String, Object?>,
          );
          expect(fixedDetail.items[0].isOutOfRange, isFalse);
          expect(fixedDetail.run.outOfRangeItemsCount, 2);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(receivedAlerts, hasLength(3));
        },
      );

      test(
        'auto-completes on final required item (completed vs completed_late), '
        'reopens on same bistro business day, and locks prior-day completed '
        'runs with checklist_run_locked',
        () async {
          final admin = await _loginAdmin(harness);
          final cook = await _insertStaff(
            harness,
            displayName: 'Sam Cook',
            roles: const <StaffRole>[StaffRole.cook],
            email: 'sam@shellysbistro.local',
            password: 'cook-password-1',
          );

          final template = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Opening Checklist',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Required Task 1',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Required Task 2',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Optional Bonus Task',
                  itemType: ChecklistItemType.checkbox,
                  isRequired: false,
                ),
              ],
            ),
          );

          // Clock is 2026-07-06 13:30 UTC (08:30 Winnipeg CDT).
          // Set dueAtUtc to 15:00 UTC (10:00 Winnipeg CDT).
          final dueAt = DateTime.utc(2026, 7, 6, 15);
          final run = await _startAdHocRun(
            harness,
            token: cook.session!.accessToken,
            templateId: template.id,
            dueAtUtc: dueAt,
          );
          final req1 = run.items[0];
          final req2 = run.items[1];
          final opt1 = run.items[2];

          Future<ChecklistRunDetail> patchItem(
            String itemId,
            UpdateChecklistRunItemRequest req,
          ) async {
            final freshCook = await _loginStaff(
              harness,
              email: 'sam@shellysbistro.local',
              password: 'cook-password-1',
            );
            final resp = await harness.httpClient.patch(
              harness.uri(checklistRunItemPath(run.run.id, itemId)),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${freshCook.accessToken}',
              },
              body: jsonEncode(req.toJson()),
            );
            expect(resp.statusCode, HttpStatus.ok, reason: resp.body);
            return ChecklistRunDetail.fromJson(
              jsonDecode(resp.body) as Map<String, Object?>,
            );
          }

          // Check required item 1 -> still open
          final d1 = await patchItem(
            req1.id,
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.checked,
            ),
          );
          expect(d1.run.status, ChecklistRunStatus.open);
          expect(d1.run.completedAtUtc, isNull);

          // Check required item 2 before dueAt -> completed (even though
          // optional item is still pending)
          harness.clock.set(DateTime.utc(2026, 7, 6, 14, 15));
          final d2 = await patchItem(
            req2.id,
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.checked,
            ),
          );
          expect(d2.run.status, ChecklistRunStatus.completed);
          expect(d2.run.completedAtUtc, DateTime.utc(2026, 7, 6, 14, 15));
          expect(d2.items[2].state, ChecklistRunItemState.pending);

          // Uncheck required item 2 before dueAt -> reopens to open
          harness.clock.set(DateTime.utc(2026, 7, 6, 14, 30));
          final d3 = await patchItem(
            req2.id,
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.pending,
              reason: 'Needs double-check',
            ),
          );
          expect(d3.run.status, ChecklistRunStatus.open);
          expect(d3.run.completedAtUtc, isNull);

          // Advance past dueAt (15:05 UTC = 10:05 Winnipeg) and resolve req2
          // -> completed_late
          harness.clock.set(DateTime.utc(2026, 7, 6, 15, 5));
          final d4 = await patchItem(
            req2.id,
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.notApplicable,
              reason: 'No delivery today',
            ),
          );
          expect(d4.run.status, ChecklistRunStatus.completedLate);
          expect(d4.run.completedAtUtc, DateTime.utc(2026, 7, 6, 15, 5));

          // Still same bistro business day in Winnipeg at 2026-07-07 04:50 UTC
          // (= 2026-07-06 23:50 CDT): unchecking reopens to overdue!
          harness.clock.set(DateTime.utc(2026, 7, 7, 4, 50));
          final d5 = await patchItem(
            req2.id,
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.pending,
            ),
          );
          expect(d5.run.status, ChecklistRunStatus.overdue);
          expect(d5.run.completedAtUtc, isNull);

          // Re-complete at 23:55 CDT -> completed_late
          harness.clock.set(DateTime.utc(2026, 7, 7, 4, 55));
          final d6 = await patchItem(
            req2.id,
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.checked,
            ),
          );
          expect(d6.run.status, ChecklistRunStatus.completedLate);

          // Advance past midnight in Winnipeg: 2026-07-07 05:05 UTC
          // (= 2026-07-07 00:05 CDT) -> prior business day completed run is
          // locked with 409 checklist_run_locked!
          harness.clock.set(DateTime.utc(2026, 7, 7, 5, 5));
          final nextDayCook = await _loginStaff(
            harness,
            email: 'sam@shellysbistro.local',
            password: 'cook-password-1',
          );
          final lockedResp = await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, opt1.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${nextDayCook.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
              ).toJson(),
            ),
          );
          expect(lockedResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(lockedResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.checklistRunLocked),
          );
        },
      );

      test(
        'appends immutable audit log entries in chronological order and '
        'enforces RBAC on GET /events',
        () async {
          final admin = await _loginAdmin(harness);
          final cook = await _insertStaff(
            harness,
            displayName: 'Alex Cook',
            roles: const <StaffRole>[StaffRole.cook],
            email: 'alex@shellysbistro.local',
            password: 'alex-password-1',
          );
          final stationCook = await _insertStaff(
            harness,
            displayName: 'Bailey Cook',
            roles: const <StaffRole>[StaffRole.cook],
            pin: '4321',
          );
          final packager = await _insertStaff(
            harness,
            displayName: 'Pat Packager',
            roles: const <StaffRole>[StaffRole.packager],
            email: 'pat@shellysbistro.local',
            password: 'pat-password-1',
          );
          final station = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );
          final acting = await _verifyPin(
            harness,
            deviceToken: station.deviceToken,
            staffMemberId: stationCook.id,
            pin: '4321',
          );

          final template = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Audit Trail Run',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Turn on hood vents',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Freezer temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  maxValue: -18,
                ),
              ],
            ),
          );

          final run = await _startAdHocRun(
            harness,
            token: cook.session!.accessToken,
            templateId: template.id,
          );
          final ventItem = run.items[0];
          final freezerItem = run.items[1];

          // Event 1: Alex checks vent item (individual)
          harness.clock.set(DateTime.utc(2026, 7, 6, 13, 35));
          await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, ventItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.checked,
                note: 'Fan speed high',
              ).toJson(),
            ),
          );

          // Event 2: Bailey logs freezer temp -14°C at Main Kitchen Station
          harness.clock.set(DateTime.utc(2026, 7, 6, 13, 37));
          await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, freezerItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${station.deviceToken}',
              actingStaffTokenHeader: acting.actingToken,
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: -14,
                note: 'Defrost cycle ending',
              ).toJson(),
            ),
          );

          // Event 3: Bailey re-measures freezer at -19.5°C
          harness.clock.set(DateTime.utc(2026, 7, 6, 13, 40));
          await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, freezerItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${station.deviceToken}',
              actingStaffTokenHeader: acting.actingToken,
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.measured,
                measurementValue: -19.5,
              ).toJson(),
            ),
          );

          // Event 4: Alex unchecks vent item with reason
          harness.clock.set(DateTime.utc(2026, 7, 6, 13, 42));
          await harness.httpClient.patch(
            harness.uri(checklistRunItemPath(run.run.id, ventItem.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistRunItemRequest(
                state: ChecklistRunItemState.pending,
                reason: 'Hood filter needed latch',
              ).toJson(),
            ),
          );

          // Unauthorized Packager cannot read Cook-only run events -> 403
          final forbiddenEventsResp = await harness.httpClient.get(
            harness.uri(checklistRunEventsPath(run.run.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${packager.session!.accessToken}',
            },
          );
          expect(forbiddenEventsResp.statusCode, HttpStatus.forbidden);

          // Admin reads full chronological audit log
          final eventsResp = await harness.httpClient.get(
            harness.uri(checklistRunEventsPath(run.run.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(eventsResp.statusCode, HttpStatus.ok, reason: eventsResp.body);
          final parsed = ChecklistItemEventListResponse.fromJson(
            jsonDecode(eventsResp.body) as Map<String, Object?>,
          );
          expect(parsed.runId, run.run.id);
          expect(parsed.events, hasLength(4));

          final e0 = parsed.events[0];
          expect(e0.runItemId, ventItem.id);
          expect(e0.itemLabel, 'Turn on hood vents');
          expect(e0.eventType, ChecklistItemEventType.stateChanged);
          expect(e0.previousState, ChecklistRunItemState.pending);
          expect(e0.newState, ChecklistRunItemState.checked);
          expect(e0.note, 'Fan speed high');
          expect(e0.staffMemberId, cook.id);
          expect(e0.staffMemberName, 'Alex Cook');
          expect(e0.stationId, isNull);
          expect(e0.occurredAtUtc, DateTime.utc(2026, 7, 6, 13, 35));

          final e1 = parsed.events[1];
          expect(e1.runItemId, freezerItem.id);
          expect(e1.previousState, ChecklistRunItemState.pending);
          expect(e1.newState, ChecklistRunItemState.measured);
          expect(e1.previousMeasurementValue, isNull);
          expect(e1.newMeasurementValue, -14);
          expect(e1.measurementUnit, '°C');
          expect(e1.note, 'Defrost cycle ending');
          expect(e1.staffMemberId, stationCook.id);
          expect(e1.staffMemberName, 'Bailey Cook');
          expect(e1.stationId, station.station.id);
          expect(e1.stationName, 'Main Kitchen');
          expect(e1.occurredAtUtc, DateTime.utc(2026, 7, 6, 13, 37));

          final e2 = parsed.events[2];
          expect(e2.previousState, ChecklistRunItemState.measured);
          expect(e2.newState, ChecklistRunItemState.measured);
          expect(e2.previousMeasurementValue, -14);
          expect(e2.newMeasurementValue, -19.5);
          expect(e2.occurredAtUtc, DateTime.utc(2026, 7, 6, 13, 40));

          final e3 = parsed.events[3];
          expect(e3.previousState, ChecklistRunItemState.checked);
          expect(e3.newState, ChecklistRunItemState.pending);
          expect(e3.reason, 'Hood filter needed latch');
          expect(e3.occurredAtUtc, DateTime.utc(2026, 7, 6, 13, 42));

          // Filter by single itemId
          final filteredResp = await harness.httpClient.get(
            harness.uri(
              '${checklistRunEventsPath(run.run.id)}?itemId=${freezerItem.id}',
            ),
            headers: <String, String>{
              'authorization': 'Bearer ${station.deviceToken}',
            },
          );
          expect(filteredResp.statusCode, HttpStatus.ok);
          final filtered = ChecklistItemEventListResponse.fromJson(
            jsonDecode(filteredResp.body) as Map<String, Object?>,
          );
          expect(filtered.events, hasLength(2));
          expect(
            filtered.events.every((e) => e.runItemId == freezerItem.id),
            isTrue,
          );
        },
      );
    },
  );
}
