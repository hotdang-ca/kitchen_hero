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
  required CreateMenuItemRequest request,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(menuItemsPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(request.toJson()),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return MenuItem.fromJson(jsonDecode(response.body) as Map<String, Object?>);
}

Future<CateringOrderDetail> _createOrder(
  ApiTestHarness harness, {
  required String token,
  required CreateCateringOrderRequest request,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(cateringOrdersPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $token',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(request.toJson()),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return CateringOrderDetail.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<({WebSocket socket, Stream<RealtimeServerMessage> messages})>
    _connectAndSubscribe(
  ApiTestHarness harness, {
  required String token,
  required List<EventTopic> topics,
}) async {
  final socket = await WebSocket.connect(
    harness.wsUri(realtimeEventsPath).toString(),
    headers: <String, Object>{
      HttpHeaders.authorizationHeader: 'Bearer $token',
    },
  );
  final broadcast = socket
      .map(
        (raw) => RealtimeServerMessage.fromJson(
          jsonDecode(raw as String) as Map<String, Object?>,
        ),
      )
      .asBroadcastStream();

  final ackFuture = broadcast.firstWhere((msg) => msg is SubscribedMessage);
  socket.add(jsonEncode(SubscribeTopicsMessage(topics: topics).toJson()));
  await ackFuture.timeout(const Duration(seconds: 5));
  return (socket: socket, messages: broadcast);
}

void main() {
  late ApiTestHarness harness;
  late String adminToken;
  late String managerToken;
  late String packagerToken;
  late String cookToken;
  late StaffMemberSummary packagerStaff;
  late StaffMemberSummary cookStaff;
  late StationSession packagingStation;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 18, 15),
    );
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 12, 18, 15));
    await harness.resetState();

    final adminSession = await _loginIndividual(
      harness,
      email: harness.dependencies.config.auth.bootstrapAdminEmail,
      password: harness.dependencies.config.auth.bootstrapAdminPassword,
    );
    adminToken = adminSession.accessToken;

    await _createStaffMember(
      harness,
      adminToken: adminToken,
      displayName: 'Maya Manager',
      email: 'maya@restaurant.local',
      password: 'Password123!',
      pin: '2222',
      roles: const <StaffRole>[StaffRole.manager],
    );
    managerToken = (await _loginIndividual(
      harness,
      email: 'maya@restaurant.local',
      password: 'Password123!',
    ))
        .accessToken;

    packagerStaff = await _createStaffMember(
      harness,
      adminToken: adminToken,
      displayName: 'Sam Packager',
      email: 'sam@restaurant.local',
      password: 'Password123!',
      pin: '3333',
      roles: const <StaffRole>[StaffRole.packager],
    );
    packagerToken = (await _loginIndividual(
      harness,
      email: 'sam@restaurant.local',
      password: 'Password123!',
    ))
        .accessToken;

    cookStaff = await _createStaffMember(
      harness,
      adminToken: adminToken,
      displayName: 'Alex Cook',
      email: 'alex@restaurant.local',
      password: 'Password123!',
      pin: '4444',
      roles: const <StaffRole>[StaffRole.cook],
    );
    cookToken = (await _loginIndividual(
      harness,
      email: 'alex@restaurant.local',
      password: 'Password123!',
    ))
        .accessToken;

    packagingStation = await _provisionAndPairStation(
      harness,
      adminToken: adminToken,
      name: 'Packaging Bench 1',
      defaultView: StationDefaultView.packaging,
    );
  });

  group('Mid-flight Catering Order edit diffing & WebSocket alerts', () {
    test(
        'guest-count bump reopens checked item with +180g delta, preserves '
        'untouched item + attribution, appends audit event, and broadcasts '
        'mid-flight alerts', () async {
      final bannock = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Bannock Taco Bar',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Cutlery Sets',
              zone: PackZone.dry,
              prepHorizon: PackPrepHorizon.advance,
              quantityMode: PackQuantityMode.weightPerUnit,
              weightPerUnit: 18,
              unitLabel: 'g',
            ),
            PackRuleInput(
              componentName: 'Serving Tongs',
              zone: PackZone.dry,
              prepHorizon: PackPrepHorizon.advance,
              quantityMode: PackQuantityMode.fixed,
              quantity: 2,
              unitLabel: 'tongs',
            ),
          ],
        ),
      );

      final created = await _createOrder(
        harness,
        token: managerToken,
        request: CreateCateringOrderRequest(
          clientName: 'Red River College',
          fulfillmentType: FulfillmentType.delivery,
          deliveryAddress: '2055 Notre Dame Ave',
          handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(menuItemId: bannock.id, quantity: 25),
          ],
        ),
      );

      // Simulate Packager having already started prep and packed both items.
      await harness.dependencies.pool.execute(
        Sql.named('''
          UPDATE catering_orders SET status = 'in_prep' WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, created.order.id),
        },
      );
      await harness.dependencies.pool.execute(
        Sql.named('''
          UPDATE pack_items
          SET status = 'packed',
              updated_by_staff_id = @staffId,
              updated_by_station_id = @stationId
          WHERE catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, created.order.id),
          'staffId': TypedValue(Type.uuid, packagerStaff.id),
          'stationId': TypedValue(Type.uuid, packagingStation.station.id),
        },
      );

      final ws = await _connectAndSubscribe(
        harness,
        token: packagingStation.deviceToken,
        topics: const <EventTopic>[
          EventTopic.orders,
          EventTopic.packaging,
          EventTopic.alerts,
        ],
      );
      addTearDown(ws.socket.close);

      final receivedEvents = <RealtimeEventEnvelope>[];
      final eventsReady = Completer<void>();
      final sub = ws.messages.listen((msg) {
        if (msg is EventServerMessage) {
          receivedEvents.add(msg.event);
          if (receivedEvents.length >= 3 && !eventsReady.isCompleted) {
            eventsReady.complete();
          }
        }
      });
      addTearDown(sub.cancel);

      // Manager bumps guest count from 25 -> 35.
      final editRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(created.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Red River College',
            fulfillmentType: FulfillmentType.delivery,
            deliveryAddress: '2055 Notre Dame Ave',
            handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 35),
            ],
          ).toJson(),
        ),
      );
      expect(editRes.statusCode, HttpStatus.ok, reason: editRes.body);
      final updated = CateringOrderDetail.fromJson(
        jsonDecode(editRes.body) as Map<String, Object?>,
      );

      final cutlery = updated.packItems.firstWhere(
        (i) => i.componentName == 'Cutlery Sets',
      );
      expect(cutlery.status, PackItemStatus.needsUpdate);
      expect(cutlery.quantity, 630);
      expect(cutlery.previousQuantity, 450);
      expect(cutlery.deltaQuantity, 180);
      expect(cutlery.formattedDeltaBadge, 'Was 450g → Now 630g (+180g)');

      final tongs = updated.packItems.firstWhere(
        (i) => i.componentName == 'Serving Tongs',
      );
      expect(tongs.status, PackItemStatus.packed);
      expect(tongs.updatedByStaffId, packagerStaff.id);
      expect(tongs.updatedByStationId, packagingStation.station.id);

      // Verify audit event recorded in catering_order_events.
      final auditRows = await harness.dependencies.pool.execute(
        Sql.named('''
          SELECT event_type
          FROM catering_order_events
          WHERE catering_order_id = @orderId
          ORDER BY created_at ASC
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, created.order.id),
        },
      );
      expect(
        auditRows.map((row) => row[0]! as String),
        contains(RealtimeEventTypes.orderMidFlightEdited),
      );

      // Verify WebSocket broadcasts across orders, packaging, and alerts.
      await eventsReady.future.timeout(const Duration(seconds: 5));
      expect(
        receivedEvents.any(
          (e) =>
              e.topic == EventTopic.orders &&
              e.eventType == RealtimeEventTypes.orderMidFlightEdited,
        ),
        isTrue,
      );
      expect(
        receivedEvents.any(
          (e) =>
              e.topic == EventTopic.packaging &&
              e.eventType == RealtimeEventTypes.orderMidFlightEdited,
        ),
        isTrue,
      );
      expect(
        receivedEvents.any(
          (e) =>
              e.topic == EventTopic.alerts &&
              e.eventType == RealtimeEventTypes.alertOrderMidFlightEdited,
        ),
        isTrue,
      );
    });

    test(
        'handles dietary/note diffing, NEW mid-flight additions, removed items '
        'on in_prep vs pruned on scheduled, and preserves ad-hoc items',
        () async {
      final bannock = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Bannock',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Bannock Tray',
              zone: PackZone.hot,
              prepHorizon: PackPrepHorizon.dayOf,
              quantityMode: PackQuantityMode.fixed,
              quantity: 1,
              unitLabel: 'tray',
            ),
          ],
        ),
      );
      final soup = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Wild Rice Soup',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Soup Cambro',
              zone: PackZone.hot,
              prepHorizon: PackPrepHorizon.dayOf,
              quantityMode: PackQuantityMode.fixed,
              quantity: 1,
              unitLabel: 'cambro',
            ),
          ],
        ),
      );
      final salad = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Berry Salad',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Salad Bowl',
              zone: PackZone.cold,
              prepHorizon: PackPrepHorizon.dayOf,
              quantityMode: PackQuantityMode.fixed,
              quantity: 1,
              unitLabel: 'bowl',
            ),
          ],
        ),
      );

      // 1. Scheduled order: removing a line cleanly prunes its Pack Item.
      final scheduledOrder = await _createOrder(
        harness,
        token: managerToken,
        request: CreateCateringOrderRequest(
          clientName: 'Scheduled Client',
          fulfillmentType: FulfillmentType.pickup,
          handoffAtUtc: DateTime.utc(2026, 12, 18, 19),
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(menuItemId: bannock.id, quantity: 10),
            CateringOrderLineInput(menuItemId: soup.id, quantity: 10),
          ],
        ),
      );
      final prunedRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(scheduledOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Scheduled Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 19),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 10),
            ],
          ).toJson(),
        ),
      );
      expect(prunedRes.statusCode, HttpStatus.ok, reason: prunedRes.body);
      final prunedDetail = CateringOrderDetail.fromJson(
        jsonDecode(prunedRes.body) as Map<String, Object?>,
      );
      expect(prunedDetail.packItems, hasLength(1));
      expect(prunedDetail.packItems.single.componentName, 'Bannock Tray');

      // 2. In-prep order: add ad-hoc item, then edit lines (modify dietary on
      // Bannock, remove Soup, add Salad).
      final inPrepOrder = await _createOrder(
        harness,
        token: managerToken,
        request: CreateCateringOrderRequest(
          clientName: 'In Prep Client',
          fulfillmentType: FulfillmentType.pickup,
          handoffAtUtc: DateTime.utc(2026, 12, 18, 19),
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(menuItemId: bannock.id, quantity: 10),
            CateringOrderLineInput(menuItemId: soup.id, quantity: 10),
          ],
        ),
      );

      // Add an ad-hoc item first.
      final adHocRes = await harness.httpClient.post(
        harness.uri(cateringOrderPackItemsPath(inPrepOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const CreateAdHocPackItemRequest(
            componentName: 'Extra Napkins',
            quantity: 2,
            unitLabel: 'packs',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
          ).toJson(),
        ),
      );
      expect(adHocRes.statusCode, HttpStatus.created, reason: adHocRes.body);

      await harness.dependencies.pool.execute(
        Sql.named('''
          UPDATE catering_orders SET status = 'in_prep' WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, inPrepOrder.order.id),
        },
      );

      final editRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(inPrepOrder.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'In Prep Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 19),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(
                menuItemId: bannock.id,
                quantity: 10,
                dietaryTags: const <String>['Gluten-Free'],
                specialInstructions: 'Wrap separately',
              ),
              CateringOrderLineInput(menuItemId: salad.id, quantity: 10),
            ],
          ).toJson(),
        ),
      );
      expect(editRes.statusCode, HttpStatus.ok, reason: editRes.body);
      final diffed = CateringOrderDetail.fromJson(
        jsonDecode(editRes.body) as Map<String, Object?>,
      );

      final bannockItem = diffed.packItems.firstWhere(
        (i) => i.componentName == 'Bannock Tray',
      );
      expect(bannockItem.status, PackItemStatus.needsUpdate);
      expect(bannockItem.dietaryTags, const <String>['Gluten-Free']);
      expect(bannockItem.previousSummary, contains('Dietary'));

      final saladItem = diffed.packItems.firstWhere(
        (i) => i.componentName == 'Salad Bowl',
      );
      expect(saladItem.status, PackItemStatus.pending);
      expect(saladItem.isMidFlightAddition, isTrue);

      final soupItem = diffed.packItems.firstWhere(
        (i) => i.componentName == 'Soup Cambro',
      );
      expect(soupItem.status, PackItemStatus.removed);
      expect(soupItem.removedAcknowledged, isFalse);

      final adHocItem = diffed.packItems.firstWhere(
        (i) => i.componentName == 'Extra Napkins',
      );
      expect(adHocItem.isAdHoc, isTrue);
      expect(adHocItem.status, PackItemStatus.pending);
    });

    test(
        'enforces packed reopen confirmation guard, rejects cancelled orders, '
        'and enforces individual Manager/Admin RBAC on order updates',
        () async {
      final bannock = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Bannock',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Bannock Tray',
              zone: PackZone.hot,
              prepHorizon: PackPrepHorizon.dayOf,
              quantityMode: PackQuantityMode.perUnit,
              quantity: 1,
              unitLabel: 'tray',
            ),
          ],
        ),
      );

      final order = await _createOrder(
        harness,
        token: managerToken,
        request: CreateCateringOrderRequest(
          clientName: 'Packed Client',
          fulfillmentType: FulfillmentType.pickup,
          handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(menuItemId: bannock.id, quantity: 2),
          ],
        ),
      );

      // Station token rejected on PUT /orders/:id.
      final stationRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Packed Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 3),
            ],
          ).toJson(),
        ),
      );
      expect(stationRes.statusCode, HttpStatus.forbidden);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(stationRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.individualSessionRequired,
      );

      // Packager individual session rejected on PUT /orders/:id.
      final packagerRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $packagerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Packed Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 3),
            ],
          ).toJson(),
        ),
      );
      expect(packagerRes.statusCode, HttpStatus.forbidden);

      // Mark order packed.
      await harness.dependencies.pool.execute(
        Sql.named('''
          UPDATE catering_orders SET status = 'packed' WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.order.id),
        },
      );

      // Without confirmReopenPacked -> 409 order_reopen_confirmation_required.
      final blockedRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Packed Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 3),
            ],
          ).toJson(),
        ),
      );
      expect(blockedRes.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(blockedRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.orderReopenConfirmationRequired,
      );

      // With confirmReopenPacked: true -> reopens to in_prep & diffs pack list.
      final reopenRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Packed Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
            confirmReopenPacked: true,
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 3),
            ],
          ).toJson(),
        ),
      );
      expect(reopenRes.statusCode, HttpStatus.ok, reason: reopenRes.body);
      final reopened = CateringOrderDetail.fromJson(
        jsonDecode(reopenRes.body) as Map<String, Object?>,
      );
      expect(reopened.order.status, CateringOrderStatus.inPrep);
      expect(reopened.packItems.single.status, PackItemStatus.needsUpdate);
      expect(reopened.packItems.single.deltaQuantity, 1);

      // Cancel order, then verify edit is rejected with 409 order_not_editable.
      final cancelRes = await harness.httpClient.post(
        harness.uri(cateringOrderCancelPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const CancelCateringOrderRequest(reason: 'Event postponed').toJson(),
        ),
      );
      expect(cancelRes.statusCode, HttpStatus.ok);

      final cancelledEditRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Packed Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 4),
            ],
          ).toJson(),
        ),
      );
      expect(cancelledEditRes.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(cancelledEditRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.orderNotEditable,
      );
    });
  });

  group('Ad-hoc Pack Items & removal acknowledgment', () {
    test(
        'Station + verified Packager PIN can add/remove unstarted ad-hoc Pack '
        'Item and acknowledge removed item with broadcasts, while unattributed '
        'Stations and Cooks are rejected', () async {
      final bannock = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Bannock',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Bannock Tray',
              zone: PackZone.hot,
              prepHorizon: PackPrepHorizon.dayOf,
              quantityMode: PackQuantityMode.fixed,
              quantity: 1,
              unitLabel: 'tray',
            ),
          ],
        ),
      );
      final soup = await _createMenuItem(
        harness,
        adminToken: adminToken,
        request: const CreateMenuItemRequest(
          name: 'Wild Rice Soup',
          packRules: <PackRuleInput>[
            PackRuleInput(
              componentName: 'Soup Cambro',
              zone: PackZone.hot,
              prepHorizon: PackPrepHorizon.dayOf,
              quantityMode: PackQuantityMode.fixed,
              quantity: 1,
              unitLabel: 'cambro',
            ),
          ],
        ),
      );

      final order = await _createOrder(
        harness,
        token: managerToken,
        request: CreateCateringOrderRequest(
          clientName: 'Station Ops Client',
          fulfillmentType: FulfillmentType.pickup,
          handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(menuItemId: bannock.id, quantity: 10),
            CateringOrderLineInput(menuItemId: soup.id, quantity: 10),
          ],
        ),
      );

      // Transition to in_prep and remove Soup so we have a `removed` item.
      await harness.dependencies.pool.execute(
        Sql.named('''
          UPDATE catering_orders SET status = 'in_prep' WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.order.id),
        },
      );
      final diffRes = await harness.httpClient.put(
        harness.uri(cateringOrderPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $managerToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          UpdateCateringOrderRequest(
            clientName: 'Station Ops Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 18, 20),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: bannock.id, quantity: 10),
            ],
          ).toJson(),
        ),
      );
      expect(diffRes.statusCode, HttpStatus.ok);
      final diffed = CateringOrderDetail.fromJson(
        jsonDecode(diffRes.body) as Map<String, Object?>,
      );
      final removedSoup = diffed.packItems.firstWhere(
        (i) => i.componentName == 'Soup Cambro',
      );
      expect(removedSoup.status, PackItemStatus.removed);

      // Unattributed Station rejected on ad-hoc add & removal ack.
      final unattrAddRes = await harness.httpClient.post(
        harness.uri(cateringOrderPackItemsPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const CreateAdHocPackItemRequest(
            componentName: 'Candles',
            quantity: 1,
            unitLabel: 'pack',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
          ).toJson(),
        ),
      );
      expect(unattrAddRes.statusCode, HttpStatus.forbidden);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(unattrAddRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.actingStaffRequired,
      );

      // Cook individual session rejected on ad-hoc add.
      final cookAddRes = await harness.httpClient.post(
        harness.uri(cateringOrderPackItemsPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader: 'Bearer $cookToken',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const CreateAdHocPackItemRequest(
            componentName: 'Candles',
            quantity: 1,
            unitLabel: 'pack',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
          ).toJson(),
        ),
      );
      expect(cookAddRes.statusCode, HttpStatus.forbidden);

      // Verify Station PIN for Packager.
      final packagerActing = await _verifyStationPin(
        harness,
        deviceToken: packagingStation.deviceToken,
        staffMemberId: packagerStaff.id,
        pin: '3333',
      );
      final cookActing = await _verifyStationPin(
        harness,
        deviceToken: packagingStation.deviceToken,
        staffMemberId: cookStaff.id,
        pin: '4444',
      );

      // Station + Cook PIN rejected on removal ack.
      final cookAckRes = await harness.httpClient.post(
        harness.uri(
          cateringOrderPackItemAcknowledgeRemovalPath(
            order.order.id,
            removedSoup.id,
          ),
        ),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          actingStaffTokenHeader: cookActing.actingToken,
        },
      );
      expect(cookAckRes.statusCode, HttpStatus.forbidden);

      // Subscribe to packaging topic for pack_item.added and
      // pack_item.removal_acknowledged.
      final ws = await _connectAndSubscribe(
        harness,
        token: managerToken,
        topics: const <EventTopic>[EventTopic.packaging],
      );
      addTearDown(ws.socket.close);

      final packagingEvents = <RealtimeEventEnvelope>[];
      final addedEventCompleter = Completer<RealtimeEventEnvelope>();
      final ackEventCompleter = Completer<RealtimeEventEnvelope>();
      final sub = ws.messages.listen((msg) {
        if (msg is EventServerMessage) {
          packagingEvents.add(msg.event);
          if (msg.event.eventType == RealtimeEventTypes.packItemAdded &&
              !addedEventCompleter.isCompleted) {
            addedEventCompleter.complete(msg.event);
          }
          if (msg.event.eventType ==
                  RealtimeEventTypes.packItemRemovalAcknowledged &&
              !ackEventCompleter.isCompleted) {
            ackEventCompleter.complete(msg.event);
          }
        }
      });
      addTearDown(sub.cancel);

      // Station + Packager PIN adds an ad-hoc item.
      final addRes = await harness.httpClient.post(
        harness.uri(cateringOrderPackItemsPath(order.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          actingStaffTokenHeader: packagerActing.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const CreateAdHocPackItemRequest(
            componentName: 'Birthday Candles',
            quantity: 1,
            unitLabel: 'box',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            packNotes: 'Include lighter',
          ).toJson(),
        ),
      );
      expect(addRes.statusCode, HttpStatus.created, reason: addRes.body);
      final withAdHoc = CateringOrderDetail.fromJson(
        jsonDecode(addRes.body) as Map<String, Object?>,
      );
      final adHoc = withAdHoc.packItems.firstWhere(
        (i) => i.componentName == 'Birthday Candles',
      );
      expect(adHoc.isAdHoc, isTrue);
      expect(adHoc.status, PackItemStatus.pending);

      final addedEvent = await addedEventCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      expect(addedEvent.payload['componentName'], 'Birthday Candles');

      // Deleting a rule-generated item is rejected with 409 conflict.
      final ruleItem = withAdHoc.packItems.firstWhere(
        (i) => i.componentName == 'Bannock Tray',
      );
      final deleteRuleRes = await harness.httpClient.delete(
        harness.uri(cateringOrderPackItemPath(order.order.id, ruleItem.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          actingStaffTokenHeader: packagerActing.actingToken,
        },
      );
      expect(deleteRuleRes.statusCode, HttpStatus.conflict);

      // Deleting the unstarted ad-hoc item succeeds.
      final deleteAdHocRes = await harness.httpClient.delete(
        harness.uri(cateringOrderPackItemPath(order.order.id, adHoc.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          actingStaffTokenHeader: packagerActing.actingToken,
        },
      );
      expect(deleteAdHocRes.statusCode, HttpStatus.ok);
      final afterDelete = CateringOrderDetail.fromJson(
        jsonDecode(deleteAdHocRes.body) as Map<String, Object?>,
      );
      expect(
        afterDelete.packItems.any((i) => i.id == adHoc.id),
        isFalse,
      );

      // Station + Packager PIN acknowledges the removed Soup item.
      final ackRes = await harness.httpClient.post(
        harness.uri(
          cateringOrderPackItemAcknowledgeRemovalPath(
            order.order.id,
            removedSoup.id,
          ),
        ),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${packagingStation.deviceToken}',
          actingStaffTokenHeader: packagerActing.actingToken,
        },
      );
      expect(ackRes.statusCode, HttpStatus.ok, reason: ackRes.body);
      final afterAck = CateringOrderDetail.fromJson(
        jsonDecode(ackRes.body) as Map<String, Object?>,
      );
      final ackedSoup = afterAck.packItems.firstWhere(
        (i) => i.id == removedSoup.id,
      );
      expect(ackedSoup.removedAcknowledged, isTrue);
      expect(ackedSoup.removedAcknowledgedByStaffId, packagerStaff.id);
      expect(
        ackedSoup.removedAcknowledgedByStationId,
        packagingStation.station.id,
      );
      expect(ackedSoup.removedAcknowledgedAtUtc, isNotNull);

      final ackEvent = await ackEventCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      expect(ackEvent.payload['packItemId'], removedSoup.id);
      expect(ackEvent.payload['acknowledgedByStaffId'], packagerStaff.id);
    });
  });
}
