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
      VerifyStationPinRequest(
        staffMemberId: staffMemberId,
        pin: pin,
      ).toJson(),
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
            componentName: 'Bannock Platter',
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
  return MenuItem.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<CateringOrderDetail> _createAndPackOrder(
  ApiTestHarness harness, {
  required String adminToken,
  required String menuItemId,
  required FulfillmentType fulfillmentType,
  String clientName = 'Prairie Clinic',
  int containerCount = 3,
}) async {
  final createRes = await harness.httpClient.post(
    harness.uri(cateringOrdersPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      CreateCateringOrderRequest(
        clientName: clientName,
        fulfillmentType: fulfillmentType,
        deliveryAddress:
            fulfillmentType == FulfillmentType.delivery ? '100 Main St' : null,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: menuItemId, quantity: 10),
        ],
      ).toJson(),
    ),
  );
  expect(createRes.statusCode, HttpStatus.created, reason: createRes.body);
  final created = CateringOrderDetail.fromJson(
    jsonDecode(createRes.body) as Map<String, Object?>,
  );

  for (final item in created.packItems) {
    final resolveRes = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(created.order.id, item.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer $adminToken',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(status: PackItemStatus.packed).toJson(),
      ),
    );
    expect(resolveRes.statusCode, HttpStatus.ok, reason: resolveRes.body);
  }

  final packRes = await harness.httpClient.post(
    harness.uri(cateringOrderPackPath(created.order.id)),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $adminToken',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      MarkOrderPackedRequest(containerCount: containerCount).toJson(),
    ),
  );
  expect(packRes.statusCode, HttpStatus.ok, reason: packRes.body);
  return CateringOrderDetail.fromJson(
    jsonDecode(packRes.body) as Map<String, Object?>,
  );
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 18, 16),
    );
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    await harness.resetState();
    harness.clock.set(DateTime.utc(2026, 12, 18, 16));
  });

  group('Client Picked Up Handoff API', () {
    test(
      'enforces Station+PIN attribution, role checks, fulfillment type, '
      'packed status, records Handoff, and broadcasts handoff.recorded',
      () async {
        final adminSession = await _loginIndividual(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        final packager = await _createStaffMember(
          harness,
          adminToken: adminSession.accessToken,
          displayName: 'Jordan Packager',
          email: 'jordan@bistro.local',
          password: 'Password123!',
          pin: '2468',
          roles: const <StaffRole>[StaffRole.packager],
        );
        await _createStaffMember(
          harness,
          adminToken: adminSession.accessToken,
          displayName: 'Casey Cook',
          email: 'casey@bistro.local',
          password: 'Password123!',
          pin: '1357',
          roles: const <StaffRole>[StaffRole.cook],
        );
        final cookSession = await _loginIndividual(
          harness,
          email: 'casey@bistro.local',
          password: 'Password123!',
        );
        final stationSession = await _provisionAndPairStation(
          harness,
          adminToken: adminSession.accessToken,
          name: 'Packaging Counter',
          defaultView: StationDefaultView.packaging,
        );
        final actingSession = await _verifyStationPin(
          harness,
          deviceToken: stationSession.deviceToken,
          staffMemberId: packager.id,
          pin: '2468',
        );

        final menuItem = await _createMenuItem(
          harness,
          adminToken: adminSession.accessToken,
          name: 'Bannock Box',
        );

        // Unpacked pickup order should be rejected (409).
        final unpackedRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${adminSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Not Packed Yet',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 19),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 5),
              ],
            ).toJson(),
          ),
        );
        expect(unpackedRes.statusCode, HttpStatus.created);
        final unpackedOrder = CateringOrderDetail.fromJson(
          jsonDecode(unpackedRes.body) as Map<String, Object?>,
        );

        final rejectUnpacked = await harness.httpClient.post(
          harness.uri(cateringOrderClientPickupPath(unpackedOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${adminSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(const RecordClientPickupRequest().toJson()),
        );
        expect(rejectUnpacked.statusCode, HttpStatus.conflict);

        // Packed delivery order should be rejected (409).
        final deliveryOrder = await _createAndPackOrder(
          harness,
          adminToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          fulfillmentType: FulfillmentType.delivery,
          clientName: 'Delivery Client',
        );
        final rejectDelivery = await harness.httpClient.post(
          harness.uri(cateringOrderClientPickupPath(deliveryOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${adminSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(const RecordClientPickupRequest().toJson()),
        );
        expect(rejectDelivery.statusCode, HttpStatus.conflict);

        // Packed pickup order.
        final pickupOrder = await _createAndPackOrder(
          harness,
          adminToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          fulfillmentType: FulfillmentType.pickup,
          containerCount: 4,
        );

        // Unattributed Station rejected with 403 acting_staff_required.
        final unattributedRes = await harness.httpClient.post(
          harness.uri(cateringOrderClientPickupPath(pickupOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${stationSession.deviceToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(const RecordClientPickupRequest().toJson()),
        );
        expect(unattributedRes.statusCode, HttpStatus.forbidden);
        final unattributedErr = ApiErrorEnvelope.fromJson(
          jsonDecode(unattributedRes.body) as Map<String, Object?>,
        );
        expect(unattributedErr.error.code, ApiErrorCodes.actingStaffRequired);

        // Cook role rejected with 403 forbidden.
        final cookRejectRes = await harness.httpClient.post(
          harness.uri(cateringOrderClientPickupPath(pickupOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${cookSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(const RecordClientPickupRequest().toJson()),
        );
        expect(cookRejectRes.statusCode, HttpStatus.forbidden);

        // Subscribe to WebSocket orders + packaging topics.
        final ws = await WebSocket.connect(
          harness.wsUri(
            realtimeEventsPath,
            queryParameters: <String, String>{
              realtimeAuthTokenQueryParam: adminSession.accessToken,
            },
          ).toString(),
        );
        final receivedEvents = <RealtimeEventEnvelope>[];
        final eventCompleter = Completer<void>();
        final wsSub = ws.listen((raw) {
          final msg = RealtimeServerMessage.fromJson(
            jsonDecode(raw as String) as Map<String, Object?>,
          );
          if (msg is EventServerMessage &&
              msg.event.eventType == RealtimeEventTypes.handoffRecorded) {
            receivedEvents.add(msg.event);
            if (receivedEvents.length >= 2 && !eventCompleter.isCompleted) {
              eventCompleter.complete();
            }
          }
        });
        addTearDown(() async {
          await wsSub.cancel();
          await ws.close();
        });
        ws.add(
          jsonEncode(
            const SubscribeTopicsMessage(
              topics: <EventTopic>[EventTopic.orders, EventTopic.packaging],
            ).toJson(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Attributed Station + PIN Packager confirms Client Picked Up.
        harness.clock.advance(const Duration(seconds: 30));
        final expectedOccurredAt = harness.clock.nowUtc();
        final pickupRes = await harness.httpClient.post(
          harness.uri(cateringOrderClientPickupPath(pickupOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${stationSession.deviceToken}',
            actingStaffTokenHeader: actingSession.actingToken,
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const RecordClientPickupRequest(
              recipientName: 'Alex Rivera',
              note: 'Collected at side counter',
            ).toJson(),
          ),
        );
        expect(pickupRes.statusCode, HttpStatus.ok, reason: pickupRes.body);
        final pickedUpDetail = CateringOrderDetail.fromJson(
          jsonDecode(pickupRes.body) as Map<String, Object?>,
        );

        expect(pickedUpDetail.order.status, CateringOrderStatus.pickedUp);
        expect(pickedUpDetail.handoffs, hasLength(1));
        final handoff = pickedUpDetail.handoffs.single;
        expect(handoff.cateringOrderId, pickupOrder.order.id);
        expect(handoff.tripId, isNull);
        expect(handoff.handoffType, HandoffType.clientPickup);
        expect(handoff.expectedContainerCount, 4);
        expect(handoff.actualContainerCount, 4);
        expect(handoff.recipientName, 'Alex Rivera');
        expect(handoff.note, 'Collected at side counter');
        expect(handoff.staffMemberId, packager.id);
        expect(handoff.staffMemberName, 'Jordan Packager');
        expect(handoff.stationId, stationSession.station.id);
        expect(handoff.occurredAtUtc, expectedOccurredAt);

        await eventCompleter.future.timeout(const Duration(seconds: 3));
        expect(
          receivedEvents.map((e) => e.topic).toSet(),
          const <EventTopic>{EventTopic.orders, EventTopic.packaging},
        );

        // Audit event persisted in catering_order_events.
        final eventRows = await harness.dependencies.pool.execute(
          Sql.named('''
            SELECT event_type, station_id
            FROM catering_order_events
            WHERE catering_order_id = @orderId
              AND event_type = @eventType
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, pickupOrder.order.id),
            'eventType': RealtimeEventTypes.handoffRecorded,
          },
        );
        expect(eventRows, hasLength(1));
        expect(eventRows.single[1], stationSession.station.id);

        // Manager individual login can also record Client Picked Up.
        final manager = await _createStaffMember(
          harness,
          adminToken: adminSession.accessToken,
          displayName: 'Morgan Manager',
          email: 'morgan@bistro.local',
          password: 'Password123!',
          roles: const <StaffRole>[StaffRole.manager],
        );
        final managerSession = await _loginIndividual(
          harness,
          email: 'morgan@bistro.local',
          password: 'Password123!',
        );
        final managerPickupOrder = await _createAndPackOrder(
          harness,
          adminToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          fulfillmentType: FulfillmentType.pickup,
          clientName: 'Manager Pickup Client',
          containerCount: 2,
        );
        final managerPickupRes = await harness.httpClient.post(
          harness.uri(
            cateringOrderClientPickupPath(managerPickupOrder.order.id),
          ),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${managerSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const RecordClientPickupRequest(recipientName: 'Taylor').toJson(),
          ),
        );
        expect(
          managerPickupRes.statusCode,
          HttpStatus.ok,
          reason: managerPickupRes.body,
        );
        final managerPickedUp = CateringOrderDetail.fromJson(
          jsonDecode(managerPickupRes.body) as Map<String, Object?>,
        );
        expect(managerPickedUp.order.status, CateringOrderStatus.pickedUp);
        expect(managerPickedUp.handoffs.single.staffMemberId, manager.id);
        expect(managerPickedUp.handoffs.single.stationId, isNull);
      },
    );
  });

  group('Unified Variances XOR constraint & Manager resolution', () {
    test(
      'enforces pack_item_id XOR handoff_id in PostgreSQL and resolves '
      'handoff-scoped variances via API',
      () async {
        final adminSession = await _loginIndividual(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        final menuItem = await _createMenuItem(
          harness,
          adminToken: adminSession.accessToken,
          name: 'Soup & Bannock',
        );
        final pickupOrder = await _createAndPackOrder(
          harness,
          adminToken: adminSession.accessToken,
          menuItemId: menuItem.id,
          fulfillmentType: FulfillmentType.pickup,
          containerCount: 4,
        );

        final pickupRes = await harness.httpClient.post(
          harness.uri(cateringOrderClientPickupPath(pickupOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${adminSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(const RecordClientPickupRequest().toJson()),
        );
        expect(pickupRes.statusCode, HttpStatus.ok);
        final pickedUp = CateringOrderDetail.fromJson(
          jsonDecode(pickupRes.body) as Map<String, Object?>,
        );
        final handoffId = pickedUp.handoffs.single.id;
        final packItemId = pickedUp.packItems.single.id;

        // Both NULL must fail CHECK constraint.
        await expectLater(
          () => harness.dependencies.pool.execute(
            Sql.named('''
              INSERT INTO variances (
                catering_order_id, variance_type, reason
              )
              VALUES (@orderId, 'shorted', 'Missing both FKs')
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, pickupOrder.order.id),
            },
          ),
          throwsA(isA<ServerException>()),
        );

        // Both non-NULL must fail CHECK constraint.
        await expectLater(
          () => harness.dependencies.pool.execute(
            Sql.named('''
              INSERT INTO variances (
                catering_order_id, pack_item_id, handoff_id,
                variance_type, reason
              )
              VALUES (
                @orderId, @packItemId, @handoffId,
                'shorted', 'Both FKs set'
              )
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, pickupOrder.order.id),
              'packItemId': TypedValue(Type.uuid, packItemId),
              'handoffId': TypedValue(Type.uuid, handoffId),
            },
          ),
          throwsA(isA<ServerException>()),
        );

        // Handoff-only variance succeeds and is returned + resolvable via API.
        final insertedVariance = await harness.dependencies.pool.execute(
          Sql.named('''
            INSERT INTO variances (
              catering_order_id, handoff_id, variance_type, reason,
              staff_member_id, status
            )
            VALUES (
              @orderId, @handoffId, 'shorted',
              'Only 3 of 4 containers loaded',
              @staffId, 'open'
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, pickupOrder.order.id),
            'handoffId': TypedValue(Type.uuid, handoffId),
            'staffId': TypedValue(Type.uuid, adminSession.staffMember.id),
          },
        );
        final varianceId = insertedVariance.single[0]! as String;

        final listRes = await harness.httpClient.get(
          harness.uri(cateringOrderVariancesPath(pickupOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${adminSession.accessToken}',
          },
        );
        expect(listRes.statusCode, HttpStatus.ok, reason: listRes.body);
        final listed = (jsonDecode(listRes.body)
            as Map<String, Object?>)['variances']! as List<Object?>;
        expect(listed, hasLength(1));
        final parsedVariance = CateringVariance.fromJson(
          Map<String, Object?>.from(listed.single! as Map<Object?, Object?>),
        );
        expect(parsedVariance.scope, VarianceScope.handoff);
        expect(parsedVariance.packItemId, isNull);
        expect(parsedVariance.handoffId, handoffId);

        final resolveRes = await harness.httpClient.patch(
          harness.uri(
            cateringOrderVariancePath(pickupOrder.order.id, varianceId),
          ),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${adminSession.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const UpdateVarianceRequest(
              status: VarianceStatus.resolved,
              resolutionNote: '4th container sent on follow-up courier',
            ).toJson(),
          ),
        );
        expect(resolveRes.statusCode, HttpStatus.ok, reason: resolveRes.body);
        final resolved = CateringVariance.fromJson(
          jsonDecode(resolveRes.body) as Map<String, Object?>,
        );
        expect(resolved.status, VarianceStatus.resolved);
        expect(resolved.scope, VarianceScope.handoff);
        expect(
          resolved.resolutionNote,
          '4th container sent on follow-up courier',
        );
      },
    );
  });

  group('Post-Handoff Catering Order Lock', () {
    test(
      'rejects PUT edit and POST cancel with 409 Conflict for picked_up, '
      'loaded, and delivered orders',
      () async {
        final adminSession = await _loginIndividual(
          harness,
          email: harness.dependencies.config.auth.bootstrapAdminEmail,
          password: harness.dependencies.config.auth.bootstrapAdminPassword,
        );
        final menuItem = await _createMenuItem(
          harness,
          adminToken: adminSession.accessToken,
          name: 'Wild Rice Salad',
        );

        for (final lockedStatus in const <CateringOrderStatus>[
          CateringOrderStatus.pickedUp,
          CateringOrderStatus.loaded,
          CateringOrderStatus.delivered,
        ]) {
          final order = await _createAndPackOrder(
            harness,
            adminToken: adminSession.accessToken,
            menuItemId: menuItem.id,
            fulfillmentType: lockedStatus == CateringOrderStatus.pickedUp
                ? FulfillmentType.pickup
                : FulfillmentType.delivery,
            clientName: 'Locked ${lockedStatus.wireValue}',
          );

          if (lockedStatus == CateringOrderStatus.pickedUp) {
            final pickupRes = await harness.httpClient.post(
              harness.uri(cateringOrderClientPickupPath(order.order.id)),
              headers: <String, String>{
                HttpHeaders.authorizationHeader:
                    'Bearer ${adminSession.accessToken}',
                HttpHeaders.contentTypeHeader: 'application/json',
              },
              body: jsonEncode(const RecordClientPickupRequest().toJson()),
            );
            expect(pickupRes.statusCode, HttpStatus.ok);
          } else {
            await harness.dependencies.pool.execute(
              Sql.named('''
                UPDATE catering_orders
                SET status = @status
                WHERE id = @orderId
              '''),
              parameters: <String, Object?>{
                'status': lockedStatus.wireValue,
                'orderId': TypedValue(Type.uuid, order.order.id),
              },
            );
          }

          final editRes = await harness.httpClient.put(
            harness.uri(cateringOrderPath(order.order.id)),
            headers: <String, String>{
              HttpHeaders.authorizationHeader:
                  'Bearer ${adminSession.accessToken}',
              HttpHeaders.contentTypeHeader: 'application/json',
            },
            body: jsonEncode(
              UpdateCateringOrderRequest(
                clientName: 'Attempted Edit',
                fulfillmentType: order.order.fulfillmentType,
                deliveryAddress: order.order.deliveryAddress,
                handoffAtUtc: order.order.handoffAtUtc,
                confirmReopenPacked: true,
                lines: <CateringOrderLineInput>[
                  CateringOrderLineInput(
                    menuItemId: menuItem.id,
                    quantity: 20,
                  ),
                ],
              ).toJson(),
            ),
          );
          expect(
            editRes.statusCode,
            HttpStatus.conflict,
            reason: 'Edit should 409 for ${lockedStatus.wireValue}',
          );
          final editErr = ApiErrorEnvelope.fromJson(
            jsonDecode(editRes.body) as Map<String, Object?>,
          );
          expect(editErr.error.code, ApiErrorCodes.orderNotEditable);

          final cancelRes = await harness.httpClient.post(
            harness.uri(cateringOrderCancelPath(order.order.id)),
            headers: <String, String>{
              HttpHeaders.authorizationHeader:
                  'Bearer ${adminSession.accessToken}',
              HttpHeaders.contentTypeHeader: 'application/json',
            },
            body: jsonEncode(
              const CancelCateringOrderRequest(reason: 'Too late').toJson(),
            ),
          );
          expect(
            cancelRes.statusCode,
            HttpStatus.conflict,
            reason: 'Cancel should 409 for ${lockedStatus.wireValue}',
          );
          final cancelErr = ApiErrorEnvelope.fromJson(
            jsonDecode(cancelRes.body) as Map<String, Object?>,
          );
          expect(cancelErr.error.code, ApiErrorCodes.orderNotEditable);
        }
      },
    );
  });
}
