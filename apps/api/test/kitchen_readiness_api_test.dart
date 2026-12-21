import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

Future<AuthSession> _loginIndividual(
  ApiTestHarness harness, {
  required String email,
  required String password,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(authLoginPath),
    headers: const <String, String>{
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.ok, reason: response.body);
  return AuthSession.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<StaffMemberSummary> _createStaffMember(
  ApiTestHarness harness, {
  required String adminToken,
  required String displayName,
  required String email,
  required String password,
  required List<StaffRole> roles,
  String? pin,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(adminStaffPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      CreateStaffMemberRequest(
        displayName: displayName,
        email: email,
        password: password,
        pin: pin,
        roles: roles,
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return StaffMemberSummary.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<StationSession> _provisionAndPairStation(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
  required StationDefaultView defaultView,
}) async {
  final createRes = await harness.httpClient.post(
    harness.uri(adminStationsPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      CreateStationRequest(name: name, defaultView: defaultView).toJson(),
    ),
  );
  expect(createRes.statusCode, HttpStatus.created, reason: createRes.body);
  final station = StationSummary.fromJson(
    jsonDecode(createRes.body) as Map<String, Object?>,
  );

  final codeRes = await harness.httpClient.post(
    harness.uri(adminStationPairingCodePath(station.id)),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
    },
  );
  expect(codeRes.statusCode, HttpStatus.ok, reason: codeRes.body);
  final pairingCode = StationPairingCode.fromJson(
    jsonDecode(codeRes.body) as Map<String, Object?>,
  );

  final pairRes = await harness.httpClient.post(
    harness.uri(stationPairPath),
    headers: const <String, String>{
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
    ),
  );
  expect(pairRes.statusCode, HttpStatus.ok, reason: pairRes.body);
  return StationSession.fromJson(
    jsonDecode(pairRes.body) as Map<String, Object?>,
  );
}

Future<StationActingSession> _verifyStationPin(
  ApiTestHarness harness, {
  required String deviceToken,
  required String staffMemberId,
  required String pin,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(stationPinVerifyPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $deviceToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      VerifyStationPinRequest(staffMemberId: staffMemberId, pin: pin).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.ok, reason: response.body);
  return StationActingSession.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<MenuItem> _createMenuItem(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(menuItemsPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      CreateMenuItemRequest(
        name: name,
        packRules: const <PackRuleInput>[
          PackRuleInput(
            componentName: 'Hot Tray',
            zone: PackZone.hot,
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
  return MenuItem.fromJson(jsonDecode(response.body) as Map<String, Object?>);
}

Future<CateringOrderDetail> _createOrder(
  ApiTestHarness harness, {
  required String managerToken,
  required String menuItemId,
  String clientName = 'Prairie Health',
  CateringOrderStatus status = CateringOrderStatus.scheduled,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(cateringOrdersPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $managerToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      CreateCateringOrderRequest(
        clientName: clientName,
        fulfillmentType: FulfillmentType.pickup,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17),
        hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
        status: status,
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: menuItemId, quantity: 25),
        ],
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return CateringOrderDetail.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<({WebSocket socket, Stream<RealtimeServerMessage> stream})>
    _connectAndSubscribe(
  ApiTestHarness harness, {
  required String token,
  required List<EventTopic> topics,
}) async {
  final socket = await WebSocket.connect(
    harness.wsUri(
      realtimeEventsPath,
      queryParameters: <String, String>{
        realtimeAuthTokenQueryParam: token,
      },
    ).toString(),
  );
  final stream = socket
      .map(
        (raw) => RealtimeServerMessage.fromJson(
          jsonDecode(raw as String) as Map<String, Object?>,
        ),
      )
      .asBroadcastStream();

  final subscribedFuture = stream.firstWhere((msg) => msg is SubscribedMessage);
  socket.add(jsonEncode(SubscribeTopicsMessage(topics: topics).toJson()));
  await subscribedFuture.timeout(const Duration(seconds: 5));
  return (socket: socket, stream: stream);
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 18, 14),
    );
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 12, 18, 14));
    await harness.resetState();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group('Kitchen readiness API (Seam 1)', () {
    test(
        'Cook on Station+PIN marks Cold Ready, logs Hot Delay ETA, marks Hot '
        'Ready (clearing delay), undoes Cold Ready, transitions scheduled -> '
        'in_prep, records audit events, and broadcasts WebSocket events',
        () async {
      final admin = await _loginIndividual(
        harness,
        email: harness.dependencies.config.auth.bootstrapAdminEmail,
        password: harness.dependencies.config.auth.bootstrapAdminPassword,
      );
      final cook = await _createStaffMember(
        harness,
        adminToken: admin.accessToken,
        displayName: 'Sam Cook',
        email: 'cook@restaurant.test',
        password: 'CookPassword123!',
        pin: '4829',
        roles: const <StaffRole>[StaffRole.cook],
      );
      final kitchenStation = await _provisionAndPairStation(
        harness,
        adminToken: admin.accessToken,
        name: 'Main Kitchen Tablet',
        defaultView: StationDefaultView.kitchen,
      );
      final actingCook = await _verifyStationPin(
        harness,
        deviceToken: kitchenStation.deviceToken,
        staffMemberId: cook.id,
        pin: '4829',
      );
      final menuItem = await _createMenuItem(
        harness,
        adminToken: admin.accessToken,
        name: 'Bannock & Stew Buffet',
      );
      final order = await _createOrder(
        harness,
        managerToken: admin.accessToken,
        menuItemId: menuItem.id,
      );
      expect(order.order.status, CateringOrderStatus.scheduled);

      final ws = await _connectAndSubscribe(
        harness,
        token: admin.accessToken,
        topics: const <EventTopic>[
          EventTopic.orders,
          EventTopic.packaging,
          EventTopic.alerts,
        ],
      );
      addTearDown(ws.socket.close);

      final receivedEvents = <RealtimeEventEnvelope>[];
      final sub = ws.stream.listen((msg) {
        if (msg is EventServerMessage) {
          receivedEvents.add(msg.event);
        }
      });
      addTearDown(sub.cancel);

      // 1. Mark Cold Ready via Station+PIN -> transitions scheduled -> in_prep.
      harness.clock.set(DateTime.utc(2026, 12, 18, 14, 1));
      final coldReadyRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${kitchenStation.deviceToken}',
          actingStaffTokenHeader: actingCook.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.markReady,
          ).toJson(),
        ),
      );
      expect(coldReadyRes.statusCode, HttpStatus.ok, reason: coldReadyRes.body);
      final afterColdReady = CateringOrderDetail.fromJson(
        jsonDecode(coldReadyRes.body) as Map<String, Object?>,
      );
      expect(afterColdReady.order.status, CateringOrderStatus.inPrep);
      expect(
        afterColdReady.order.coldReadyAtUtc,
        DateTime.utc(2026, 12, 18, 14, 1),
      );
      expect(afterColdReady.order.coldReadyByStaffId, cook.id);
      expect(
        afterColdReady.order.coldReadyByStationId,
        kitchenStation.station.id,
      );
      expect(afterColdReady.order.isColdReady, isTrue);
      expect(afterColdReady.order.isHotReady, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        receivedEvents.where(
          (e) =>
              e.eventType == RealtimeEventTypes.orderKitchenReadinessUpdated &&
              e.topic == EventTopic.orders,
        ),
        hasLength(1),
      );
      expect(
        receivedEvents.where(
          (e) =>
              e.eventType == RealtimeEventTypes.orderKitchenReadinessUpdated &&
              e.topic == EventTopic.packaging,
        ),
        hasLength(1),
      );
      expect(
        receivedEvents.where(
          (e) => e.eventType == RealtimeEventTypes.alertKitchenDelayEta,
        ),
        isEmpty,
      );
      receivedEvents.clear();

      // 2. Log Hot Delay ETA (+15m) with reason -> updates ETA + reason
      //    and broadcasts on orders, packaging, AND alerts.
      harness.clock.set(DateTime.utc(2026, 12, 18, 14, 2));
      final delayedHotEta = DateTime.utc(2026, 12, 18, 17, 45);
      final delayHotRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${kitchenStation.deviceToken}',
          actingStaffTokenHeader: actingCook.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.hot,
            action: KitchenReadinessAction.delayEta,
            etaAtUtc: delayedHotEta,
            delayReason: 'Oven recovery after large batch',
          ).toJson(),
        ),
      );
      expect(delayHotRes.statusCode, HttpStatus.ok, reason: delayHotRes.body);
      final afterHotDelay = CateringOrderDetail.fromJson(
        jsonDecode(delayHotRes.body) as Map<String, Object?>,
      );
      expect(afterHotDelay.order.hotEtaAtUtc, delayedHotEta);
      expect(
        afterHotDelay.order.hotDelayReason,
        'Oven recovery after large batch',
      );
      expect(afterHotDelay.order.isHotReady, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        receivedEvents.where(
          (e) =>
              e.eventType == RealtimeEventTypes.orderKitchenReadinessUpdated &&
              e.topic == EventTopic.orders,
        ),
        hasLength(1),
      );
      expect(
        receivedEvents.where(
          (e) =>
              e.eventType == RealtimeEventTypes.orderKitchenReadinessUpdated &&
              e.topic == EventTopic.packaging,
        ),
        hasLength(1),
      );
      expect(
        receivedEvents.where(
          (e) =>
              e.eventType == RealtimeEventTypes.alertKitchenDelayEta &&
              e.topic == EventTopic.alerts,
        ),
        hasLength(1),
      );
      receivedEvents.clear();

      // 3. Mark Hot Ready -> sets hotReadyAtUtc and clears active delay ETA.
      harness.clock.set(DateTime.utc(2026, 12, 18, 14, 3));
      final hotReadyRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${kitchenStation.deviceToken}',
          actingStaffTokenHeader: actingCook.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.hot,
            action: KitchenReadinessAction.markReady,
          ).toJson(),
        ),
      );
      expect(hotReadyRes.statusCode, HttpStatus.ok, reason: hotReadyRes.body);
      final afterHotReady = CateringOrderDetail.fromJson(
        jsonDecode(hotReadyRes.body) as Map<String, Object?>,
      );
      expect(
        afterHotReady.order.hotReadyAtUtc,
        DateTime.utc(2026, 12, 18, 14, 3),
      );
      expect(afterHotReady.order.hotReadyByStaffId, cook.id);
      expect(
        afterHotReady.order.hotReadyByStationId,
        kitchenStation.station.id,
      );
      expect(afterHotReady.order.hotEtaAtUtc, isNull);
      expect(afterHotReady.order.hotDelayReason, isNull);

      // 4. Undo Cold Ready -> returns Cold to pending.
      harness.clock.set(DateTime.utc(2026, 12, 18, 14, 4));
      final undoColdRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${kitchenStation.deviceToken}',
          actingStaffTokenHeader: actingCook.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.undoReady,
          ).toJson(),
        ),
      );
      expect(undoColdRes.statusCode, HttpStatus.ok, reason: undoColdRes.body);
      final afterUndoCold = CateringOrderDetail.fromJson(
        jsonDecode(undoColdRes.body) as Map<String, Object?>,
      );
      expect(afterUndoCold.order.isColdReady, isFalse);
      expect(afterUndoCold.order.coldReadyAtUtc, isNull);
      expect(afterUndoCold.order.coldReadyByStaffId, isNull);
      expect(afterUndoCold.order.coldReadyByStationId, isNull);
      expect(afterUndoCold.order.isHotReady, isTrue);

      // 5. Verify append-only catering_order_events recorded all 4 actions.
      final events = await harness.dependencies.pool.execute(
        Sql.named('''
          SELECT event_type, actor_staff_member_id, station_id
          FROM catering_order_events
          WHERE catering_order_id = @orderId
            AND event_type = @eventType
          ORDER BY created_at ASC
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.order.id),
          'eventType': RealtimeEventTypes.orderKitchenReadinessUpdated,
        },
      );
      expect(events, hasLength(4));
      for (final row in events) {
        expect(row[1], cook.id);
        expect(row[2], kitchenStation.station.id);
      }
    });

    test(
        'enforces RBAC, rejects unattributed Station tokens, validates '
        'delay_eta payload, and rejects draft/cancelled orders', () async {
      final admin = await _loginIndividual(
        harness,
        email: harness.dependencies.config.auth.bootstrapAdminEmail,
        password: harness.dependencies.config.auth.bootstrapAdminPassword,
      );
      await _createStaffMember(
        harness,
        adminToken: admin.accessToken,
        displayName: 'Pat Packager',
        email: 'packager@restaurant.test',
        password: 'PackPassword123!',
        pin: '1234',
        roles: const <StaffRole>[StaffRole.packager],
      );
      await _createStaffMember(
        harness,
        adminToken: admin.accessToken,
        displayName: 'Dan Driver',
        email: 'driver@restaurant.test',
        password: 'DriverPassword123!',
        pin: '5678',
        roles: const <StaffRole>[StaffRole.driver],
      );
      final packagerSession = await _loginIndividual(
        harness,
        email: 'packager@restaurant.test',
        password: 'PackPassword123!',
      );
      final driverSession = await _loginIndividual(
        harness,
        email: 'driver@restaurant.test',
        password: 'DriverPassword123!',
      );
      final kitchenStation = await _provisionAndPairStation(
        harness,
        adminToken: admin.accessToken,
        name: 'Main Kitchen Tablet',
        defaultView: StationDefaultView.kitchen,
      );
      final menuItem = await _createMenuItem(
        harness,
        adminToken: admin.accessToken,
        name: 'Wild Rice Salad',
      );
      final scheduledOrder = await _createOrder(
        harness,
        managerToken: admin.accessToken,
        menuItemId: menuItem.id,
      );
      final draftOrder = await _createOrder(
        harness,
        managerToken: admin.accessToken,
        menuItemId: menuItem.id,
        clientName: 'Draft Client',
        status: CateringOrderStatus.draft,
      );

      // Unattributed Station token rejected -> 403 acting_staff_required.
      final unattributedRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(scheduledOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${kitchenStation.deviceToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.markReady,
          ).toJson(),
        ),
      );
      expect(unattributedRes.statusCode, HttpStatus.forbidden);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(unattributedRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.actingStaffRequired,
      );

      // Packager-only rejected -> 403 forbidden.
      final packagerRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(scheduledOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagerSession.accessToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.markReady,
          ).toJson(),
        ),
      );
      expect(packagerRes.statusCode, HttpStatus.forbidden);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(packagerRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.forbidden,
      );

      // Driver-only rejected -> 403 forbidden.
      final driverRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(scheduledOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${driverSession.accessToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.hot,
            action: KitchenReadinessAction.markReady,
          ).toJson(),
        ),
      );
      expect(driverRes.statusCode, HttpStatus.forbidden);

      // delay_eta without etaAtUtc rejected -> 400 validation_error.
      final missingEtaRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(scheduledOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.hot,
            action: KitchenReadinessAction.delayEta,
          ).toJson(),
        ),
      );
      expect(missingEtaRes.statusCode, HttpStatus.badRequest);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(missingEtaRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.validationError,
      );

      // Draft order rejected -> 409 order_not_editable.
      final draftRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(draftOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.markReady,
          ).toJson(),
        ),
      );
      expect(draftRes.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(draftRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.orderNotEditable,
      );
    });

    test(
        'individual Cook session logs Delay ETA transitioning scheduled -> '
        'in_prep with null stationId, and undo_ready on scheduled stays '
        'scheduled', () async {
      final admin = await _loginIndividual(
        harness,
        email: harness.dependencies.config.auth.bootstrapAdminEmail,
        password: harness.dependencies.config.auth.bootstrapAdminPassword,
      );
      final cook = await _createStaffMember(
        harness,
        adminToken: admin.accessToken,
        displayName: 'Sam Cook',
        email: 'cook2@restaurant.test',
        password: 'CookPassword123!',
        pin: '4829',
        roles: const <StaffRole>[StaffRole.cook],
      );
      final cookSession = await _loginIndividual(
        harness,
        email: 'cook2@restaurant.test',
        password: 'CookPassword123!',
      );
      final menuItem = await _createMenuItem(
        harness,
        adminToken: admin.accessToken,
        name: 'Cedar Salmon Platter',
      );
      final order = await _createOrder(
        harness,
        managerToken: admin.accessToken,
        menuItemId: menuItem.id,
      );

      // No-op undo_ready on scheduled order keeps status scheduled.
      final undoRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer ${cookSession.accessToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.undoReady,
          ).toJson(),
        ),
      );
      expect(undoRes.statusCode, HttpStatus.ok, reason: undoRes.body);
      expect(
        CateringOrderDetail.fromJson(
          jsonDecode(undoRes.body) as Map<String, Object?>,
        ).order.status,
        CateringOrderStatus.scheduled,
      );

      // Individual Cook logging Delay ETA transitions scheduled -> in_prep.
      final delayEta = DateTime.utc(2026, 12, 18, 17, 20);
      final delayRes = await harness.httpClient.post(
        harness.uri(cateringOrderKitchenReadinessPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer ${cookSession.accessToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateKitchenReadinessRequest(
            zone: KitchenReadinessZone.cold,
            action: KitchenReadinessAction.delayEta,
            etaAtUtc: delayEta,
            delayReason: 'Waiting on garnish delivery',
          ).toJson(),
        ),
      );
      expect(delayRes.statusCode, HttpStatus.ok, reason: delayRes.body);
      final afterDelay = CateringOrderDetail.fromJson(
        jsonDecode(delayRes.body) as Map<String, Object?>,
      );
      expect(afterDelay.order.status, CateringOrderStatus.inPrep);
      expect(afterDelay.order.coldEtaAtUtc, delayEta);
      expect(afterDelay.order.coldDelayReason, 'Waiting on garnish delivery');

      final events = await harness.dependencies.pool.execute(
        Sql.named('''
          SELECT actor_staff_member_id, station_id
          FROM catering_order_events
          WHERE catering_order_id = @orderId
            AND event_type = @eventType
          ORDER BY created_at DESC
          LIMIT 1
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.order.id),
          'eventType': RealtimeEventTypes.orderKitchenReadinessUpdated,
        },
      );
      expect(events.single[0], cook.id);
      expect(events.single[1], isNull);
    });
  });
}
