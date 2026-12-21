import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

final Uint8List _validPngBytes = Uint8List.fromList(<int>[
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

final Uint8List _validPdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\n'));

Map<String, Object?> _decodeJson(String body) =>
    Map<String, Object?>.from(jsonDecode(body) as Map<Object?, Object?>);

Future<AuthSession> _login(
  ApiTestHarness harness, {
  required String email,
  required String password,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(authLoginPath),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.ok, reason: response.body);
  return AuthSession.fromJson(_decodeJson(response.body));
}

Future<StaffMemberSummary> _createStaff(
  ApiTestHarness harness, {
  required String adminToken,
  required String displayName,
  required String email,
  required String password,
  required List<StaffRole> roles,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(adminStaffPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateStaffMemberRequest(
        displayName: displayName,
        email: email,
        password: password,
        roles: roles,
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return StaffMemberSummary.fromJson(_decodeJson(response.body));
}

Future<StationSession> _pairStation(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri(adminStationsPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateStationRequest(
        name: name,
        defaultView: StationDefaultView.packaging,
      ).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created, reason: createResp.body);
  final station = StationSummary.fromJson(_decodeJson(createResp.body));

  final codeResp = await harness.httpClient.post(
    harness.uri(adminStationPairingCodePath(station.id)),
    headers: <String, String>{'authorization': 'Bearer $adminToken'},
  );
  expect(codeResp.statusCode, HttpStatus.ok, reason: codeResp.body);
  final pairingCode = StationPairingCode.fromJson(_decodeJson(codeResp.body));

  final pairResp = await harness.httpClient.post(
    harness.uri(stationPairPath),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok, reason: pairResp.body);
  return StationSession.fromJson(_decodeJson(pairResp.body));
}

Future<MediaObjectSummary> _uploadMedia(
  ApiTestHarness harness, {
  required String token,
  required Uint8List bytes,
  required MediaContentType contentType,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(mediaUploadPath),
    headers: <String, String>{
      'authorization': 'Bearer $token',
      'content-type': contentType.wireValue,
    },
    body: bytes,
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return MediaObjectSummary.fromJson(_decodeJson(response.body));
}

Future<WebSocket> _connectAndSubscribe(
  ApiTestHarness harness, {
  required String token,
  required List<EventTopic> topics,
}) async {
  final socket = await WebSocket.connect(
    harness.wsUri(
      realtimeEventsPath,
      queryParameters: <String, String>{realtimeAuthTokenQueryParam: token},
    ).toString(),
  );
  socket.add(jsonEncode(SubscribeTopicsMessage(topics: topics).toJson()));
  return socket;
}

void main() {
  late ApiTestHarness harness;
  late String adminToken;
  late String managerToken;
  late String driverToken;
  late String cookToken;
  late String stationToken;

  setUpAll(() async {
    harness = await ApiTestHarness.start();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    await harness.resetState();

    final adminSession = await _login(
      harness,
      email: harness.dependencies.config.auth.bootstrapAdminEmail,
      password: harness.dependencies.config.auth.bootstrapAdminPassword,
    );
    adminToken = adminSession.accessToken;

    await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Jordan Manager',
      email: 'manager@restaurant.test',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.manager],
    );
    managerToken = (await _login(
      harness,
      email: 'manager@restaurant.test',
      password: 'Password123!',
    ))
        .accessToken;

    await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Alex Driver',
      email: 'driver@restaurant.test',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.driver],
    );
    driverToken = (await _login(
      harness,
      email: 'driver@restaurant.test',
      password: 'Password123!',
    ))
        .accessToken;

    await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Sam Cook',
      email: 'cook@restaurant.test',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.cook],
    );
    cookToken = (await _login(
      harness,
      email: 'cook@restaurant.test',
      password: 'Password123!',
    ))
        .accessToken;

    stationToken = (await _pairStation(
      harness,
      adminToken: adminToken,
      name: 'Packaging Station 1',
    ))
        .deviceToken;
  });

  group('Vehicles API & RBAC', () {
    test(
      'Admin CRUD, Manager/Driver read-only, Cook and Station rejected',
      () async {
        // Admin creates a Vehicle.
        final createResp = await harness.httpClient.post(
          harness.uri(vehiclesPath),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const CreateVehicleRequest(
              name: 'Catering Sprinter #1',
              licensePlate: 'KH-101',
              currentOdometer: 45200,
            ).toJson(),
          ),
        );
        expect(
          createResp.statusCode,
          HttpStatus.created,
          reason: createResp.body,
        );
        final created = Vehicle.fromJson(_decodeJson(createResp.body));
        expect(created.name, equals('Catering Sprinter #1'));
        expect(created.licensePlate, equals('KH-101'));
        expect(created.currentOdometer, equals(45200));
        expect(created.status, equals(VehicleStatus.parked));
        expect(created.isActive, isTrue);
        expect(created.openUnsafeReportCount, equals(0));

        // Manager and Driver can list and get the Vehicle.
        for (final token in <String>[managerToken, driverToken]) {
          final listResp = await harness.httpClient.get(
            harness.uri(vehiclesPath),
            headers: <String, String>{'authorization': 'Bearer $token'},
          );
          expect(listResp.statusCode, HttpStatus.ok, reason: listResp.body);
          final list = VehicleListResponse.fromJson(_decodeJson(listResp.body));
          expect(list.vehicles.map((v) => v.id), contains(created.id));

          final getResp = await harness.httpClient.get(
            harness.uri(vehiclePath(created.id)),
            headers: <String, String>{'authorization': 'Bearer $token'},
          );
          expect(getResp.statusCode, HttpStatus.ok, reason: getResp.body);
          expect(
            Vehicle.fromJson(_decodeJson(getResp.body)).id,
            equals(created.id),
          );
        }

        // Manager and Driver cannot create, edit, deactivate, or reactivate.
        for (final token in <String>[managerToken, driverToken]) {
          final postResp = await harness.httpClient.post(
            harness.uri(vehiclesPath),
            headers: <String, String>{
              'authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
            body: jsonEncode(
              const CreateVehicleRequest(
                name: 'Unauthorized Vehicle',
                licensePlate: 'NO-001',
                currentOdometer: 100,
              ).toJson(),
            ),
          );
          expect(postResp.statusCode, HttpStatus.forbidden);

          final putResp = await harness.httpClient.put(
            harness.uri(vehiclePath(created.id)),
            headers: <String, String>{
              'authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
            body: jsonEncode(
              const UpdateVehicleRequest(
                name: 'Tampered',
                licensePlate: 'KH-101',
              ).toJson(),
            ),
          );
          expect(putResp.statusCode, HttpStatus.forbidden);
        }

        // Cook and Station tokens are rejected from listing Vehicles.
        final cookResp = await harness.httpClient.get(
          harness.uri(vehiclesPath),
          headers: <String, String>{'authorization': 'Bearer $cookToken'},
        );
        expect(cookResp.statusCode, HttpStatus.forbidden);

        final stationResp = await harness.httpClient.get(
          harness.uri(vehiclesPath),
          headers: <String, String>{'authorization': 'Bearer $stationToken'},
        );
        expect(stationResp.statusCode, HttpStatus.forbidden);

        // Admin edits Vehicle (name, plate, odometer, status).
        final updateResp = await harness.httpClient.put(
          harness.uri(vehiclePath(created.id)),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateVehicleRequest(
              name: 'Catering Sprinter #1 (Refitted)',
              licensePlate: 'KH-101A',
              currentOdometer: 45300,
              status: VehicleStatus.outOfService,
            ).toJson(),
          ),
        );
        expect(updateResp.statusCode, HttpStatus.ok, reason: updateResp.body);
        final updated = Vehicle.fromJson(_decodeJson(updateResp.body));
        expect(updated.name, equals('Catering Sprinter #1 (Refitted)'));
        expect(updated.licensePlate, equals('KH-101A'));
        expect(updated.currentOdometer, equals(45300));
        expect(updated.status, equals(VehicleStatus.outOfService));

        // Admin can return Vehicle to parked when no unsafe reports are open.
        final parkResp = await harness.httpClient.put(
          harness.uri(vehiclePath(created.id)),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateVehicleRequest(
              name: 'Catering Sprinter #1 (Refitted)',
              licensePlate: 'KH-101A',
              status: VehicleStatus.parked,
            ).toJson(),
          ),
        );
        expect(parkResp.statusCode, HttpStatus.ok, reason: parkResp.body);
        expect(
          Vehicle.fromJson(_decodeJson(parkResp.body)).status,
          equals(VehicleStatus.parked),
        );

        // Admin deactivates and reactivates Vehicle.
        final deactivateResp = await harness.httpClient.post(
          harness.uri(vehicleDeactivatePath(created.id)),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(deactivateResp.statusCode, HttpStatus.ok);
        expect(
          Vehicle.fromJson(_decodeJson(deactivateResp.body)).isActive,
          isFalse,
        );

        // Default list hides inactive; includeInactive=true includes it.
        final activeOnlyResp = await harness.httpClient.get(
          harness.uri(vehiclesPath),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(
          VehicleListResponse.fromJson(_decodeJson(activeOnlyResp.body))
              .vehicles,
          isEmpty,
        );

        final allResp = await harness.httpClient.get(
          harness.uri('$vehiclesPath?includeInactive=true'),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(
          VehicleListResponse.fromJson(_decodeJson(allResp.body))
              .vehicles
              .single
              .isActive,
          isFalse,
        );

        final reactivateResp = await harness.httpClient.post(
          harness.uri(vehicleReactivatePath(created.id)),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(reactivateResp.statusCode, HttpStatus.ok);
        expect(
          Vehicle.fromJson(_decodeJson(reactivateResp.body)).isActive,
          isTrue,
        );
      },
    );
  });

  group('Condition Reports & Safety Lockout', () {
    test(
      'standalone report with photo, unsafe lockout, WebSocket broadcasts, '
      'blocked premature reactivation, and resolution returning to parked',
      () async {
        // Admin creates a Vehicle.
        final vehResp = await harness.httpClient.post(
          harness.uri(vehiclesPath),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const CreateVehicleRequest(
              name: 'Catering Cargo #2',
              licensePlate: 'KH-202',
              currentOdometer: 10000,
            ).toJson(),
          ),
        );
        final vehicle = Vehicle.fromJson(_decodeJson(vehResp.body));

        // Upload a valid PNG photo and a non-image PDF.
        final pngMedia = await _uploadMedia(
          harness,
          token: driverToken,
          bytes: _validPngBytes,
          contentType: MediaContentType.png,
        );
        final pdfMedia = await _uploadMedia(
          harness,
          token: driverToken,
          bytes: _validPdfBytes,
          contentType: MediaContentType.pdf,
        );

        // Station token is rejected from Condition Reports.
        final stationCreate = await harness.httpClient.post(
          harness.uri(conditionReportsPath),
          headers: <String, String>{
            'authorization': 'Bearer $stationToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            CreateConditionReportRequest(
              assetId: vehicle.id,
              severity: ConditionReportSeverity.minor,
              description: 'Scratched bumper.',
            ).toJson(),
          ),
        );
        expect(stationCreate.statusCode, HttpStatus.forbidden);

        // Non-image media attachment is rejected.
        final pdfAttachResp = await harness.httpClient.post(
          harness.uri(conditionReportsPath),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            CreateConditionReportRequest(
              assetId: vehicle.id,
              severity: ConditionReportSeverity.minor,
              description: 'Trying to attach PDF.',
              photoMediaId: pdfMedia.id,
            ).toJson(),
          ),
        );
        expect(pdfAttachResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(pdfAttachResp.body)).error.code,
          equals(ApiErrorCodes.invalidMediaType),
        );

        // Connect WebSocket subscriber on trips + alerts topics.
        final ws = await _connectAndSubscribe(
          harness,
          token: managerToken,
          topics: const <EventTopic>[EventTopic.trips, EventTopic.alerts],
        );
        final receivedEvents = <RealtimeEventEnvelope>[];
        final subscribedCompleter = Completer<void>();
        final wsSub = ws.listen((dynamic raw) {
          final msg = RealtimeServerMessage.fromJson(
            _decodeJson(raw as String),
          );
          if (msg is SubscribedMessage && !subscribedCompleter.isCompleted) {
            subscribedCompleter.complete();
          } else if (msg is EventServerMessage) {
            receivedEvents.add(msg.event);
          }
        });
        await subscribedCompleter.future.timeout(const Duration(seconds: 5));

        // Driver files an unsafe_do_not_use Condition Report with a photo.
        final unsafeResp1 = await harness.httpClient.post(
          harness.uri(conditionReportsPath),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            CreateConditionReportRequest(
              assetId: vehicle.id,
              severity: ConditionReportSeverity.unsafeDoNotUse,
              description: 'Rear left tire is flat.',
              photoMediaId: pngMedia.id,
            ).toJson(),
          ),
        );
        expect(
          unsafeResp1.statusCode,
          HttpStatus.created,
          reason: unsafeResp1.body,
        );
        final report1 = ConditionReport.fromJson(_decodeJson(unsafeResp1.body));
        expect(report1.assetType, equals(ConditionReportAssetType.vehicle));
        expect(report1.assetId, equals(vehicle.id));
        expect(
          report1.checkPhase,
          equals(ConditionReportCheckPhase.standalone),
        );
        expect(
          report1.severity,
          equals(ConditionReportSeverity.unsafeDoNotUse),
        );
        expect(report1.status, equals(ConditionReportStatus.open));
        expect(report1.photoMediaId, equals(pngMedia.id));
        expect(report1.photoDownloadUrl, equals(mediaContentPath(pngMedia.id)));

        // Wait briefly for WebSocket delivery.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final eventTypes = receivedEvents.map((e) => e.eventType).toSet();
        expect(
          eventTypes,
          containsAll(<String>[
            RealtimeEventTypes.conditionReportCreated,
            RealtimeEventTypes.vehicleUpdated,
            RealtimeEventTypes.alertConditionReportCreated,
            RealtimeEventTypes.alertVehicleOutOfService,
          ]),
        );

        // Vehicle is immediately locked to out_of_service.
        final lockedVehResp = await harness.httpClient.get(
          harness.uri(vehiclePath(vehicle.id)),
          headers: <String, String>{'authorization': 'Bearer $managerToken'},
        );
        final lockedVeh = Vehicle.fromJson(_decodeJson(lockedVehResp.body));
        expect(lockedVeh.status, equals(VehicleStatus.outOfService));
        expect(lockedVeh.openUnsafeReportCount, equals(1));

        // Admin cannot return Vehicle to parked while unsafe report is open.
        final prematureParkResp = await harness.httpClient.put(
          harness.uri(vehiclePath(vehicle.id)),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateVehicleRequest(
              name: 'Catering Cargo #2',
              licensePlate: 'KH-202',
              status: VehicleStatus.parked,
            ).toJson(),
          ),
        );
        expect(prematureParkResp.statusCode, HttpStatus.conflict);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(prematureParkResp.body))
              .error
              .code,
          equals(ApiErrorCodes.vehicleUnsafeReportsOpen),
        );

        // Driver cannot acknowledge or resolve a Condition Report.
        final driverPatchResp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report1.id)),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.acknowledged,
            ).toJson(),
          ),
        );
        expect(driverPatchResp.statusCode, HttpStatus.forbidden);

        // Manager acknowledges report1.
        final ackResp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report1.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.acknowledged,
            ).toJson(),
          ),
        );
        expect(ackResp.statusCode, HttpStatus.ok, reason: ackResp.body);
        final acked = ConditionReport.fromJson(_decodeJson(ackResp.body));
        expect(acked.status, equals(ConditionReportStatus.acknowledged));
        expect(acked.acknowledgedAtUtc, isNotNull);

        // Resolving without resolutionNote is rejected with 400.
        final missingNoteResp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report1.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.resolved,
              resolutionNote: '   ',
            ).toJson(),
          ),
        );
        expect(missingNoteResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(missingNoteResp.body))
              .error
              .code,
          equals(ApiErrorCodes.resolutionNoteRequired),
        );

        // Manager files a second unsafe_do_not_use report on the same Vehicle.
        final unsafeResp2 = await harness.httpClient.post(
          harness.uri(conditionReportsPath),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            CreateConditionReportRequest(
              assetId: vehicle.id,
              severity: ConditionReportSeverity.unsafeDoNotUse,
              description: 'Brake warning light stays on.',
            ).toJson(),
          ),
        );
        expect(unsafeResp2.statusCode, HttpStatus.created);
        final report2 = ConditionReport.fromJson(_decodeJson(unsafeResp2.body));

        // Resolving report1 with returnVehicleToParked=true fails with 409.
        final blockedReturnResp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report1.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.resolved,
              resolutionNote: 'Tire replaced.',
              returnVehicleToParked: true,
            ).toJson(),
          ),
        );
        expect(blockedReturnResp.statusCode, HttpStatus.conflict);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(blockedReturnResp.body))
              .error
              .code,
          equals(ApiErrorCodes.vehicleUnsafeReportsOpen),
        );

        // Resolve report1 without returning vehicle to parked.
        final resolve1Resp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report1.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.resolved,
              resolutionNote: 'Tire replaced.',
            ).toJson(),
          ),
        );
        expect(resolve1Resp.statusCode, HttpStatus.ok);

        // Now resolve final report2 with returnVehicleToParked=true.
        receivedEvents.clear();
        final resolve2Resp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report2.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.resolved,
              resolutionNote: 'Brake sensor repaired and road-tested.',
              returnVehicleToParked: true,
            ).toJson(),
          ),
        );
        expect(
          resolve2Resp.statusCode,
          HttpStatus.ok,
          reason: resolve2Resp.body,
        );
        final resolved2 =
            ConditionReport.fromJson(_decodeJson(resolve2Resp.body));
        expect(resolved2.status, equals(ConditionReportStatus.resolved));
        expect(
          resolved2.resolutionNote,
          equals('Brake sensor repaired and road-tested.'),
        );

        // Vehicle is now parked again with 0 open unsafe reports.
        final parkedVehResp = await harness.httpClient.get(
          harness.uri(vehiclePath(vehicle.id)),
          headers: <String, String>{'authorization': 'Bearer $managerToken'},
        );
        final parkedVeh = Vehicle.fromJson(_decodeJson(parkedVehResp.body));
        expect(parkedVeh.status, equals(VehicleStatus.parked));
        expect(parkedVeh.openUnsafeReportCount, equals(0));

        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          receivedEvents.map((e) => e.eventType),
          containsAll(<String>[
            RealtimeEventTypes.conditionReportUpdated,
            RealtimeEventTypes.vehicleUpdated,
          ]),
        );

        // Re-resolving an already-resolved Condition Report is rejected (409).
        final reResolveResp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(report2.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.resolved,
              resolutionNote: 'Duplicate resolution attempt.',
            ).toJson(),
          ),
        );
        expect(reResolveResp.statusCode, HttpStatus.conflict);

        // Resolving a minor report with returnVehicleToParked=true is rejected.
        final minorResp = await harness.httpClient.post(
          harness.uri(conditionReportsPath),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            CreateConditionReportRequest(
              assetId: vehicle.id,
              severity: ConditionReportSeverity.minor,
              description: 'Minor scuff on rear bumper.',
            ).toJson(),
          ),
        );
        expect(minorResp.statusCode, HttpStatus.created);
        final minorReport =
            ConditionReport.fromJson(_decodeJson(minorResp.body));
        final minorReturnResp = await harness.httpClient.patch(
          harness.uri(conditionReportPath(minorReport.id)),
          headers: <String, String>{
            'authorization': 'Bearer $managerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const UpdateConditionReportRequest(
              status: ConditionReportStatus.resolved,
              resolutionNote: 'Buffed scuff.',
              returnVehicleToParked: true,
            ).toJson(),
          ),
        );
        expect(minorReturnResp.statusCode, HttpStatus.badRequest);

        await wsSub.cancel();
        await ws.close();
      },
    );
  });
}
