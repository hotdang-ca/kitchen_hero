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
  String name = 'Mediterranean Platter',
}) async {
  final response = await harness.httpClient.post(
    harness.uri(menuItemsPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateMenuItemRequest(
        name: name,
        packRules: const <PackRuleInput>[
          PackRuleInput(
            componentName: 'Platter Tray',
            zone: PackZone.cold,
            prepHorizon: PackPrepHorizon.dayOf,
            quantityMode: PackQuantityMode.fixed,
            quantity: 1,
            unitLabel: 'tray',
          ),
        ],
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return MenuItem.fromJson(_decodeJson(response.body));
}

Future<CateringOrderDetail> _createCateringOrder(
  ApiTestHarness harness, {
  required String token,
  required String menuItemId,
  required String clientName,
  FulfillmentType fulfillmentType = FulfillmentType.delivery,
  String? deliveryAddress = '123 Main St',
}) async {
  final response = await harness.httpClient.post(
    harness.uri(cateringOrdersPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $token',
    },
    body: jsonEncode(
      CreateCateringOrderRequest(
        clientName: clientName,
        fulfillmentType: fulfillmentType,
        deliveryAddress: deliveryAddress,
        handoffAtUtc: DateTime.utc(2026, 12, 6, 17),
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: menuItemId, quantity: 2),
        ],
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return CateringOrderDetail.fromJson(_decodeJson(response.body));
}

Future<String> _pairStation(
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
    headers: <String, String>{
      'authorization': 'Bearer $adminToken',
    },
  );
  expect(codeResp.statusCode, HttpStatus.ok, reason: codeResp.body);
  final code = StationPairingCode.fromJson(_decodeJson(codeResp.body));

  final pairResp = await harness.httpClient.post(
    harness.uri(stationPairPath),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: code.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok, reason: pairResp.body);
  return StationSession.fromJson(_decodeJson(pairResp.body)).deviceToken;
}

Future<
    ({
      WebSocket socket,
      Stream<RealtimeServerMessage> messages,
    })> _connectAndSubscribe(
  ApiTestHarness harness, {
  required String token,
  required List<EventTopic> topics,
}) async {
  final wsUri = harness.wsUri(
    realtimeEventsPath,
    queryParameters: <String, String>{realtimeAuthTokenQueryParam: token},
  );
  final socket = await WebSocket.connect(wsUri.toString());
  final controller = StreamController<RealtimeServerMessage>.broadcast();
  socket
    ..listen(
      (dynamic raw) {
        if (raw is String) {
          controller.add(
            RealtimeServerMessage.fromJson(_decodeJson(raw)),
          );
        }
      },
      onDone: controller.close,
    )
    ..add(
      jsonEncode(SubscribeTopicsMessage(topics: topics).toJson()),
    );
  await controller.stream.firstWhere((msg) => msg is SubscribedMessage);
  return (socket: socket, messages: controller.stream);
}

void main() {
  late ApiTestHarness harness;
  late String adminToken;
  late String managerToken;
  late StaffMemberSummary driver1;
  late String driver1Token;
  late StaffMemberSummary driver2;
  late String driver2Token;
  late Vehicle vehicle1;
  late Vehicle vehicle2;
  late MenuItem menuItem;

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
      displayName: 'Morgan Manager',
      email: 'morgan@bistro.local',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.manager],
    );
    managerToken = (await _login(
      harness,
      email: 'morgan@bistro.local',
      password: 'Password123!',
    ))
        .accessToken;

    driver1 = await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Dana Driver',
      email: 'dana@bistro.local',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.driver],
    );
    driver1Token = (await _login(
      harness,
      email: 'dana@bistro.local',
      password: 'Password123!',
    ))
        .accessToken;

    driver2 = await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Devon Driver',
      email: 'devon@bistro.local',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.driver],
    );
    driver2Token = (await _login(
      harness,
      email: 'devon@bistro.local',
      password: 'Password123!',
    ))
        .accessToken;

    vehicle1 = await _createVehicle(
      harness,
      adminToken: adminToken,
      name: 'Sprinter 1',
      licensePlate: 'KH-101',
    );
    vehicle2 = await _createVehicle(
      harness,
      adminToken: adminToken,
      name: 'Transit 2',
      licensePlate: 'KH-202',
      currentOdometer: 5400,
    );
    menuItem = await _createMenuItem(harness, adminToken: adminToken);
  });

  group('Manager Trip assignment CRUD & invariants', () {
    test(
        'Manager creates, edits, lists, and cancels an assigned delivery Trip '
        'with multi-order Trip Stops and WebSocket broadcasts', () async {
      final order1 = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Acme Corp',
        deliveryAddress: '100 King St',
      );
      final order2 = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Acme Annex',
        deliveryAddress: '100 King St',
      );
      final order3 = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Beta Tower',
        deliveryAddress: '200 Queen St',
      );

      final ws = await _connectAndSubscribe(
        harness,
        token: managerToken,
        topics: const <EventTopic>[EventTopic.trips],
      );
      addTearDown(ws.socket.close);

      final events = <RealtimeEventEnvelope>[];
      final sub = ws.messages.listen((msg) {
        if (msg is EventServerMessage) {
          events.add(msg.event);
        }
      });
      addTearDown(sub.cancel);

      // Create assigned delivery Trip with 2 stops (stop 1 has 2 orders).
      final createResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle1.id,
            driverStaffId: driver1.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme Building',
                address: '100 King St',
                cateringOrderIds: <String>[order1.order.id, order2.order.id],
              ),
              TripStopInput(
                destinationLabel: 'Beta Tower',
                address: '200 Queen St',
                cateringOrderIds: <String>[order3.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(
        createResp.statusCode,
        HttpStatus.created,
        reason: createResp.body,
      );
      final created = Trip.fromJson(_decodeJson(createResp.body));
      expect(created.stage, TripStage.assigned);
      expect(created.purpose, TripPurpose.cateringDelivery);
      expect(created.stops, hasLength(2));
      expect(created.stops[0].sequence, 1);
      expect(created.stops[0].orders, hasLength(2));
      expect(created.stops[1].sequence, 2);
      expect(created.stops[1].orders, hasLength(1));

      // Reject double-assignment of order1 onto a second Trip.
      final duplicateResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle2.id,
            driverStaffId: driver2.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Duplicate Stop',
                address: '100 King St',
                cateringOrderIds: <String>[order1.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(duplicateResp.statusCode, HttpStatus.conflict);
      final dupErr = ApiErrorEnvelope.fromJson(_decodeJson(duplicateResp.body));
      expect(dupErr.error.code, ApiErrorCodes.orderAlreadyAssignedToTrip);

      // Driver 1 sees their own trip; Driver 2 does not and gets 403 on GET.
      final d1ListResp = await harness.httpClient.get(
        harness.uri(tripsPath),
        headers: <String, String>{'authorization': 'Bearer $driver1Token'},
      );
      expect(d1ListResp.statusCode, HttpStatus.ok);
      expect(
        TripListResponse.fromJson(_decodeJson(d1ListResp.body)).trips,
        hasLength(1),
      );

      final d2ListResp = await harness.httpClient.get(
        harness.uri(tripsPath),
        headers: <String, String>{'authorization': 'Bearer $driver2Token'},
      );
      expect(d2ListResp.statusCode, HttpStatus.ok);
      expect(
        TripListResponse.fromJson(_decodeJson(d2ListResp.body)).trips,
        isEmpty,
      );

      final d2GetResp = await harness.httpClient.get(
        harness.uri(tripPath(created.id)),
        headers: <String, String>{'authorization': 'Bearer $driver2Token'},
      );
      expect(d2GetResp.statusCode, HttpStatus.forbidden);

      // Edit assigned Trip: reassign vehicle & driver, drop order2.
      final editResp = await harness.httpClient.put(
        harness.uri(tripPath(created.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          UpdateAssignedTripRequest(
            vehicleId: vehicle2.id,
            driverStaffId: driver2.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme Building Updated',
                address: '100 King St',
                cateringOrderIds: <String>[order1.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(editResp.statusCode, HttpStatus.ok, reason: editResp.body);
      final edited = Trip.fromJson(_decodeJson(editResp.body));
      expect(edited.vehicleId, vehicle2.id);
      expect(edited.driverStaffId, driver2.id);
      expect(edited.stops, hasLength(1));
      expect(edited.stops.first.orders, hasLength(1));

      // Cancel assigned Trip: releases order1 for re-assignment.
      final cancelResp = await harness.httpClient.post(
        harness.uri(tripCancelPath(created.id)),
        headers: <String, String>{'authorization': 'Bearer $managerToken'},
      );
      expect(cancelResp.statusCode, HttpStatus.ok, reason: cancelResp.body);
      final cancelled = Trip.fromJson(_decodeJson(cancelResp.body));
      expect(cancelled.stage, TripStage.cancelled);

      // Order 1 can now be assigned to a new Trip.
      final reassignResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle1.id,
            driverStaffId: driver1.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme Building',
                address: '100 King St',
                cateringOrderIds: <String>[order1.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(reassignResp.statusCode, HttpStatus.created);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final eventTypes = events.map((e) => e.eventType).toList();
      expect(eventTypes, contains(RealtimeEventTypes.tripCreated));
      expect(eventTypes, contains(RealtimeEventTypes.tripUpdated));
      expect(eventTypes, contains(RealtimeEventTypes.tripCancelled));
    });

    test('rejects Station tokens, pickup orders, and non-Driver assignees',
        () async {
      final stationToken = await _pairStation(harness, adminToken: adminToken);
      final stationListResp = await harness.httpClient.get(
        harness.uri(tripsPath),
        headers: <String, String>{'authorization': 'Bearer $stationToken'},
      );
      expect(stationListResp.statusCode, HttpStatus.forbidden);

      final pickupOrder = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Walk-in Client',
        fulfillmentType: FulfillmentType.pickup,
        deliveryAddress: null,
      );
      final pickupResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle1.id,
            driverStaffId: driver1.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Pickup',
                address: 'Bistro',
                cateringOrderIds: <String>[pickupOrder.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(pickupResp.statusCode, HttpStatus.badRequest);

      // Non-Driver Staff Member (e.g. Manager without Driver role) rejected.
      final managerSummary = await _createStaff(
        harness,
        adminToken: adminToken,
        displayName: 'Kitchen Only',
        email: 'cook@bistro.local',
        password: 'Password123!',
        roles: const <StaffRole>[StaffRole.cook],
      );
      final deliveryOrder = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Valid Delivery',
        deliveryAddress: '999 Elm St',
      );
      final nonDriverResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle1.id,
            driverStaffId: managerSummary.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Elm St',
                address: '999 Elm St',
                cateringOrderIds: <String>[deliveryOrder.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(nonDriverResp.statusCode, HttpStatus.badRequest);

      // Non-Driver Manager cannot start a Driver non-delivery Trip.
      final managerNonDeliveryResp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle1.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Not a Driver',
            startOdometer: 12000,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(managerNonDeliveryResp.statusCode, HttpStatus.forbidden);
    });
  });

  group('Driver non-delivery Trip workflow & safety invariants', () {
    test(
        'starts non-delivery Trip, enforces single active trip per Vehicle & '
        'Driver, blocks Vehicle deactivation, enforces monotonic odometer, '
        'and parks cleanly', () async {
      // Reject odometer lower than vehicle.currentOdometer (12000).
      final lowOdoResp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle1.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Produce pickup — approved by Morgan',
            startOdometer: 11999,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(lowOdoResp.statusCode, HttpStatus.badRequest);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(lowOdoResp.body)).error.code,
        ApiErrorCodes.invalidOdometer,
      );

      // Start valid non-delivery Trip with a minor pre-trip report (does not
      // block departure).
      final startResp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle1.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Produce pickup — approved by Morgan',
            startOdometer: 12010,
            conditionCheck: const TripConditionCheckInput.issue(
              severity: ConditionReportSeverity.minor,
              description: 'Slight scratch on passenger door',
            ),
          ).toJson(),
        ),
      );
      expect(startResp.statusCode, HttpStatus.created, reason: startResp.body);
      final started = Trip.fromJson(_decodeJson(startResp.body));
      expect(started.stage, TripStage.onNonDeliveryTrip);
      expect(started.vehicleStatus, VehicleStatus.inTransit);
      expect(started.startOdometer, 12010);
      expect(started.lastRecordedOdometer, 12010);
      expect(started.startConditionPassed, isFalse);

      // Second Driver cannot take the same Vehicle.
      final sameVehicleResp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver2Token',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle1.id,
            purpose: TripPurpose.vehicleMaintenance,
            purposeNote: 'Oil change',
            startOdometer: 12010,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(sameVehicleResp.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(sameVehicleResp.body)).error.code,
        ApiErrorCodes.vehicleHasActiveTrip,
      );

      // Same Driver cannot start a second active Trip on another Vehicle.
      final sameDriverResp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle2.id,
            purpose: TripPurpose.otherAuthorized,
            purposeNote: 'Bank deposit',
            startOdometer: 5400,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(sameDriverResp.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(sameDriverResp.body)).error.code,
        ApiErrorCodes.driverHasActiveTrip,
      );

      // Admin cannot deactivate Vehicle while it has an active Trip.
      final deactivateResp = await harness.httpClient.post(
        harness.uri(vehicleDeactivatePath(vehicle1.id)),
        headers: <String, String>{'authorization': 'Bearer $adminToken'},
      );
      expect(deactivateResp.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(deactivateResp.body)).error.code,
        ApiErrorCodes.vehicleInTransit,
      );

      // Parking with lower odometer is rejected.
      final lowEndResp = await harness.httpClient.post(
        harness.uri(tripParkPath(started.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          const ParkTripRequest(
            endOdometer: 12005,
            conditionCheck: TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(lowEndResp.statusCode, HttpStatus.badRequest);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(lowEndResp.body)).error.code,
        ApiErrorCodes.invalidOdometer,
      );

      // Parking with valid odometer & passing check closes Trip & releases
      // Vehicle to parked with updated currentOdometer.
      final parkResp = await harness.httpClient.post(
        harness.uri(tripParkPath(started.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          const ParkTripRequest(
            endOdometer: 12042,
            conditionCheck: TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(parkResp.statusCode, HttpStatus.ok, reason: parkResp.body);
      final parked = Trip.fromJson(_decodeJson(parkResp.body));
      expect(parked.stage, TripStage.parked);
      expect(parked.endOdometer, 12042);
      expect(parked.vehicleStatus, VehicleStatus.parked);
      expect(parked.vehicleCurrentOdometer, 12042);
      expect(parked.endConditionPassed, isTrue);
    });

    test(
        'pre-trip unsafe_do_not_use commits Condition Report, locks Vehicle '
        'out_of_service, and rejects departure with 409', () async {
      final resp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle1.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Market run',
            startOdometer: 12000,
            conditionCheck: const TripConditionCheckInput.issue(
              severity: ConditionReportSeverity.unsafeDoNotUse,
              description: 'Brake warning light stays illuminated',
            ),
          ).toJson(),
        ),
      );
      expect(resp.statusCode, HttpStatus.conflict, reason: resp.body);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(resp.body)).error.code,
        ApiErrorCodes.vehicleUnsafeLockout,
      );

      // Vehicle is now out_of_service and has an open pre_trip Condition
      // Report persisted in PostgreSQL.
      final vehResp = await harness.httpClient.get(
        harness.uri(vehiclePath(vehicle1.id)),
        headers: <String, String>{'authorization': 'Bearer $managerToken'},
      );
      final updatedVehicle = Vehicle.fromJson(_decodeJson(vehResp.body));
      expect(updatedVehicle.status, VehicleStatus.outOfService);
      expect(updatedVehicle.openUnsafeReportCount, 1);

      final reportsResp = await harness.httpClient.get(
        harness.uri('$conditionReportsPath?assetId=${vehicle1.id}'),
        headers: <String, String>{'authorization': 'Bearer $managerToken'},
      );
      final reports =
          ConditionReportListResponse.fromJson(_decodeJson(reportsResp.body))
              .conditionReports;
      expect(reports, hasLength(1));
      expect(reports.first.checkPhase, ConditionReportCheckPhase.preTrip);
      expect(reports.first.severity, ConditionReportSeverity.unsafeDoNotUse);
    });

    test(
        'post-trip unsafe_do_not_use still closes Trip as parked with updated '
        'odometer while locking Vehicle out_of_service', () async {
      final startResp = await harness.httpClient.post(
        harness.uri(tripNonDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          StartNonDeliveryTripRequest(
            vehicleId: vehicle1.id,
            purpose: TripPurpose.vehicleMaintenance,
            purposeNote: 'Tire rotation',
            startOdometer: 12000,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(startResp.statusCode, HttpStatus.created);
      final started = Trip.fromJson(_decodeJson(startResp.body));

      final parkResp = await harness.httpClient.post(
        harness.uri(tripParkPath(started.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driver1Token',
        },
        body: jsonEncode(
          const ParkTripRequest(
            endOdometer: 12025,
            conditionCheck: TripConditionCheckInput.issue(
              severity: ConditionReportSeverity.unsafeDoNotUse,
              description: 'Flat rear-left tire upon return',
            ),
          ).toJson(),
        ),
      );
      expect(parkResp.statusCode, HttpStatus.ok, reason: parkResp.body);
      final parked = Trip.fromJson(_decodeJson(parkResp.body));
      expect(parked.stage, TripStage.parked);
      expect(parked.endOdometer, 12025);
      expect(parked.vehicleCurrentOdometer, 12025);
      expect(parked.vehicleStatus, VehicleStatus.outOfService);

      final reportsResp = await harness.httpClient.get(
        harness.uri('$conditionReportsPath?assetId=${vehicle1.id}'),
        headers: <String, String>{'authorization': 'Bearer $managerToken'},
      );
      final reports =
          ConditionReportListResponse.fromJson(_decodeJson(reportsResp.body))
              .conditionReports;
      expect(reports, hasLength(1));
      expect(reports.first.tripId, started.id);
      expect(reports.first.checkPhase, ConditionReportCheckPhase.postTrip);
      expect(reports.first.severity, ConditionReportSeverity.unsafeDoNotUse);
    });
  });
}
