import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

Future<AuthSession> _login(
  ApiTestHarness harness, {
  required String email,
  required String password,
}) async {
  final response = await harness.httpClient.post(
    harness.uri('/api/v1/auth/login'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.ok, reason: response.body);
  return AuthSession.fromJson(
    Map<String, Object?>.from(jsonDecode(response.body) as Map),
  );
}

Future<StaffMemberSummary> _createStaff(
  ApiTestHarness harness, {
  required String adminToken,
  required String displayName,
  required String email,
  required List<StaffRole> roles,
  String password = 'staff-password-123',
  String? pin,
}) async {
  final response = await harness.httpClient.post(
    harness.uri('/api/v1/admin/staff'),
    headers: <String, String>{
      'authorization': 'Bearer $adminToken',
      'content-type': 'application/json',
    },
    body: jsonEncode(
      CreateStaffMemberRequest(
        displayName: displayName,
        email: email,
        roles: roles,
        password: password,
        pin: pin,
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return StaffMemberSummary.fromJson(
    Map<String, Object?>.from(jsonDecode(response.body) as Map),
  );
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
      'authorization': 'Bearer $adminToken',
      'content-type': 'application/json',
    },
    body: jsonEncode(
      CreateStationRequest(
        name: name,
        defaultView: defaultView,
      ).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created, reason: createResp.body);
  final station = StationSummary.fromJson(
    Map<String, Object?>.from(jsonDecode(createResp.body) as Map),
  );

  final codeResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
    headers: <String, String>{'authorization': 'Bearer $adminToken'},
  );
  expect(codeResp.statusCode, HttpStatus.ok, reason: codeResp.body);
  final pairingCode = StationPairingCode.fromJson(
    Map<String, Object?>.from(jsonDecode(codeResp.body) as Map),
  );

  final pairResp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pair'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok, reason: pairResp.body);
  return StationSession.fromJson(
    Map<String, Object?>.from(jsonDecode(pairResp.body) as Map),
  );
}

Future<StationActingSession> _verifyStationPin(
  ApiTestHarness harness, {
  required String deviceToken,
  required String staffMemberId,
  required String pin,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pin/verify'),
    headers: <String, String>{
      'authorization': 'Bearer $deviceToken',
      'content-type': 'application/json',
    },
    body: jsonEncode(
      VerifyStationPinRequest(
        staffMemberId: staffMemberId,
        pin: pin,
      ).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok, reason: resp.body);
  return StationActingSession.fromJson(
    Map<String, Object?>.from(jsonDecode(resp.body) as Map),
  );
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 25, 14),
    );
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 12, 25, 14));
    await harness.resetState();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group('Idempotency-Key server-side enforcement (ADR-0004)', () {
    test(
      'replays cached 2xx checklist update without duplicate audit events, '
      'rejects payload mismatch with 409, does not cache 4xx, and expires '
      'after 24 hours',
      () async {
        final adminSession = await _login(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        final adminToken = adminSession.accessToken;

        // Create a template with one measurement item and start an ad-hoc run.
        final templateResp = await harness.httpClient.post(
          harness.uri('/api/v1/checklists/templates'),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const CreateChecklistTemplateRequest(
              title: 'Cooler Temps',
              assignedRoles: <StaffRole>[StaffRole.cook, StaffRole.admin],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Walk-in cooler temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: 'C',
                  minValue: 0,
                  maxValue: 4,
                ),
                ChecklistTemplateItemInput(
                  label: 'Freezer door seal check',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(
          templateResp.statusCode,
          HttpStatus.created,
          reason: templateResp.body,
        );
        final template = ChecklistTemplate.fromJson(
          Map<String, Object?>.from(jsonDecode(templateResp.body) as Map),
        );

        final runResp = await harness.httpClient.post(
          harness.uri('/api/v1/checklists/runs'),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            StartAdHocChecklistRunRequest(templateId: template.id).toJson(),
          ),
        );
        expect(runResp.statusCode, HttpStatus.created, reason: runResp.body);
        final run = ChecklistRunDetail.fromJson(
          Map<String, Object?>.from(jsonDecode(runResp.body) as Map),
        );
        final itemId = run.items.first.id;
        final itemUri =
            harness.uri('/api/v1/checklists/runs/${run.run.id}/items/$itemId');

        // 1) A 4xx validation error with an Idempotency-Key must NOT be cached.
        const badThenGoodKey = 'idem-checklist-4xx-then-2xx';
        final badResp = await harness.httpClient.patch(
          itemUri,
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: badThenGoodKey,
          },
          body: jsonEncode(const <String, Object?>{
            'state': 'measured',
            // Missing required measurementValue -> 400 validation_error
          }),
        );
        expect(badResp.statusCode, HttpStatus.badRequest);

        // Retrying the same key with a valid payload succeeds (not masked by
        // cached 400 or rejected as 409).
        final firstGoodResp = await harness.httpClient.patch(
          itemUri,
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: badThenGoodKey,
          },
          body: jsonEncode(const <String, Object?>{
            'state': 'measured',
            'measurementValue': 3.2,
            'note': 'Within range',
          }),
        );
        expect(
          firstGoodResp.statusCode,
          HttpStatus.ok,
          reason: firstGoodResp.body,
        );

        // 2) Duplicate replay with identical semantic payload (reordered keys)
        // returns cached 200 without creating a second audit event.
        final replayResp = await harness.httpClient.patch(
          itemUri,
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: badThenGoodKey,
          },
          body: jsonEncode(const <String, Object?>{
            'note': 'Within range',
            'measurementValue': 3.2,
            'state': 'measured',
          }),
        );
        expect(replayResp.statusCode, HttpStatus.ok);
        expect(replayResp.body, firstGoodResp.body);

        final eventsAfterReplayResp = await harness.httpClient.get(
          harness.uri('/api/v1/checklists/runs/${run.run.id}/events'),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(eventsAfterReplayResp.statusCode, HttpStatus.ok);
        final eventsAfterReplayJson =
            jsonDecode(eventsAfterReplayResp.body) as Map<String, Object?>;
        final eventsAfterReplay = eventsAfterReplayJson['events']! as List;
        expect(eventsAfterReplay, hasLength(1));

        // 3) Reusing the same key with a different payload returns 409
        // Conflict.
        final mismatchResp = await harness.httpClient.patch(
          itemUri,
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: badThenGoodKey,
          },
          body: jsonEncode(const <String, Object?>{
            'state': 'measured',
            'measurementValue': 3.9,
            'note': 'Different payload',
          }),
        );
        expect(mismatchResp.statusCode, HttpStatus.conflict);
        final mismatchEnvelope = ApiErrorEnvelope.fromJson(
          Map<String, Object?>.from(jsonDecode(mismatchResp.body) as Map),
        );
        expect(
          mismatchEnvelope.error.code,
          ApiErrorCodes.idempotencyKeyConflict,
        );

        // 4) Advancing MutableClock past 24h expires the key and allows fresh
        // execution.
        harness.clock.advance(const Duration(hours: 24, minutes: 1));
        final freshAdminSession = await _login(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );

        final afterExpiryResp = await harness.httpClient.patch(
          itemUri,
          headers: <String, String>{
            'authorization': 'Bearer ${freshAdminSession.accessToken}',
            'content-type': 'application/json',
            idempotencyKeyHeader: badThenGoodKey,
          },
          body: jsonEncode(const <String, Object?>{
            'state': 'measured',
            'measurementValue': 2.5,
            'note': 'After 24h TTL',
          }),
        );
        expect(
          afterExpiryResp.statusCode,
          HttpStatus.ok,
          reason: afterExpiryResp.body,
        );

        final eventsAfterExpiryResp = await harness.httpClient.get(
          harness.uri('/api/v1/checklists/runs/${run.run.id}/events'),
          headers: <String, String>{
            'authorization': 'Bearer ${freshAdminSession.accessToken}',
          },
        );
        final eventsAfterExpiryJson =
            jsonDecode(eventsAfterExpiryResp.body) as Map<String, Object?>;
        final eventsAfterExpiry = eventsAfterExpiryJson['events']! as List;
        expect(eventsAfterExpiry, hasLength(2));
      },
    );

    test(
      'prevents duplicate Variances on replayed Station Pack Item resolution '
      'even after re-verifying PIN',
      () async {
        final adminSession = await _login(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        final adminToken = adminSession.accessToken;

        final packager = await _createStaff(
          harness,
          adminToken: adminToken,
          displayName: 'Pat Packager',
          email: 'pat.packager@bistro.local',
          roles: const <StaffRole>[StaffRole.packager],
          pin: '2468',
        );
        final stationSession = await _createAndPairStation(
          harness,
          adminToken: adminToken,
          name: 'Packaging Station',
          defaultView: StationDefaultView.packaging,
        );
        final acting1 = await _verifyStationPin(
          harness,
          deviceToken: stationSession.deviceToken,
          staffMemberId: packager.id,
          pin: '2468',
        );

        // Create a Menu Item + Pack Rule and a scheduled Catering Order.
        final menuResp = await harness.httpClient.post(
          harness.uri('/api/v1/catering/menu_items'),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const CreateMenuItemRequest(
              name: 'Sandwich Platter',
              category: 'Platters',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Napkin Pack',
                  unitLabel: 'packs',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(menuResp.statusCode, HttpStatus.created, reason: menuResp.body);
        final menuItem = MenuItem.fromJson(
          Map<String, Object?>.from(jsonDecode(menuResp.body) as Map),
        );

        final orderResp = await harness.httpClient.post(
          harness.uri('/api/v1/catering/orders'),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Acme Corp',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 25, 18),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 2),
              ],
            ).toJson(),
          ),
        );
        expect(
          orderResp.statusCode,
          HttpStatus.created,
          reason: orderResp.body,
        );
        final order = CateringOrderDetail.fromJson(
          Map<String, Object?>.from(jsonDecode(orderResp.body) as Map),
        );
        final packItemId = order.packItems.single.id;
        final resolveUri = harness.uri(
          '/api/v1/catering/orders/${order.order.id}/pack_items/$packItemId',
        );

        const idemKey = 'idem-pack-shorted-1';
        final payload = const ResolvePackItemRequest(
          status: PackItemStatus.shorted,
          reason: 'Out of linen napkins',
        ).toJson();

        final firstResp = await harness.httpClient.patch(
          resolveUri,
          headers: <String, String>{
            'authorization': 'Bearer ${stationSession.deviceToken}',
            actingStaffTokenHeader: acting1.actingToken,
            'content-type': 'application/json',
            idempotencyKeyHeader: idemKey,
          },
          body: jsonEncode(payload),
        );
        expect(firstResp.statusCode, HttpStatus.ok, reason: firstResp.body);

        // Re-verify PIN to obtain a fresh acting token for the same Staff
        // Member on the same Station, then replay with the same key.
        final acting2 = await _verifyStationPin(
          harness,
          deviceToken: stationSession.deviceToken,
          staffMemberId: packager.id,
          pin: '2468',
        );
        final replayResp = await harness.httpClient.patch(
          resolveUri,
          headers: <String, String>{
            'authorization': 'Bearer ${stationSession.deviceToken}',
            actingStaffTokenHeader: acting2.actingToken,
            'content-type': 'application/json',
            idempotencyKeyHeader: idemKey,
          },
          body: jsonEncode(payload),
        );
        expect(replayResp.statusCode, HttpStatus.ok, reason: replayResp.body);
        expect(replayResp.body, firstResp.body);

        // Only one Variance should exist.
        final variancesResp = await harness.httpClient.get(
          harness.uri('/api/v1/catering/orders/${order.order.id}/variances'),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(variancesResp.statusCode, HttpStatus.ok);
        final variancesJson =
            jsonDecode(variancesResp.body) as Map<String, Object?>;
        final variances = variancesJson['variances']! as List<Object?>;
        expect(variances, hasLength(1));

        // A different Staff Member on the same Station using the same
        // Idempotency-Key with a different payload must NOT collide with
        // Pat's scoped idempotency record (no cross-Staff 409 leak).
        final otherPackager = await _createStaff(
          harness,
          adminToken: adminToken,
          displayName: 'Sam Packager',
          email: 'sam.packager@bistro.local',
          roles: const <StaffRole>[StaffRole.packager],
          pin: '8642',
        );
        final otherActing = await _verifyStationPin(
          harness,
          deviceToken: stationSession.deviceToken,
          staffMemberId: otherPackager.id,
          pin: '8642',
        );
        final otherStaffResp = await harness.httpClient.patch(
          resolveUri,
          headers: <String, String>{
            'authorization': 'Bearer ${stationSession.deviceToken}',
            actingStaffTokenHeader: otherActing.actingToken,
            'content-type': 'application/json',
            idempotencyKeyHeader: idemKey,
          },
          body: jsonEncode(
            const ResolvePackItemRequest(
              status: PackItemStatus.packed,
            ).toJson(),
          ),
        );
        expect(
          otherStaffResp.statusCode,
          HttpStatus.ok,
          reason: otherStaffResp.body,
        );
      },
    );

    test(
      'replays Driver Trip startNonDeliveryTrip (201) and parkTrip (200) '
      'idempotently without false 409 state-transition conflicts',
      () async {
        final adminSession = await _login(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        final adminToken = adminSession.accessToken;

        await _createStaff(
          harness,
          adminToken: adminToken,
          displayName: 'Dana Driver',
          email: 'dana.driver@bistro.local',
          roles: const <StaffRole>[StaffRole.driver],
          password: 'driver-password-123',
        );
        final driverSession = await _login(
          harness,
          email: 'dana.driver@bistro.local',
          password: 'driver-password-123',
        );
        final driverToken = driverSession.accessToken;

        final vehicleResp = await harness.httpClient.post(
          harness.uri('/api/v1/vehicles'),
          headers: <String, String>{
            'authorization': 'Bearer $adminToken',
            'content-type': 'application/json',
          },
          body: jsonEncode(
            const CreateVehicleRequest(
              name: 'Catering Van 1',
              licensePlate: 'KH-101',
              currentOdometer: 10000,
            ).toJson(),
          ),
        );
        expect(
          vehicleResp.statusCode,
          HttpStatus.created,
          reason: vehicleResp.body,
        );
        final vehicle = Vehicle.fromJson(
          Map<String, Object?>.from(jsonDecode(vehicleResp.body) as Map),
        );

        const startKey = 'idem-trip-start-1';
        final startBody = jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Ice & produce run',
            startOdometer: 10000,
            conditionCheck: const TripConditionCheckInput(passed: true),
          ).toJson(),
        );

        final startResp1 = await harness.httpClient.post(
          harness.uri('/api/v1/trips/non_delivery'),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: startKey,
          },
          body: startBody,
        );
        expect(
          startResp1.statusCode,
          HttpStatus.created,
          reason: startResp1.body,
        );
        final trip = Trip.fromJson(
          Map<String, Object?>.from(jsonDecode(startResp1.body) as Map),
        );

        // Replaying startNonDeliveryTrip returns cached 201 instead of 409.
        final startResp2 = await harness.httpClient.post(
          harness.uri('/api/v1/trips/non_delivery'),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: startKey,
          },
          body: startBody,
        );
        expect(startResp2.statusCode, HttpStatus.created);
        expect(startResp2.body, startResp1.body);

        // Now park the Trip and replay parkTrip idempotently.
        const parkKey = 'idem-trip-park-1';
        final parkBody = jsonEncode(
          const ParkTripRequest(
            endOdometer: 10018,
            conditionCheck: TripConditionCheckInput(passed: true),
          ).toJson(),
        );

        final parkResp1 = await harness.httpClient.post(
          harness.uri('/api/v1/trips/${trip.id}/park'),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: parkKey,
          },
          body: parkBody,
        );
        expect(parkResp1.statusCode, HttpStatus.ok, reason: parkResp1.body);

        final parkResp2 = await harness.httpClient.post(
          harness.uri('/api/v1/trips/${trip.id}/park'),
          headers: <String, String>{
            'authorization': 'Bearer $driverToken',
            'content-type': 'application/json',
            idempotencyKeyHeader: parkKey,
          },
          body: parkBody,
        );
        expect(parkResp2.statusCode, HttpStatus.ok);
        expect(parkResp2.body, parkResp1.body);
      },
    );
  });
}
