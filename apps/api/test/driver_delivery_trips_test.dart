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
  List<String> dietaryTags = const <String>[],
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
        dietaryTags: dietaryTags,
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: menuItemId, quantity: 2),
        ],
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return CateringOrderDetail.fromJson(_decodeJson(response.body));
}

Future<CateringOrderDetail> _packOrder(
  ApiTestHarness harness, {
  required String token,
  required CateringOrderDetail order,
  int totalContainers = 4,
  int? hotContainers = 2,
  int? coldContainers = 1,
  int? dryContainers = 1,
}) async {
  for (final item in order.packItems) {
    final res = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(order.order.id, item.id)),
      headers: <String, String>{
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(status: PackItemStatus.packed).toJson(),
      ),
    );
    expect(res.statusCode, HttpStatus.ok, reason: res.body);
  }
  final packRes = await harness.httpClient.post(
    harness.uri(cateringOrderPackPath(order.order.id)),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $token',
    },
    body: jsonEncode(
      MarkOrderPackedRequest(
        containerCount: totalContainers,
        hotContainers: hotContainers,
        coldContainers: coldContainers,
        dryContainers: dryContainers,
      ).toJson(),
    ),
  );
  expect(packRes.statusCode, HttpStatus.ok, reason: packRes.body);
  return CateringOrderDetail.fromJson(_decodeJson(packRes.body));
}

void main() {
  late ApiTestHarness harness;
  late String adminToken;
  late String managerToken;
  late String driverToken;
  late StaffMemberSummary driverStaff;
  late String secondDriverToken;
  late Vehicle vehicle;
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
      email: 'manager@kitchenhero.test',
      password: 'ManagerPassword123!',
      roles: const <StaffRole>[StaffRole.manager],
    );
    managerToken = (await _login(
      harness,
      email: 'manager@kitchenhero.test',
      password: 'ManagerPassword123!',
    ))
        .accessToken;

    driverStaff = await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Dana Driver',
      email: 'driver@kitchenhero.test',
      password: 'DriverPassword123!',
      roles: const <StaffRole>[StaffRole.driver],
    );
    driverToken = (await _login(
      harness,
      email: 'driver@kitchenhero.test',
      password: 'DriverPassword123!',
    ))
        .accessToken;

    await _createStaff(
      harness,
      adminToken: adminToken,
      displayName: 'Sam Driver',
      email: 'driver2@kitchenhero.test',
      password: 'DriverPassword123!',
      roles: const <StaffRole>[StaffRole.driver],
    );
    secondDriverToken = (await _login(
      harness,
      email: 'driver2@kitchenhero.test',
      password: 'DriverPassword123!',
    ))
        .accessToken;

    vehicle = await _createVehicle(
      harness,
      adminToken: adminToken,
      name: 'Sprinter 1',
      licensePlate: 'KH-101',
    );
    menuItem = await _createMenuItem(harness, adminToken: adminToken);
  });

  group('Ready Delivery Orders & Driver Pre-Departure Adjustment', () {
    test(
        'Driver lists only packed unassigned delivery orders and can drop an '
        'unready order and add a ready order on an assigned Trip', () async {
      final unreadyOrder = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Unready Corp',
        deliveryAddress: '100 Delay Ave',
      );
      final packedAssigned = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Corp',
          dietaryTags: const <String>['Nut-Free'],
        ),
      );
      final packedUnassigned = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Beta Tower',
          deliveryAddress: '456 Oak Ave',
        ),
        totalContainers: 3,
      );
      // Pickup order (packed) must never appear in ready delivery orders.
      await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Pickup Client',
          fulfillmentType: FulfillmentType.pickup,
          deliveryAddress: null,
        ),
        totalContainers: 2,
      );

      // Manager assigns a Trip with both unreadyOrder and packedAssigned.
      final assignResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle.id,
            driverStaffId: driverStaff.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Unready Stop',
                address: '100 Delay Ave',
                cateringOrderIds: <String>[unreadyOrder.order.id],
              ),
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '123 Main St',
                cateringOrderIds: <String>[packedAssigned.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(
        assignResp.statusCode,
        HttpStatus.created,
        reason: assignResp.body,
      );
      final assignedTrip = Trip.fromJson(_decodeJson(assignResp.body));

      // Ready delivery orders should contain ONLY packedUnassigned.
      final readyResp = await harness.httpClient.get(
        harness.uri(tripReadyOrdersPath),
        headers: <String, String>{
          'authorization': 'Bearer $driverToken',
        },
      );
      expect(readyResp.statusCode, HttpStatus.ok, reason: readyResp.body);
      final readyOrders =
          ReadyDeliveryOrdersResponse.fromJson(_decodeJson(readyResp.body))
              .orders;
      expect(readyOrders.map((o) => o.cateringOrderId), <String>[
        packedUnassigned.order.id,
      ]);

      // Another Driver cannot adjust someone else's assigned Trip.
      final forbiddenAdjust = await harness.httpClient.put(
        harness.uri(tripStopsPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $secondDriverToken',
        },
        body: jsonEncode(
          AdjustAssignedTripStopsRequest(
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '123 Main St',
                cateringOrderIds: <String>[packedAssigned.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(forbiddenAdjust.statusCode, HttpStatus.forbidden);

      // Assigned Driver drops unreadyOrder and adds packedUnassigned.
      final adjustResp = await harness.httpClient.put(
        harness.uri(tripStopsPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          AdjustAssignedTripStopsRequest(
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '123 Main St',
                cateringOrderIds: <String>[packedAssigned.order.id],
              ),
              TripStopInput(
                destinationLabel: 'Beta Tower',
                address: '456 Oak Ave',
                cateringOrderIds: <String>[packedUnassigned.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(adjustResp.statusCode, HttpStatus.ok, reason: adjustResp.body);
      final adjustedTrip = Trip.fromJson(_decodeJson(adjustResp.body));
      expect(adjustedTrip.stops.length, 2);
      expect(
        adjustedTrip.stops
            .expand((s) => s.orders)
            .map((o) => o.cateringOrderId),
        <String>[packedAssigned.order.id, packedUnassigned.order.id],
      );

      // Ready delivery orders is now empty (packedUnassigned is attached,
      // unreadyOrder is still scheduled).
      final readyAfterResp = await harness.httpClient.get(
        harness.uri(tripReadyOrdersPath),
        headers: <String, String>{
          'authorization': 'Bearer $driverToken',
        },
      );
      expect(readyAfterResp.statusCode, HttpStatus.ok);
      expect(
        ReadyDeliveryOrdersResponse.fromJson(_decodeJson(readyAfterResp.body))
            .orders,
        isEmpty,
      );
    });
  });

  group('Driver Loaded Handoff & Delivery Trip Departure', () {
    test(
        'enforces packed departure gate, rejects 0 containers and missing '
        'variance reason, and supports exact-match departure + unsafe lockout',
        () async {
      final unreadyOrder = await _createCateringOrder(
        harness,
        token: managerToken,
        menuItemId: menuItem.id,
        clientName: 'Not Packed Yet',
        deliveryAddress: '10 Wait Rd',
      );
      final packedOrder = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Corp',
        ),
      );

      final assignResp = await harness.httpClient.post(
        harness.uri(tripsPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $managerToken',
        },
        body: jsonEncode(
          CreateAssignedTripRequest(
            vehicleId: vehicle.id,
            driverStaffId: driverStaff.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Wait Stop',
                address: '10 Wait Rd',
                cateringOrderIds: <String>[unreadyOrder.order.id],
              ),
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '123 Main St',
                cateringOrderIds: <String>[packedOrder.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(
        assignResp.statusCode,
        HttpStatus.created,
        reason: assignResp.body,
      );
      final assignedTrip = Trip.fromJson(_decodeJson(assignResp.body));

      // Departure blocked while unreadyOrder is not packed.
      final gateResp = await harness.httpClient.post(
        harness.uri(tripStartPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartAssignedTripRequest(
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: unreadyOrder.order.id,
                actualContainerCount: 1,
              ),
              DriverOrderLoadInput(
                cateringOrderId: packedOrder.order.id,
                actualContainerCount: 4,
              ),
            ],
            startOdometer: 12010,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(gateResp.statusCode, HttpStatus.conflict, reason: gateResp.body);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(gateResp.body)).error.code,
        ApiErrorCodes.orderNotPacked,
      );

      // Driver drops unreadyOrder so only packedOrder remains.
      final dropResp = await harness.httpClient.put(
        harness.uri(tripStopsPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          AdjustAssignedTripStopsRequest(
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme HQ',
                address: '123 Main St',
                cateringOrderIds: <String>[packedOrder.order.id],
              ),
            ],
          ).toJson(),
        ),
      );
      expect(dropResp.statusCode, HttpStatus.ok, reason: dropResp.body);

      // 0 containers rejected.
      final zeroResp = await harness.httpClient.post(
        harness.uri(tripStartPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartAssignedTripRequest(
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: packedOrder.order.id,
                actualContainerCount: 0,
              ),
            ],
            startOdometer: 12010,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(zeroResp.statusCode, HttpStatus.badRequest, reason: zeroResp.body);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(zeroResp.body)).error.code,
        ApiErrorCodes.invalidContainerCount,
      );

      // Mismatch without variance reason rejected.
      final missingReasonResp = await harness.httpClient.post(
        harness.uri(tripStartPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartAssignedTripRequest(
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: packedOrder.order.id,
                actualContainerCount: 3,
              ),
            ],
            startOdometer: 12010,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(
        missingReasonResp.statusCode,
        HttpStatus.badRequest,
        reason: missingReasonResp.body,
      );
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(missingReasonResp.body))
            .error
            .code,
        ApiErrorCodes.varianceReasonRequired,
      );

      // Monotonic odometer check on departure.
      final lowOdoResp = await harness.httpClient.post(
        harness.uri(tripStartPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartAssignedTripRequest(
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: packedOrder.order.id,
                actualContainerCount: 4,
              ),
            ],
            startOdometer: 11999,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(
        lowOdoResp.statusCode,
        HttpStatus.badRequest,
        reason: lowOdoResp.body,
      );
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(lowOdoResp.body)).error.code,
        ApiErrorCodes.invalidOdometer,
      );

      // Exact-match departure succeeds cleanly.
      final startResp = await harness.httpClient.post(
        harness.uri(tripStartPath(assignedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartAssignedTripRequest(
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: packedOrder.order.id,
                actualContainerCount: 4,
              ),
            ],
            startOdometer: 12025,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(startResp.statusCode, HttpStatus.ok, reason: startResp.body);
      final departed = Trip.fromJson(_decodeJson(startResp.body));
      expect(departed.stage, TripStage.enRoute);
      expect(departed.vehicleStatus, VehicleStatus.inTransit);
      expect(departed.startOdometer, 12025);
      expect(departed.lastRecordedOdometer, 12025);
      expect(
        departed.stops.single.orders.single.orderStatus,
        CateringOrderStatus.loaded,
      );

      // Verify handoff recorded and no variances created for exact match.
      final orderResp = await harness.httpClient.get(
        harness.uri(cateringOrderPath(packedOrder.order.id)),
        headers: <String, String>{'authorization': 'Bearer $managerToken'},
      );
      expect(orderResp.statusCode, HttpStatus.ok);
      final detail = CateringOrderDetail.fromJson(_decodeJson(orderResp.body));
      expect(detail.order.status, CateringOrderStatus.loaded);
      expect(detail.handoffs.length, 1);
      expect(detail.handoffs.single.handoffType, HandoffType.driverLoad);
      expect(detail.handoffs.single.tripId, departed.id);
      expect(detail.handoffs.single.expectedContainerCount, 4);
      expect(detail.handoffs.single.actualContainerCount, 4);
      expect(detail.variances, isEmpty);
    });

    test(
        'Driver self-starts a delivery Trip with mismatch Loaded Handoff '
        'creating a linked Variance and broadcasting on orders, packaging, '
        'trips, and alerts', () async {
      final packedOrder = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Gamma Events',
          deliveryAddress: '789 Pine St',
        ),
      );

      // Connect Manager WebSocket across orders, packaging, trips, and alerts.
      final wsUri = harness.wsUri(
        realtimeEventsPath,
        queryParameters: <String, String>{
          realtimeAuthTokenQueryParam: managerToken,
        },
      );
      final socket = await WebSocket.connect(wsUri.toString());
      addTearDown(socket.close);
      final received = <RealtimeEventEnvelope>[];
      final subscribedCompleter = Completer<void>();
      socket
        ..listen((dynamic raw) {
          if (raw is String) {
            final msg = RealtimeServerMessage.fromJson(_decodeJson(raw));
            if (msg is SubscribedMessage && !subscribedCompleter.isCompleted) {
              subscribedCompleter.complete();
            } else if (msg is EventServerMessage) {
              received.add(msg.event);
            }
          }
        })
        ..add(
          jsonEncode(
            const SubscribeTopicsMessage(
              topics: <EventTopic>[
                EventTopic.orders,
                EventTopic.packaging,
                EventTopic.trips,
                EventTopic.alerts,
              ],
            ).toJson(),
          ),
        );
      await subscribedCompleter.future.timeout(const Duration(seconds: 5));

      final selfStartResp = await harness.httpClient.post(
        harness.uri(tripDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartDeliveryTripRequest(
            vehicleId: vehicle.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Gamma Venue',
                address: '789 Pine St',
                cateringOrderIds: <String>[packedOrder.order.id],
              ),
            ],
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: packedOrder.order.id,
                actualContainerCount: 3,
                // Omit varianceType to verify default to shorted when
                // actual < expected.
                varianceReason: 'Only 3 containers on counter',
              ),
            ],
            startOdometer: 12050,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(
        selfStartResp.statusCode,
        HttpStatus.created,
        reason: selfStartResp.body,
      );
      final trip = Trip.fromJson(_decodeJson(selfStartResp.body));
      expect(trip.stage, TripStage.enRoute);
      expect(trip.vehicleStatus, VehicleStatus.inTransit);
      expect(
        trip.stops.single.orders.single.orderStatus,
        CateringOrderStatus.loaded,
      );

      // Verify unified variance created and linked to handoff_id.
      final variancesResp = await harness.httpClient.get(
        harness.uri(cateringOrderVariancesPath(packedOrder.order.id)),
        headers: <String, String>{'authorization': 'Bearer $managerToken'},
      );
      expect(variancesResp.statusCode, HttpStatus.ok);
      final rawVariances =
          _decodeJson(variancesResp.body)['variances']! as List<Object?>;
      final variances = rawVariances
          .map(
            (item) => CateringVariance.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false);
      expect(variances.length, 1);
      expect(variances.single.scope, VarianceScope.handoff);
      expect(variances.single.handoffId, isNotNull);
      expect(variances.single.packItemId, isNull);
      expect(variances.single.varianceType, VarianceType.shorted);
      expect(variances.single.reason, 'Only 3 containers on counter');

      // Allow WebSocket frames to flush.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await socket.close();

      expect(
        received.any(
          (e) =>
              e.topic == EventTopic.orders &&
              e.eventType == RealtimeEventTypes.handoffRecorded,
        ),
        isTrue,
      );
      expect(
        received.any(
          (e) =>
              e.topic == EventTopic.packaging &&
              e.eventType == RealtimeEventTypes.handoffRecorded,
        ),
        isTrue,
      );
      expect(
        received.any(
          (e) =>
              e.topic == EventTopic.trips &&
              e.eventType == RealtimeEventTypes.tripStarted,
        ),
        isTrue,
      );
      expect(
        received.any(
          (e) =>
              e.topic == EventTopic.alerts &&
              e.eventType == RealtimeEventTypes.alertVarianceCreated,
        ),
        isTrue,
      );
    });
  });

  group('Multi-Stop Delivery Progression & Clean Parking', () {
    test(
        'supports 2-stop multi-order delivery with out-of-order stop '
        'execution, monotonic odometer validation, optional GPS/note/photo, '
        'auto-returning, and clean parked completion', () async {
      final stop1OrderA = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Floor 2',
        ),
        totalContainers: 2,
      );
      final stop1OrderB = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Acme Floor 5',
        ),
        totalContainers: 3,
      );
      final stop2Order = await _packOrder(
        harness,
        token: managerToken,
        order: await _createCateringOrder(
          harness,
          token: managerToken,
          menuItemId: menuItem.id,
          clientName: 'Beta Tower',
          deliveryAddress: '456 Oak Ave',
        ),
        totalContainers: 2,
      );

      // Upload a delivery proof PNG to MinIO for Stop 2.
      final pngBytes = <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
        0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
        0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
        0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
        0x44, 0xAE, 0x42, 0x60, 0x82,
      ];
      final uploadResp = await harness.httpClient.post(
        harness.uri(mediaUploadPath),
        headers: <String, String>{
          'authorization': 'Bearer $driverToken',
          'content-type': 'image/png',
          'x-file-name': 'delivery-proof.png',
        },
        body: pngBytes,
      );
      expect(
        uploadResp.statusCode,
        HttpStatus.created,
        reason: uploadResp.body,
      );
      final proofMedia =
          MediaObjectSummary.fromJson(_decodeJson(uploadResp.body));

      // Driver self-starts a 2-stop delivery Trip.
      final startResp = await harness.httpClient.post(
        harness.uri(tripDeliveryPath),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          StartDeliveryTripRequest(
            vehicleId: vehicle.id,
            stops: <TripStopInput>[
              TripStopInput(
                destinationLabel: 'Acme Building',
                address: '123 Main St',
                cateringOrderIds: <String>[
                  stop1OrderA.order.id,
                  stop1OrderB.order.id,
                ],
              ),
              TripStopInput(
                destinationLabel: 'Beta Tower',
                address: '456 Oak Ave',
                cateringOrderIds: <String>[stop2Order.order.id],
              ),
            ],
            orderLoads: <DriverOrderLoadInput>[
              DriverOrderLoadInput(
                cateringOrderId: stop1OrderA.order.id,
                actualContainerCount: 2,
              ),
              DriverOrderLoadInput(
                cateringOrderId: stop1OrderB.order.id,
                actualContainerCount: 3,
              ),
              DriverOrderLoadInput(
                cateringOrderId: stop2Order.order.id,
                actualContainerCount: 2,
              ),
            ],
            startOdometer: 12100,
            conditionCheck: const TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(startResp.statusCode, HttpStatus.created, reason: startResp.body);
      final startedTrip = Trip.fromJson(_decodeJson(startResp.body));
      final stop1 = startedTrip.stops[0];
      final stop2 = startedTrip.stops[1];

      // Execute Stop 2 FIRST (out of order): pending -> en_route.
      final stop2EnRouteResp = await harness.httpClient.patch(
        harness.uri(tripStopPath(startedTrip.id, stop2.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          const UpdateTripStopRequest(stage: TripStopStage.enRoute).toJson(),
        ),
      );
      expect(
        stop2EnRouteResp.statusCode,
        HttpStatus.ok,
        reason: stop2EnRouteResp.body,
      );
      expect(
        Trip.fromJson(_decodeJson(stop2EnRouteResp.body)).stops[1].stage,
        TripStopStage.enRoute,
      );

      // Monotonic odometer check on Stop 2 arrival: 12099 < 12100 rejected.
      final badOdoResp = await harness.httpClient.patch(
        harness.uri(tripStopPath(startedTrip.id, stop2.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          const UpdateTripStopRequest(
            stage: TripStopStage.arrived,
            arrivalOdometer: 12099,
          ).toJson(),
        ),
      );
      expect(badOdoResp.statusCode, HttpStatus.badRequest);
      expect(
        ApiErrorEnvelope.fromJson(_decodeJson(badOdoResp.body)).error.code,
        ApiErrorCodes.invalidOdometer,
      );

      // Arrive at Stop 2 with valid odometer + optional GPS.
      final stop2ArrivedResp = await harness.httpClient.patch(
        harness.uri(tripStopPath(startedTrip.id, stop2.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          const UpdateTripStopRequest(
            stage: TripStopStage.arrived,
            arrivalOdometer: 12118,
            gpsLat: 43.6532,
            gpsLng: -79.3832,
          ).toJson(),
        ),
      );
      expect(
        stop2ArrivedResp.statusCode,
        HttpStatus.ok,
        reason: stop2ArrivedResp.body,
      );
      final afterStop2Arrive =
          Trip.fromJson(_decodeJson(stop2ArrivedResp.body));
      expect(afterStop2Arrive.lastRecordedOdometer, 12118);
      expect(afterStop2Arrive.vehicleCurrentOdometer, 12118);
      expect(afterStop2Arrive.stops[1].stage, TripStopStage.arrived);
      expect(afterStop2Arrive.stops[1].gpsLat, 43.6532);

      // Complete Stop 2 with delivery note and delivery photo.
      final stop2CompleteResp = await harness.httpClient.patch(
        harness.uri(tripStopPath(startedTrip.id, stop2.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          UpdateTripStopRequest(
            stage: TripStopStage.completed,
            deliveryNote: 'Signed by lobby concierge',
            deliveryPhotoMediaId: proofMedia.id,
          ).toJson(),
        ),
      );
      expect(
        stop2CompleteResp.statusCode,
        HttpStatus.ok,
        reason: stop2CompleteResp.body,
      );
      final afterStop2Complete =
          Trip.fromJson(_decodeJson(stop2CompleteResp.body));
      expect(afterStop2Complete.stage, TripStage.enRoute);
      expect(afterStop2Complete.stops[1].stage, TripStopStage.completed);
      expect(
        afterStop2Complete.stops[1].deliveryNote,
        'Signed by lobby concierge',
      );
      expect(afterStop2Complete.stops[1].deliveryPhotoMediaId, proofMedia.id);
      expect(
        afterStop2Complete.stops[1].orders.single.orderStatus,
        CateringOrderStatus.delivered,
      );
      // Stop 1 orders are still loaded.
      expect(
        afterStop2Complete.stops[0].orders.every(
          (o) => o.orderStatus == CateringOrderStatus.loaded,
        ),
        isTrue,
      );

      // Now execute Stop 1 directly: pending -> arrived (without GPS) ->
      // completed (without note/photo). Both orders become delivered and Trip
      // automatically transitions to `returning`.
      final stop1ArrivedResp = await harness.httpClient.patch(
        harness.uri(tripStopPath(startedTrip.id, stop1.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          const UpdateTripStopRequest(
            stage: TripStopStage.arrived,
            arrivalOdometer: 12130,
          ).toJson(),
        ),
      );
      expect(
        stop1ArrivedResp.statusCode,
        HttpStatus.ok,
        reason: stop1ArrivedResp.body,
      );

      final stop1CompleteResp = await harness.httpClient.patch(
        harness.uri(tripStopPath(startedTrip.id, stop1.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          const UpdateTripStopRequest(stage: TripStopStage.completed).toJson(),
        ),
      );
      expect(
        stop1CompleteResp.statusCode,
        HttpStatus.ok,
        reason: stop1CompleteResp.body,
      );
      final returningTrip = Trip.fromJson(_decodeJson(stop1CompleteResp.body));
      expect(returningTrip.stage, TripStage.returning);
      expect(returningTrip.returnedAtUtc, isNotNull);
      expect(
        returningTrip.stops[0].orders.every(
          (o) => o.orderStatus == CateringOrderStatus.delivered,
        ),
        isTrue,
      );

      // Park the Vehicle cleanly at the bistro.
      final parkResp = await harness.httpClient.post(
        harness.uri(tripParkPath(startedTrip.id)),
        headers: <String, String>{
          'content-type': 'application/json',
          'authorization': 'Bearer $driverToken',
        },
        body: jsonEncode(
          const ParkTripRequest(
            endOdometer: 12145,
            conditionCheck: TripConditionCheckInput.passed(),
          ).toJson(),
        ),
      );
      expect(parkResp.statusCode, HttpStatus.ok, reason: parkResp.body);
      final parkedTrip = Trip.fromJson(_decodeJson(parkResp.body));
      expect(parkedTrip.stage, TripStage.parked);
      expect(parkedTrip.vehicleStatus, VehicleStatus.parked);
      expect(parkedTrip.endOdometer, 12145);
      expect(parkedTrip.vehicleCurrentOdometer, 12145);
    });
  });
}
