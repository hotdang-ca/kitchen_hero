import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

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

Future<Vehicle> _createVehicle(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
  required String licensePlate,
  int currentOdometer = 12000,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(vehiclesPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateVehicleRequest(
        name: name,
        licensePlate: licensePlate,
        currentOdometer: currentOdometer,
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return Vehicle.fromJson(_decodeJson(response.body));
}

Future<MenuItem> _createMenuItem(
  ApiTestHarness harness, {
  required String adminToken,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(menuItemsPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      const CreateMenuItemRequest(
        name: 'Bistro Sandwich Platter',
        packRules: <PackRuleInput>[
          PackRuleInput(
            componentName: 'Sandwich Box',
            zone: PackZone.cold,
            prepHorizon: PackPrepHorizon.dayOf,
            quantityMode: PackQuantityMode.fixed,
            quantity: 1,
            unitLabel: 'box',
          ),
        ],
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return MenuItem.fromJson(_decodeJson(response.body));
}

Future<CateringOrderDetail> _createAndPackDeliveryOrder(
  ApiTestHarness harness, {
  required String managerToken,
  required String menuItemId,
  required String clientName,
  required String deliveryAddress,
  int containers = 3,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri(cateringOrdersPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $managerToken',
    },
    body: jsonEncode(
      CreateCateringOrderRequest(
        clientName: clientName,
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: deliveryAddress,
        handoffAtUtc: DateTime.utc(2026, 12, 23, 17),
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: menuItemId, quantity: 4),
        ],
      ).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created, reason: createResp.body);
  var detail = CateringOrderDetail.fromJson(_decodeJson(createResp.body));

  for (final item in detail.packItems) {
    final resolveResp = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(detail.order.id, item.id)),
      headers: <String, String>{
        'content-type': 'application/json',
        'authorization': 'Bearer $managerToken',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(status: PackItemStatus.packed).toJson(),
      ),
    );
    expect(resolveResp.statusCode, HttpStatus.ok, reason: resolveResp.body);
    detail = CateringOrderDetail.fromJson(_decodeJson(resolveResp.body));
  }

  final packResp = await harness.httpClient.post(
    harness.uri(cateringOrderPackPath(detail.order.id)),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $managerToken',
    },
    body: jsonEncode(
      MarkOrderPackedRequest(containerCount: containers).toJson(),
    ),
  );
  expect(packResp.statusCode, HttpStatus.ok, reason: packResp.body);
  return CateringOrderDetail.fromJson(_decodeJson(packResp.body));
}

Future<String> _pairStationToken(
  ApiTestHarness harness, {
  required String adminToken,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri(adminStationsPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      const CreateStationRequest(
        name: 'Packaging Counter',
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
  return StationSession.fromJson(_decodeJson(pairResp.body)).deviceToken;
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 23, 14),
    );
  });

  setUp(() async {
    await harness.resetState();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group('Manager Trip Force-Close Reconciliation Seam 1 API', () {
    test(
      'force-closes an en_route delivery Trip with mark_delivered and '
      'return_to_packed dispositions, releases returned order for re-dispatch, '
      'updates odometer, and broadcasts WebSocket events',
      () async {
        final admin = await _login(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        await _createStaff(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Jordan Manager',
          email: 'manager@restaurant.test',
          password: 'Password123!',
          roles: const <StaffRole>[StaffRole.manager],
        );
        await _createStaff(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Alex Driver',
          email: 'driver@restaurant.test',
          password: 'Password123!',
          roles: const <StaffRole>[StaffRole.driver],
        );
        final manager = await _login(
          harness,
          email: 'manager@restaurant.test',
          password: 'Password123!',
        );
        final driver = await _login(
          harness,
          email: 'driver@restaurant.test',
          password: 'Password123!',
        );
        final vehicle = await _createVehicle(
          harness,
          adminToken: admin.accessToken,
          name: 'Sprinter 1',
          licensePlate: 'KH-101',
        );
        final menuItem = await _createMenuItem(
          harness,
          adminToken: admin.accessToken,
        );
        final order1 = await _createAndPackDeliveryOrder(
          harness,
          managerToken: manager.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Corp',
          deliveryAddress: '100 King St',
          containers: 4,
        );
        final order2 = await _createAndPackDeliveryOrder(
          harness,
          managerToken: manager.accessToken,
          menuItemId: menuItem.id,
          clientName: 'Beta Labs',
          deliveryAddress: '200 Queen St',
          containers: 2,
        );

        // Driver self-starts a 2-stop delivery Trip.
        final startResp = await harness.httpClient.post(
          harness.uri(tripDeliveryPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${driver.accessToken}',
          },
          body: jsonEncode(
            StartDeliveryTripRequest(
              vehicleId: vehicle.id,
              stops: <TripStopInput>[
                TripStopInput(
                  destinationLabel: 'Acme HQ',
                  address: '100 King St',
                  cateringOrderIds: <String>[order1.order.id],
                ),
                TripStopInput(
                  destinationLabel: 'Beta Office',
                  address: '200 Queen St',
                  cateringOrderIds: <String>[order2.order.id],
                ),
              ],
              orderLoads: <DriverOrderLoadInput>[
                DriverOrderLoadInput(
                  cateringOrderId: order1.order.id,
                  actualContainerCount: 4,
                ),
                DriverOrderLoadInput(
                  cateringOrderId: order2.order.id,
                  actualContainerCount: 2,
                ),
              ],
              startOdometer: 12050,
              conditionCheck: const TripConditionCheckInput.passed(),
            ).toJson(),
          ),
        );
        expect(
          startResp.statusCode,
          HttpStatus.created,
          reason: startResp.body,
        );
        final activeTrip = Trip.fromJson(_decodeJson(startResp.body));
        final stop1 = activeTrip.stops[0];
        final stop2 = activeTrip.stops[1];

        // Subscribe Manager to trips, orders, and packaging WebSocket topics.
        final ws = await WebSocket.connect(
          harness.wsUri(realtimeEventsPath).toString(),
          headers: <String, Object>{
            'authorization': 'Bearer ${manager.accessToken}',
          },
        );
        addTearDown(ws.close);
        final events = <RealtimeEventEnvelope>[];
        final sub = ws.listen((raw) {
          final msg = RealtimeServerMessage.fromJson(
            _decodeJson(raw as String),
          );
          if (msg is EventServerMessage) {
            events.add(msg.event);
          }
        });
        addTearDown(sub.cancel);
        ws.add(
          jsonEncode(
            const SubscribeTopicsMessage(
              topics: <EventTopic>[
                EventTopic.trips,
                EventTopic.orders,
                EventTopic.packaging,
              ],
            ).toJson(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Reject missing disposition for Stop 2.
        final missingDispResp = await harness.httpClient.post(
          harness.uri(tripForceClosePath(activeTrip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${manager.accessToken}',
          },
          body: jsonEncode(
            ForceCloseTripRequest(
              forceCloseNote: 'Driver forgot to park',
              stopDispositions: <ForceCloseStopDispositionInput>[
                ForceCloseStopDispositionInput(
                  stopId: stop1.id,
                  disposition: ForceCloseStopDisposition.markDelivered,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(missingDispResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(missingDispResp.body))
              .error
              .code,
          ApiErrorCodes.stopDispositionRequired,
        );

        // Reject non-monotonic closing odometer (< 12050).
        final badOdoResp = await harness.httpClient.post(
          harness.uri(tripForceClosePath(activeTrip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${manager.accessToken}',
          },
          body: jsonEncode(
            ForceCloseTripRequest(
              forceCloseNote: 'Driver forgot to park',
              endOdometer: 12049,
              stopDispositions: <ForceCloseStopDispositionInput>[
                ForceCloseStopDispositionInput(
                  stopId: stop1.id,
                  disposition: ForceCloseStopDisposition.markDelivered,
                ),
                ForceCloseStopDispositionInput(
                  stopId: stop2.id,
                  disposition: ForceCloseStopDisposition.returnToPacked,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(badOdoResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(badOdoResp.body)).error.code,
          ApiErrorCodes.invalidOdometer,
        );

        // Force-close with Stop 1 -> mark_delivered,
        // Stop 2 -> return_to_packed.
        final forceCloseResp = await harness.httpClient.post(
          harness.uri(tripForceClosePath(activeTrip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${manager.accessToken}',
          },
          body: jsonEncode(
            ForceCloseTripRequest(
              forceCloseNote:
                  'Confirmed Stop 1 dropped off; Stop 2 returned to bistro.',
              endOdometer: 12085,
              stopDispositions: <ForceCloseStopDispositionInput>[
                ForceCloseStopDispositionInput(
                  stopId: stop1.id,
                  disposition: ForceCloseStopDisposition.markDelivered,
                ),
                ForceCloseStopDispositionInput(
                  stopId: stop2.id,
                  disposition: ForceCloseStopDisposition.returnToPacked,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(
          forceCloseResp.statusCode,
          HttpStatus.ok,
          reason: forceCloseResp.body,
        );
        final closed = Trip.fromJson(_decodeJson(forceCloseResp.body));
        expect(closed.stage, TripStage.forceClosed);
        expect(closed.endOdometer, 12085);
        expect(closed.lastRecordedOdometer, 12085);
        expect(closed.vehicleStatus, VehicleStatus.parked);
        expect(closed.vehicleCurrentOdometer, 12085);
        expect(closed.forceClosedAtUtc, isNotNull);
        expect(closed.forceClosedByStaffId, manager.staffMember.id);
        expect(closed.forceClosedByStaffName, 'Jordan Manager');
        expect(
          closed.forceCloseNote,
          'Confirmed Stop 1 dropped off; Stop 2 returned to bistro.',
        );
        expect(closed.stops[0].stage, TripStopStage.completed);
        expect(
          closed.stops[0].orders.single.orderStatus,
          CateringOrderStatus.delivered,
        );
        expect(closed.stops[1].stage, TripStopStage.skipped);
        expect(
          closed.stops[1].orders.single.orderStatus,
          CateringOrderStatus.packed,
        );

        // Verify returned order is back in ready_orders and can be
        // re-dispatched.
        final readyResp = await harness.httpClient.get(
          harness.uri(tripReadyOrdersPath),
          headers: <String, String>{
            'authorization': 'Bearer ${driver.accessToken}',
          },
        );
        expect(readyResp.statusCode, HttpStatus.ok, reason: readyResp.body);
        final readyOrders =
            ReadyDeliveryOrdersResponse.fromJson(_decodeJson(readyResp.body))
                .orders;
        expect(
          readyOrders.map((o) => o.cateringOrderId),
          <String>[order2.order.id],
        );

        // Re-assign the returned order on a brand new Trip.
        final reassignResp = await harness.httpClient.post(
          harness.uri(tripsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${manager.accessToken}',
          },
          body: jsonEncode(
            CreateAssignedTripRequest(
              vehicleId: vehicle.id,
              driverStaffId: driver.staffMember.id,
              stops: <TripStopInput>[
                TripStopInput(
                  destinationLabel: 'Beta Office Redelivery',
                  address: '200 Queen St',
                  cateringOrderIds: <String>[order2.order.id],
                ),
              ],
            ).toJson(),
          ),
        );
        expect(
          reassignResp.statusCode,
          HttpStatus.created,
          reason: reassignResp.body,
        );

        // Verify real-time WebSocket broadcasts arrived across trips, orders,
        // and packaging.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          events.any(
            (e) =>
                e.topic == EventTopic.trips &&
                e.eventType == RealtimeEventTypes.tripForceClosed,
          ),
          isTrue,
        );
        expect(
          events.any(
            (e) =>
                e.topic == EventTopic.trips &&
                e.eventType == RealtimeEventTypes.vehicleUpdated,
          ),
          isTrue,
        );
        expect(
          events.any(
            (e) =>
                e.topic == EventTopic.orders &&
                e.eventType == RealtimeEventTypes.orderUpdated &&
                e.payload['orderId'] == order2.order.id &&
                e.payload['status'] == CateringOrderStatus.packed.wireValue,
          ),
          isTrue,
        );
        expect(
          events.any(
            (e) =>
                e.topic == EventTopic.packaging &&
                e.eventType == RealtimeEventTypes.orderUpdated &&
                e.payload['orderId'] == order2.order.id,
          ),
          isTrue,
        );
      },
    );

    test(
      'preserves out_of_service Vehicle lock, allows optional odometer on '
      'non-delivery Trip, and enforces RBAC and active-stage guards',
      () async {
        final admin = await _login(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        await _createStaff(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Alex Driver',
          email: 'driver@restaurant.test',
          password: 'Password123!',
          roles: const <StaffRole>[StaffRole.driver],
        );
        final driver = await _login(
          harness,
          email: 'driver@restaurant.test',
          password: 'Password123!',
        );
        final stationToken = await _pairStationToken(
          harness,
          adminToken: admin.accessToken,
        );
        final vehicle = await _createVehicle(
          harness,
          adminToken: admin.accessToken,
          name: 'Transit 2',
          licensePlate: 'KH-202',
          currentOdometer: 5000,
        );

        // Driver starts a non-delivery supply_run Trip.
        final startResp = await harness.httpClient.post(
          harness.uri(tripNonDeliveryPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${driver.accessToken}',
          },
          body: jsonEncode(
            StartNonDeliveryTripRequest(
              vehicleId: vehicle.id,
              purpose: TripPurpose.supplyRun,
              purposeNote: 'Produce market pickup',
              startOdometer: 5020,
              conditionCheck: const TripConditionCheckInput.passed(),
            ).toJson(),
          ),
        );
        expect(
          startResp.statusCode,
          HttpStatus.created,
          reason: startResp.body,
        );
        final trip = Trip.fromJson(_decodeJson(startResp.body));

        // File an unsafe_do_not_use Condition Report while Vehicle is out,
        // locking it to out_of_service.
        final reportResp = await harness.httpClient.post(
          harness.uri(conditionReportsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${driver.accessToken}',
          },
          body: jsonEncode(
            CreateConditionReportRequest(
              assetId: vehicle.id,
              severity: ConditionReportSeverity.unsafeDoNotUse,
              description: 'Brake warning light illuminated',
            ).toJson(),
          ),
        );
        expect(
          reportResp.statusCode,
          HttpStatus.created,
          reason: reportResp.body,
        );

        // Driver cannot force-close (403).
        final driverAttempt = await harness.httpClient.post(
          harness.uri(tripForceClosePath(trip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${driver.accessToken}',
          },
          body: jsonEncode(
            const ForceCloseTripRequest(forceCloseNote: 'Self close').toJson(),
          ),
        );
        expect(driverAttempt.statusCode, HttpStatus.forbidden);

        // Station token cannot force-close (403).
        final stationAttempt = await harness.httpClient.post(
          harness.uri(tripForceClosePath(trip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $stationToken',
          },
          body: jsonEncode(
            const ForceCloseTripRequest(forceCloseNote: 'Station close')
                .toJson(),
          ),
        );
        expect(stationAttempt.statusCode, HttpStatus.forbidden);

        // Empty audit note rejected (400).
        final emptyNoteResp = await harness.httpClient.post(
          harness.uri(tripForceClosePath(trip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${admin.accessToken}',
          },
          body: jsonEncode(
            const ForceCloseTripRequest(forceCloseNote: '   ').toJson(),
          ),
        );
        expect(emptyNoteResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(emptyNoteResp.body)).error.code,
          ApiErrorCodes.forceCloseNoteRequired,
        );

        // Admin force-closes without endOdometer: odometer stays 5020 and
        // Vehicle remains out_of_service.
        final forceCloseResp = await harness.httpClient.post(
          harness.uri(tripForceClosePath(trip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${admin.accessToken}',
          },
          body: jsonEncode(
            const ForceCloseTripRequest(
              forceCloseNote: 'Towed back to bistro; vehicle locked unsafe.',
            ).toJson(),
          ),
        );
        expect(
          forceCloseResp.statusCode,
          HttpStatus.ok,
          reason: forceCloseResp.body,
        );
        final closed = Trip.fromJson(_decodeJson(forceCloseResp.body));
        expect(closed.stage, TripStage.forceClosed);
        expect(closed.endOdometer, isNull);
        expect(closed.lastRecordedOdometer, 5020);
        expect(closed.vehicleCurrentOdometer, 5020);
        expect(closed.vehicleStatus, VehicleStatus.outOfService);

        // Attempting to force-close a non-active (already force_closed) Trip
        // is rejected with 409 Conflict.
        final secondClose = await harness.httpClient.post(
          harness.uri(tripForceClosePath(trip.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${admin.accessToken}',
          },
          body: jsonEncode(
            const ForceCloseTripRequest(forceCloseNote: 'Duplicate close')
                .toJson(),
          ),
        );
        expect(secondClose.statusCode, HttpStatus.conflict);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(secondClose.body)).error.code,
          ApiErrorCodes.invalidTripStageTransition,
        );
      },
    );
  });
}
