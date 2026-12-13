import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

import 'helpers/api_test_harness.dart';

final Uint8List _validPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

final Uint8List _validPdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n'),
);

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

Future<({StationSummary station, StationSession session})> _pairStation(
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
  final pairingCode = StationPairingCode.fromJson(
    jsonDecode(codeResp.body) as Map<String, Object?>,
  );

  final pairResp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pair'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok);
  final session = StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
  return (station: station, session: session);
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

Future<MediaObjectSummary> _uploadMedia(
  ApiTestHarness harness, {
  required String token,
  required Uint8List bytes,
  required MediaContentType contentType,
  String? actingStaffToken,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri(mediaUploadPath),
    headers: <String, String>{
      'authorization': 'Bearer $token',
      'content-type': contentType.wireValue,
      if (actingStaffToken != null) actingStaffTokenHeader: actingStaffToken,
    },
    body: bytes,
  );
  expect(resp.statusCode, HttpStatus.created, reason: resp.body);
  return MediaObjectSummary.fromJson(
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
      StartAdHocChecklistRunRequest(templateId: templateId).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.created, reason: resp.body);
  return ChecklistRunDetail.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 7, 6, 14),
    );
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 7, 6, 14));
    await harness.resetState();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group('Checklist Run item multi-photo attachments & required-photo guards',
      () {
    test(
        'supports 1..N photo attach/list/remove with Station+PIN attribution, '
        'audit events, and checklists WebSocket broadcasts', () async {
      final admin = await _loginAdmin(harness);
      final cookA = await _insertStaff(
        harness,
        displayName: 'Sam Cook',
        roles: const <StaffRole>[StaffRole.cook],
        email: 'sam@shellysbistro.local',
        password: 'cook-password',
        pin: '4829',
      );
      final cookB = await _insertStaff(
        harness,
        displayName: 'Maya Prep',
        roles: const <StaffRole>[StaffRole.cook],
        pin: '1357',
      );
      final station = await _pairStation(
        harness,
        adminToken: admin.accessToken,
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
      );

      final template = await _createTemplate(
        harness,
        adminToken: admin.accessToken,
        request: const CreateChecklistTemplateRequest(
          title: 'Opening Photo Check',
          assignedRoles: <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Sanitize prep tables',
              itemType: ChecklistItemType.checkbox,
              photoRequirement: ChecklistPhotoRequirement.optional,
            ),
          ],
        ),
      );

      final run = await _startAdHocRun(
        harness,
        token: cookA.session!.accessToken,
        templateId: template.id,
      );
      final item = run.items.first;

      // Subscribe to checklists WebSocket topic.
      final ws = IOWebSocketChannel.connect(
        harness.wsUri(
          realtimeEventsPath,
          queryParameters: <String, String>{
            realtimeAuthTokenQueryParam: admin.accessToken,
          },
        ),
      );
      final receivedEvents = <RealtimeEventEnvelope>[];
      final wsSub = ws.stream.listen((raw) {
        final decoded = jsonDecode(raw as String) as Map<String, Object?>;
        final msg = RealtimeServerMessage.fromJson(decoded);
        if (msg is EventServerMessage) {
          receivedEvents.add(msg.event);
        }
      });
      addTearDown(() async {
        await wsSub.cancel();
        await ws.sink.close();
      });
      ws.sink.add(
        jsonEncode(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.checklists],
          ).toJson(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));

      // 1. Cook A uploads & attaches photo #1 individually.
      final media1 = await _uploadMedia(
        harness,
        token: cookA.session!.accessToken,
        bytes: _validPngBytes,
        contentType: MediaContentType.png,
      );
      final attach1Resp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, item.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cookA.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: media1.id).toJson(),
        ),
      );
      expect(
        attach1Resp.statusCode,
        HttpStatus.created,
        reason: attach1Resp.body,
      );
      final detailAfter1 = ChecklistRunDetail.fromJson(
        jsonDecode(attach1Resp.body) as Map<String, Object?>,
      );
      expect(detailAfter1.items.first.photos, hasLength(1));
      expect(detailAfter1.items.first.photos.first.mediaObjectId, media1.id);
      expect(
        detailAfter1.items.first.photos.first.attachedByStaffMemberName,
        'Sam Cook',
      );
      expect(detailAfter1.items.first.photos.first.attachedAtStationId, isNull);

      // 2. Cook B uploads & attaches photo #2 via Station + PIN.
      harness.clock.advance(const Duration(seconds: 10));
      final actingB = await _verifyPin(
        harness,
        deviceToken: station.session.deviceToken,
        staffMemberId: cookB.id,
        pin: '1357',
      );
      final media2 = await _uploadMedia(
        harness,
        token: station.session.deviceToken,
        actingStaffToken: actingB.actingToken,
        bytes: _validPngBytes,
        contentType: MediaContentType.png,
      );
      final attach2Resp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, item.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${station.session.deviceToken}',
          actingStaffTokenHeader: actingB.actingToken,
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: media2.id).toJson(),
        ),
      );
      expect(
        attach2Resp.statusCode,
        HttpStatus.created,
        reason: attach2Resp.body,
      );
      final detailAfter2 = ChecklistRunDetail.fromJson(
        jsonDecode(attach2Resp.body) as Map<String, Object?>,
      );
      expect(detailAfter2.items.first.photos, hasLength(2));
      expect(
        detailAfter2.items.first.photos[1].attachedByStaffMemberName,
        'Maya Prep',
      );
      expect(
        detailAfter2.items.first.photos[1].attachedAtStationId,
        station.station.id,
      );
      expect(
        detailAfter2.items.first.photos[1].attachedAtStationName,
        'Main Kitchen',
      );

      // 3. List photos via GET .../photos (works for Station neutral token too).
      final listResp = await harness.httpClient.get(
        harness.uri(checklistRunItemPhotosPath(run.run.id, item.id)),
        headers: <String, String>{
          'authorization': 'Bearer ${station.session.deviceToken}',
        },
      );
      expect(listResp.statusCode, HttpStatus.ok);
      final listed = ChecklistRunItemPhotoListResponse.fromJson(
        jsonDecode(listResp.body) as Map<String, Object?>,
      );
      expect(listed.photos, hasLength(2));
      expect(listed.photos[0].mediaObjectId, media1.id);
      expect(listed.photos[1].mediaObjectId, media2.id);
      expect(listed.photos[0].downloadUrl, mediaContentPath(media1.id));

      // 4. Remove photo #1 via Station + PIN.
      harness.clock.advance(const Duration(seconds: 10));
      final photo1Id = listed.photos[0].id;
      final deleteResp = await harness.httpClient.delete(
        harness.uri(checklistRunItemPhotoPath(run.run.id, item.id, photo1Id)),
        headers: <String, String>{
          'authorization': 'Bearer ${station.session.deviceToken}',
          actingStaffTokenHeader: actingB.actingToken,
        },
      );
      expect(deleteResp.statusCode, HttpStatus.ok, reason: deleteResp.body);
      final detailAfterRemove = ChecklistRunDetail.fromJson(
        jsonDecode(deleteResp.body) as Map<String, Object?>,
      );
      expect(detailAfterRemove.items.first.photos, hasLength(1));
      expect(
        detailAfterRemove.items.first.photos.first.mediaObjectId,
        media2.id,
      );

      // 5. Verify audit log contains photo_added, photo_added, photo_removed.
      final eventsResp = await harness.httpClient.get(
        harness.uri(checklistRunEventsPath(run.run.id)),
        headers: <String, String>{
          'authorization': 'Bearer ${admin.accessToken}',
        },
      );
      expect(eventsResp.statusCode, HttpStatus.ok);
      final audit = ChecklistItemEventListResponse.fromJson(
        jsonDecode(eventsResp.body) as Map<String, Object?>,
      );
      expect(audit.events, hasLength(3));
      expect(audit.events[0].eventType, ChecklistItemEventType.photoAdded);
      expect(audit.events[0].mediaObjectId, media1.id);
      expect(audit.events[0].staffMemberId, cookA.id);
      expect(audit.events[0].stationId, isNull);

      expect(audit.events[1].eventType, ChecklistItemEventType.photoAdded);
      expect(audit.events[1].mediaObjectId, media2.id);
      expect(audit.events[1].staffMemberId, cookB.id);
      expect(audit.events[1].stationId, station.station.id);

      expect(audit.events[2].eventType, ChecklistItemEventType.photoRemoved);
      expect(audit.events[2].mediaObjectId, media1.id);
      expect(audit.events[2].staffMemberId, cookB.id);
      expect(audit.events[2].stationId, station.station.id);

      // 6. Verify 3 checklist.item_updated WebSocket broadcasts arrived.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final itemUpdatedEvents = receivedEvents
          .where((e) => e.eventType == RealtimeEventTypes.checklistItemUpdated)
          .toList();
      expect(itemUpdatedEvents, hasLength(3));
      expect(itemUpdatedEvents[0].payload['mediaObjectId'], media1.id);
      expect(itemUpdatedEvents[1].payload['mediaObjectId'], media2.id);
      expect(itemUpdatedEvents[2].payload['mediaObjectId'], media1.id);

      await wsSub.cancel();
      await ws.sink.close();
    });

    test(
        'enforces cap 10 (photo_limit_exceeded), rejects non-image media, '
        'photo_requirement=none, unattributed Station, role mismatch, and '
        'prior-day locked runs', () async {
      final admin = await _loginAdmin(harness);
      final cook = await _insertStaff(
        harness,
        displayName: 'Sam Cook',
        roles: const <StaffRole>[StaffRole.cook],
        email: 'sam@shellysbistro.local',
        password: 'cook-password',
        pin: '4829',
      );
      final driver = await _insertStaff(
        harness,
        displayName: 'Devon Driver',
        roles: const <StaffRole>[StaffRole.driver],
        email: 'devon@shellysbistro.local',
        password: 'driver-password',
      );
      final station = await _pairStation(
        harness,
        adminToken: admin.accessToken,
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
      );

      final template = await _createTemplate(
        harness,
        adminToken: admin.accessToken,
        request: const CreateChecklistTemplateRequest(
          title: 'Validation Template',
          assignedRoles: <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'No photo item',
              itemType: ChecklistItemType.checkbox,
            ),
            ChecklistTemplateItemInput(
              label: 'Optional photo item',
              itemType: ChecklistItemType.checkbox,
              photoRequirement: ChecklistPhotoRequirement.optional,
            ),
          ],
        ),
      );

      final run = await _startAdHocRun(
        harness,
        token: cook.session!.accessToken,
        templateId: template.id,
      );
      final noneItem = run.items[0];
      final optionalItem = run.items[1];

      final pngMedia = await _uploadMedia(
        harness,
        token: cook.session!.accessToken,
        bytes: _validPngBytes,
        contentType: MediaContentType.png,
      );
      final pdfMedia = await _uploadMedia(
        harness,
        token: cook.session!.accessToken,
        bytes: _validPdfBytes,
        contentType: MediaContentType.pdf,
      );

      // 1. Reject photo_requirement = none.
      final noneResp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, noneItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: pngMedia.id)
              .toJson(),
        ),
      );
      expect(noneResp.statusCode, HttpStatus.badRequest);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(noneResp.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.validationError,
      );

      // 2. Reject non-image media (PDF).
      final pdfResp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: pdfMedia.id)
              .toJson(),
        ),
      );
      expect(pdfResp.statusCode, HttpStatus.badRequest);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(pdfResp.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.validationError,
      );

      // 3. Reject unattributed Station token.
      final unattrResp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${station.session.deviceToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: pngMedia.id)
              .toJson(),
        ),
      );
      expect(unattrResp.statusCode, HttpStatus.forbidden);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(unattrResp.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.actingStaffRequired,
      );

      // 4. Reject role-mismatched Staff Member (Driver on Cook run).
      final wrongRoleResp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${driver.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: pngMedia.id)
              .toJson(),
        ),
      );
      expect(wrongRoleResp.statusCode, HttpStatus.forbidden);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(wrongRoleResp.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.forbidden,
      );

      // 5. Attach 10 photos succeeds; duplicate rejected; 11th rejected with
      //    photo_limit_exceeded.
      for (var i = 0; i < maxChecklistRunItemPhotos; i++) {
        final media = i == 0
            ? pngMedia
            : await _uploadMedia(
                harness,
                token: cook.session!.accessToken,
                bytes: _validPngBytes,
                contentType: MediaContentType.png,
              );
        final resp = await harness.httpClient.post(
          harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${cook.session!.accessToken}',
          },
          body: jsonEncode(
            AttachChecklistRunItemPhotoRequest(mediaObjectId: media.id)
                .toJson(),
          ),
        );
        expect(resp.statusCode, HttpStatus.created, reason: 'Photo #$i');
      }

      final media11 = await _uploadMedia(
        harness,
        token: cook.session!.accessToken,
        bytes: _validPngBytes,
        contentType: MediaContentType.png,
      );
      final resp11 = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: media11.id)
              .toJson(),
        ),
      );
      expect(resp11.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(resp11.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.photoLimitExceeded,
      );

      // 6. Complete the run, advance to next bistro day -> prior-day completed
      //    run rejects photo attach & remove with checklist_run_locked.
      for (final item in run.items) {
        final patchResp = await harness.httpClient.patch(
          harness.uri(checklistRunItemPath(run.run.id, item.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${cook.session!.accessToken}',
          },
          body: jsonEncode(
            const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.checked,
            ).toJson(),
          ),
        );
        expect(patchResp.statusCode, HttpStatus.ok);
      }

      // Fetch first photo ID before advancing clock.
      final listResp = await harness.httpClient.get(
        harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
        headers: <String, String>{
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
      );
      final firstPhotoId = ChecklistRunItemPhotoListResponse.fromJson(
        jsonDecode(listResp.body) as Map<String, Object?>,
      ).photos.first.id;

      harness.clock.advance(const Duration(days: 1));
      final nextDayCookResp = await harness.httpClient.post(
        harness.uri('/api/v1/auth/login'),
        headers: const <String, String>{'content-type': 'application/json'},
        body: jsonEncode(
          const IndividualLoginRequest(
            email: 'sam@shellysbistro.local',
            password: 'cook-password',
          ).toJson(),
        ),
      );
      expect(nextDayCookResp.statusCode, HttpStatus.ok);
      final nextDayCookToken = AuthSession.fromJson(
        jsonDecode(nextDayCookResp.body) as Map<String, Object?>,
      ).accessToken;

      final lockedAttachResp = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, optionalItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $nextDayCookToken',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: media11.id)
              .toJson(),
        ),
      );
      expect(lockedAttachResp.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(lockedAttachResp.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.checklistRunLocked,
      );

      final lockedRemoveResp = await harness.httpClient.delete(
        harness.uri(
          checklistRunItemPhotoPath(run.run.id, optionalItem.id, firstPhotoId),
        ),
        headers: <String, String>{
          'authorization': 'Bearer $nextDayCookToken',
        },
      );
      expect(lockedRemoveResp.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(lockedRemoveResp.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.checklistRunLocked,
      );
    });

    test(
        'enforces photo_requirement=required on checked/measured transitions '
        'and last-photo removal while allowing N/A with required reason',
        () async {
      final admin = await _loginAdmin(harness);
      final cook = await _insertStaff(
        harness,
        displayName: 'Sam Cook',
        roles: const <StaffRole>[StaffRole.cook],
        email: 'sam@shellysbistro.local',
        password: 'cook-password',
      );

      final template = await _createTemplate(
        harness,
        adminToken: admin.accessToken,
        request: const CreateChecklistTemplateRequest(
          title: 'Required Photo Guards',
          assignedRoles: <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Clean grill hood',
              itemType: ChecklistItemType.checkbox,
              photoRequirement: ChecklistPhotoRequirement.required,
            ),
            ChecklistTemplateItemInput(
              label: 'Cooler temp with photo',
              itemType: ChecklistItemType.measurement,
              measurementUnit: '°C',
              minValue: 0,
              maxValue: 4,
              photoRequirement: ChecklistPhotoRequirement.required,
            ),
            ChecklistTemplateItemInput(
              label: 'Patio check (N/A bypass)',
              itemType: ChecklistItemType.checkbox,
              photoRequirement: ChecklistPhotoRequirement.required,
            ),
          ],
        ),
      );

      final run = await _startAdHocRun(
        harness,
        token: cook.session!.accessToken,
        templateId: template.id,
      );
      final checkboxItem = run.items[0];
      final measureItem = run.items[1];
      final naItem = run.items[2];

      // 1. Checking checkbox item with 0 photos -> 409 photo_required.
      final checkWithoutPhoto = await harness.httpClient.patch(
        harness.uri(checklistRunItemPath(run.run.id, checkboxItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.checked,
          ).toJson(),
        ),
      );
      expect(checkWithoutPhoto.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(checkWithoutPhoto.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.photoRequired,
      );

      // 2. Measuring measurement item with 0 photos -> 409 photo_required.
      final measureWithoutPhoto = await harness.httpClient.patch(
        harness.uri(checklistRunItemPath(run.run.id, measureItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.measured,
            measurementValue: 3.1,
          ).toJson(),
        ),
      );
      expect(measureWithoutPhoto.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(measureWithoutPhoto.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.photoRequired,
      );

      // 3. Marking N/A with reason succeeds without a photo.
      final naWithoutPhoto = await harness.httpClient.patch(
        harness.uri(checklistRunItemPath(run.run.id, naItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.notApplicable,
            reason: 'Patio closed for winter',
          ).toJson(),
        ),
      );
      expect(naWithoutPhoto.statusCode, HttpStatus.ok);

      // 4. Attach 2 photos to checkboxItem, then check -> succeeds!
      final m1 = await _uploadMedia(
        harness,
        token: cook.session!.accessToken,
        bytes: _validPngBytes,
        contentType: MediaContentType.png,
      );
      final m2 = await _uploadMedia(
        harness,
        token: cook.session!.accessToken,
        bytes: _validPngBytes,
        contentType: MediaContentType.png,
      );
      final a1 = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, checkboxItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: m1.id).toJson(),
        ),
      );
      expect(a1.statusCode, HttpStatus.created);
      final a2 = await harness.httpClient.post(
        harness.uri(checklistRunItemPhotosPath(run.run.id, checkboxItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          AttachChecklistRunItemPhotoRequest(mediaObjectId: m2.id).toJson(),
        ),
      );
      expect(a2.statusCode, HttpStatus.created);
      final after2 = ChecklistRunDetail.fromJson(
        jsonDecode(a2.body) as Map<String, Object?>,
      );
      final photo1Id = after2.items[0].photos[0].id;
      final photo2Id = after2.items[0].photos[1].id;

      final checkWithPhotos = await harness.httpClient.patch(
        harness.uri(checklistRunItemPath(run.run.id, checkboxItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.checked,
          ).toJson(),
        ),
      );
      expect(checkWithPhotos.statusCode, HttpStatus.ok);

      // 5. Removing 1 of 2 photos while checked succeeds.
      final remove1 = await harness.httpClient.delete(
        harness.uri(
          checklistRunItemPhotoPath(run.run.id, checkboxItem.id, photo1Id),
        ),
        headers: <String, String>{
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
      );
      expect(remove1.statusCode, HttpStatus.ok);

      // 6. Removing the FINAL remaining photo while checked ->
      //    409 photo_required!
      final removeLastWhileChecked = await harness.httpClient.delete(
        harness.uri(
          checklistRunItemPhotoPath(run.run.id, checkboxItem.id, photo2Id),
        ),
        headers: <String, String>{
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
      );
      expect(removeLastWhileChecked.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(removeLastWhileChecked.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.photoRequired,
      );

      // 7. Resetting to pending allows removing the final photo.
      final resetResp = await harness.httpClient.patch(
        harness.uri(checklistRunItemPath(run.run.id, checkboxItem.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
        body: jsonEncode(
          const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.pending,
          ).toJson(),
        ),
      );
      expect(resetResp.statusCode, HttpStatus.ok);

      final removeLastWhilePending = await harness.httpClient.delete(
        harness.uri(
          checklistRunItemPhotoPath(run.run.id, checkboxItem.id, photo2Id),
        ),
        headers: <String, String>{
          'authorization': 'Bearer ${cook.session!.accessToken}',
        },
      );
      expect(removeLastWhilePending.statusCode, HttpStatus.ok);
    });
  });
}
