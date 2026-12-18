import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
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

Future<MenuItem> _createBuffetMenuItem(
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
            componentName: 'Cutlery Set',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.weightPerUnit,
            weightPerUnit: 18,
            unitLabel: 'g',
            labelTemplate: 'Dry Utensils Box',
          ),
          PackRuleInput(
            componentName: 'Serving Tongs',
            zone: PackZone.dry,
            prepHorizon: PackPrepHorizon.advance,
            quantityMode: PackQuantityMode.ratio,
            quantity: 1,
            ratioDivisor: 15,
            unitLabel: 'tongs',
          ),
          PackRuleInput(
            componentName: 'Bison Stew Tray',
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

Future<CateringOrderDetail> _createScheduledOrder(
  ApiTestHarness harness, {
  required String token,
  required String menuItemId,
  required int quantity,
  DateTime? handoffAtUtc,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(cateringOrdersPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $token',
      HttpHeaders.contentTypeHeader: 'application/json',
    },
    body: jsonEncode(
      CreateCateringOrderRequest(
        clientName: 'Red River Health',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '100 Main St',
        handoffAtUtc: handoffAtUtc ?? DateTime.utc(2026, 12, 18, 18),
        dietaryTags: const <String>['Nut-Free'],
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(
            menuItemId: menuItemId,
            quantity: quantity,
          ),
        ],
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return CateringOrderDetail.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<({WebSocket socket, List<RealtimeEventEnvelope> events})>
    _subscribeEvents(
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
  final events = <RealtimeEventEnvelope>[];
  final subscribed = Completer<void>();

  socket
    ..listen((dynamic raw) {
      final decoded = jsonDecode(raw as String) as Map<String, Object?>;
      final message = RealtimeServerMessage.fromJson(decoded);
      if (message is SubscribedMessage && !subscribed.isCompleted) {
        subscribed.complete();
      } else if (message is EventServerMessage) {
        events.add(message.event);
      }
    })
    ..add(jsonEncode(SubscribeTopicsMessage(topics: topics).toJson()));
  await subscribed.future.timeout(const Duration(seconds: 5));
  return (socket: socket, events: events);
}

Future<void> _waitForEvents(
  List<RealtimeEventEnvelope> events,
  bool Function(List<RealtimeEventEnvelope>) predicate,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!predicate(events)) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for expected WebSocket events. Got: $events');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 18, 14),
    );
  });

  setUp(() async {
    await harness.resetState();
    harness.clock.set(DateTime.utc(2026, 12, 18, 14));
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  test(
      'Pack Item resolution auto-transitions scheduled -> in_prep, creates and '
      'auto-closes Variances, and broadcasts events', () async {
    final adminSession = await _loginIndividual(
      harness,
      email: harness.dependencies.config.auth.bootstrapAdminEmail,
      password: harness.dependencies.config.auth.bootstrapAdminPassword,
    );
    final manager = await _createStaffMember(
      harness,
      adminToken: adminSession.accessToken,
      displayName: 'Morgan Manager',
      email: 'morgan@bistro.local',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.manager],
    );
    final packager = await _createStaffMember(
      harness,
      adminToken: adminSession.accessToken,
      displayName: 'Jordan Packager',
      email: 'jordan@bistro.local',
      password: 'Password123!',
      pin: '4321',
      roles: const <StaffRole>[StaffRole.packager],
    );
    final managerSession = await _loginIndividual(
      harness,
      email: manager.email!,
      password: 'Password123!',
    );
    final packagerSession = await _loginIndividual(
      harness,
      email: packager.email!,
      password: 'Password123!',
    );
    final stationSession = await _provisionAndPairStation(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Packaging Station 1',
      defaultView: StationDefaultView.packaging,
    );
    final actingSession = await _verifyStationPin(
      harness,
      deviceToken: stationSession.deviceToken,
      staffMemberId: packager.id,
      pin: '4321',
    );

    final menuItem = await _createBuffetMenuItem(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Bison Stew Buffet',
    );
    final created = await _createScheduledOrder(
      harness,
      token: managerSession.accessToken,
      menuItemId: menuItem.id,
      quantity: 25,
    );
    expect(created.order.status, CateringOrderStatus.scheduled);
    expect(created.order.handoffLocalDate, '2026-12-18');

    final cutleryItem = created.packItems
        .firstWhere((item) => item.componentName == 'Cutlery Set');
    final tongsItem = created.packItems
        .firstWhere((item) => item.componentName == 'Serving Tongs');

    final ws = await _subscribeEvents(
      harness,
      token: managerSession.accessToken,
      topics: const <EventTopic>[
        EventTopic.orders,
        EventTopic.packaging,
        EventTopic.alerts,
      ],
    );
    addTearDown(() async => ws.socket.close());

    // 1. Packager on paired Station resolves Cutlery Set as packed ->
    // auto-transitions to in_prep.
    final packRes = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(created.order.id, cutleryItem.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
        actingStaffTokenHeader: actingSession.actingToken,
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(status: PackItemStatus.packed).toJson(),
      ),
    );
    expect(packRes.statusCode, HttpStatus.ok, reason: packRes.body);
    final afterPack = CateringOrderDetail.fromJson(
      jsonDecode(packRes.body) as Map<String, Object?>,
    );
    expect(afterPack.order.status, CateringOrderStatus.inPrep);
    final packedCutlery =
        afterPack.packItems.firstWhere((item) => item.id == cutleryItem.id);
    expect(packedCutlery.status, PackItemStatus.packed);
    expect(packedCutlery.updatedByStaffId, packager.id);
    expect(packedCutlery.updatedByStationId, stationSession.station.id);

    // 2. Non-packed resolution without reason is rejected with
    // variance_reason_required.
    final missingReasonRes = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(created.order.id, tongsItem.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader:
            'Bearer ${packagerSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(
          status: PackItemStatus.shorted,
          reason: '   ',
        ).toJson(),
      ),
    );
    expect(missingReasonRes.statusCode, HttpStatus.badRequest);
    final missingReasonErr = ApiErrorEnvelope.fromJson(
      jsonDecode(missingReasonRes.body) as Map<String, Object?>,
    );
    expect(missingReasonErr.error.code, ApiErrorCodes.varianceReasonRequired);

    // 3. Resolving Serving Tongs as shorted creates an open Variance and
    // broadcasts alert.
    final shortRes = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(created.order.id, tongsItem.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
        actingStaffTokenHeader: actingSession.actingToken,
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(
          status: PackItemStatus.shorted,
          reason: 'Only 1 pair of tongs left in stock',
        ).toJson(),
      ),
    );
    expect(shortRes.statusCode, HttpStatus.ok, reason: shortRes.body);
    final afterShort = CateringOrderDetail.fromJson(
      jsonDecode(shortRes.body) as Map<String, Object?>,
    );
    expect(afterShort.order.openVarianceCount, 1);
    expect(afterShort.variances, hasLength(1));
    final createdVariance = afterShort.variances.single;
    expect(createdVariance.varianceType, VarianceType.shorted);
    expect(createdVariance.status, VarianceStatus.open);
    expect(createdVariance.reason, 'Only 1 pair of tongs left in stock');
    expect(createdVariance.staffMemberId, packager.id);
    expect(createdVariance.staffMemberName, 'Jordan Packager');
    expect(createdVariance.stationId, stationSession.station.id);

    await _waitForEvents(
      ws.events,
      (list) =>
          list.any(
            (e) =>
                e.topic == EventTopic.packaging &&
                e.eventType == RealtimeEventTypes.varianceCreated,
          ) &&
          list.any(
            (e) =>
                e.topic == EventTopic.alerts &&
                e.eventType == RealtimeEventTypes.alertVarianceCreated,
          ),
    );

    // 4. Re-resolving Serving Tongs to packed automatically closes its open
    // Variance.
    final rePackRes = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(created.order.id, tongsItem.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader:
            'Bearer ${packagerSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(status: PackItemStatus.packed).toJson(),
      ),
    );
    expect(rePackRes.statusCode, HttpStatus.ok, reason: rePackRes.body);
    final afterRePack = CateringOrderDetail.fromJson(
      jsonDecode(rePackRes.body) as Map<String, Object?>,
    );
    expect(afterRePack.order.openVarianceCount, 0);
    expect(afterRePack.variances.single.status, VarianceStatus.resolved);
    expect(afterRePack.variances.single.resolvedByStaffId, packager.id);
    expect(afterRePack.variances.single.resolutionNote, isNotEmpty);

    await _waitForEvents(
      ws.events,
      (list) => list.any(
        (e) =>
            e.topic == EventTopic.orders &&
            e.eventType == RealtimeEventTypes.varianceResolved,
      ),
    );
  });

  test(
      'Manager/Admin Variance listing and resolution enforces individual RBAC '
      'and broadcasts variance.resolved', () async {
    final adminSession = await _loginIndividual(
      harness,
      email: harness.dependencies.config.auth.bootstrapAdminEmail,
      password: harness.dependencies.config.auth.bootstrapAdminPassword,
    );
    final manager = await _createStaffMember(
      harness,
      adminToken: adminSession.accessToken,
      displayName: 'Morgan Manager',
      email: 'morgan@bistro.local',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.manager],
    );
    final packager = await _createStaffMember(
      harness,
      adminToken: adminSession.accessToken,
      displayName: 'Jordan Packager',
      email: 'jordan@bistro.local',
      password: 'Password123!',
      pin: '4321',
      roles: const <StaffRole>[StaffRole.packager],
    );
    final managerSession = await _loginIndividual(
      harness,
      email: manager.email!,
      password: 'Password123!',
    );
    final packagerSession = await _loginIndividual(
      harness,
      email: packager.email!,
      password: 'Password123!',
    );
    final stationSession = await _provisionAndPairStation(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Packaging Station 1',
      defaultView: StationDefaultView.packaging,
    );

    final menuItem = await _createBuffetMenuItem(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Bison Stew Buffet',
    );
    final created = await _createScheduledOrder(
      harness,
      token: managerSession.accessToken,
      menuItemId: menuItem.id,
      quantity: 20,
    );
    final tongsItem = created.packItems
        .firstWhere((item) => item.componentName == 'Serving Tongs');

    // Create a substituted variance.
    final subRes = await harness.httpClient.patch(
      harness.uri(cateringOrderPackItemPath(created.order.id, tongsItem.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader:
            'Bearer ${packagerSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const ResolvePackItemRequest(
          status: PackItemStatus.substituted,
          reason: 'Out of bamboo tongs',
          substitutionNote: 'Packed stainless tongs instead',
        ).toJson(),
      ),
    );
    expect(subRes.statusCode, HttpStatus.ok);
    final varianceId = CateringOrderDetail.fromJson(
      jsonDecode(subRes.body) as Map<String, Object?>,
    ).variances.single.id;

    // Station token rejected on GET and PATCH variances.
    final stationListRes = await harness.httpClient.get(
      harness.uri(cateringOrderVariancesPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
      },
    );
    expect(stationListRes.statusCode, HttpStatus.forbidden);
    expect(
      ApiErrorEnvelope.fromJson(
        jsonDecode(stationListRes.body) as Map<String, Object?>,
      ).error.code,
      ApiErrorCodes.individualSessionRequired,
    );

    // Packager rejected on GET and PATCH variances.
    final packagerListRes = await harness.httpClient.get(
      harness.uri(cateringOrderVariancesPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader:
            'Bearer ${packagerSession.accessToken}',
      },
    );
    expect(packagerListRes.statusCode, HttpStatus.forbidden);

    // Manager lists variances.
    final mgrListRes = await harness.httpClient.get(
      harness.uri(cateringOrderVariancesPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${managerSession.accessToken}',
      },
    );
    expect(mgrListRes.statusCode, HttpStatus.ok, reason: mgrListRes.body);
    final listedJson = (jsonDecode(mgrListRes.body)
        as Map<String, Object?>)['variances']! as List<Object?>;
    expect(listedJson, hasLength(1));

    final ws = await _subscribeEvents(
      harness,
      token: packagerSession.accessToken,
      topics: const <EventTopic>[EventTopic.orders, EventTopic.packaging],
    );
    addTearDown(() async => ws.socket.close());

    // Manager resolves variance with note.
    final resolveRes = await harness.httpClient.patch(
      harness.uri(cateringOrderVariancePath(created.order.id, varianceId)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${managerSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const UpdateVarianceRequest(
          status: VarianceStatus.resolved,
          resolutionNote: 'Approved stainless tongs swap with client',
        ).toJson(),
      ),
    );
    expect(resolveRes.statusCode, HttpStatus.ok, reason: resolveRes.body);
    final resolved = CateringVariance.fromJson(
      jsonDecode(resolveRes.body) as Map<String, Object?>,
    );
    expect(resolved.status, VarianceStatus.resolved);
    expect(resolved.resolvedByStaffId, manager.id);
    expect(resolved.resolvedByStaffName, 'Morgan Manager');
    expect(
      resolved.resolutionNote,
      'Approved stainless tongs swap with client',
    );

    await _waitForEvents(
      ws.events,
      (list) =>
          list.any(
            (e) =>
                e.topic == EventTopic.orders &&
                e.eventType == RealtimeEventTypes.varianceResolved,
          ) &&
          list.any(
            (e) =>
                e.topic == EventTopic.packaging &&
                e.eventType == RealtimeEventTypes.varianceResolved,
          ),
    );
  });

  test(
      'Packed completion guards unresolved items, unacknowledged removals, '
      'container counts, RBAC/Station attribution, and broadcasts order.packed',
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
      pin: '4321',
      roles: const <StaffRole>[StaffRole.packager],
    );
    final cook = await _createStaffMember(
      harness,
      adminToken: adminSession.accessToken,
      displayName: 'Casey Cook',
      email: 'casey@bistro.local',
      password: 'Password123!',
      roles: const <StaffRole>[StaffRole.cook],
    );
    final cookSession = await _loginIndividual(
      harness,
      email: cook.email!,
      password: 'Password123!',
    );
    final stationSession = await _provisionAndPairStation(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Packaging Station 1',
      defaultView: StationDefaultView.packaging,
    );
    final actingSession = await _verifyStationPin(
      harness,
      deviceToken: stationSession.deviceToken,
      staffMemberId: packager.id,
      pin: '4321',
    );

    final menuItem = await _createBuffetMenuItem(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Bison Stew Buffet',
    );
    final extraItem = await _createBuffetMenuItem(
      harness,
      adminToken: adminSession.accessToken,
      name: 'Wild Rice Salad',
    );
    final created = await _createScheduledOrder(
      harness,
      token: adminSession.accessToken,
      menuItemId: menuItem.id,
      quantity: 25,
    );

    // Unattributed Station rejected with 403 acting_staff_required.
    final unattributedRes = await harness.httpClient.post(
      harness.uri(cateringOrderPackPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body:
          jsonEncode(const MarkOrderPackedRequest(containerCount: 4).toJson()),
    );
    expect(unattributedRes.statusCode, HttpStatus.forbidden);
    expect(
      ApiErrorEnvelope.fromJson(
        jsonDecode(unattributedRes.body) as Map<String, Object?>,
      ).error.code,
      ApiErrorCodes.actingStaffRequired,
    );

    // Cook rejected with 403 forbidden.
    final cookRes = await harness.httpClient.post(
      harness.uri(cateringOrderPackPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${cookSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body:
          jsonEncode(const MarkOrderPackedRequest(containerCount: 4).toJson()),
    );
    expect(cookRes.statusCode, HttpStatus.forbidden);

    // Invalid container count (< 1) rejected with 400 invalid_container_count.
    final badCountRes = await harness.httpClient.post(
      harness.uri(cateringOrderPackPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
        actingStaffTokenHeader: actingSession.actingToken,
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body:
          jsonEncode(const MarkOrderPackedRequest(containerCount: 0).toJson()),
    );
    expect(badCountRes.statusCode, HttpStatus.badRequest);
    expect(
      ApiErrorEnvelope.fromJson(
        jsonDecode(badCountRes.body) as Map<String, Object?>,
      ).error.code,
      ApiErrorCodes.invalidContainerCount,
    );

    // Blocked while items remain pending -> 409 pack_items_unresolved.
    final unresolvedRes = await harness.httpClient.post(
      harness.uri(cateringOrderPackPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
        actingStaffTokenHeader: actingSession.actingToken,
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body:
          jsonEncode(const MarkOrderPackedRequest(containerCount: 4).toJson()),
    );
    expect(unresolvedRes.statusCode, HttpStatus.conflict);
    expect(
      ApiErrorEnvelope.fromJson(
        jsonDecode(unresolvedRes.body) as Map<String, Object?>,
      ).error.code,
      ApiErrorCodes.packItemsUnresolved,
    );

    // Resolve all initial items so order is in_prep, then mid-flight edit to
    // create a removed item.
    for (final item in created.packItems) {
      final res = await harness.httpClient.patch(
        harness.uri(cateringOrderPackItemPath(created.order.id, item.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${stationSession.deviceToken}',
          actingStaffTokenHeader: actingSession.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const ResolvePackItemRequest(status: PackItemStatus.packed).toJson(),
        ),
      );
      expect(res.statusCode, HttpStatus.ok);
    }

    // Mid-flight edit replacing Bison Stew Buffet with Wild Rice Salad ->
    // old items become removed or needs_update.
    final editRes = await harness.httpClient.put(
      harness.uri(cateringOrderPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${adminSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        UpdateCateringOrderRequest(
          clientName: 'Red River Health',
          fulfillmentType: FulfillmentType.delivery,
          deliveryAddress: '100 Main St',
          handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(
              menuItemId: extraItem.id,
              quantity: 10,
            ),
          ],
        ).toJson(),
      ),
    );
    expect(editRes.statusCode, HttpStatus.ok, reason: editRes.body);
    final edited = CateringOrderDetail.fromJson(
      jsonDecode(editRes.body) as Map<String, Object?>,
    );

    // Resolve any pending/needs_update items first, leaving removed item unacknowledged.
    for (final item in edited.packItems) {
      if (item.status == PackItemStatus.pending ||
          item.status == PackItemStatus.needsUpdate) {
        final res = await harness.httpClient.patch(
          harness.uri(cateringOrderPackItemPath(created.order.id, item.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${stationSession.deviceToken}',
            actingStaffTokenHeader: actingSession.actingToken,
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const ResolvePackItemRequest(status: PackItemStatus.packed)
                .toJson(),
          ),
        );
        expect(res.statusCode, HttpStatus.ok);
      }
    }

    // If there are removed items, markOrderPacked must fail with
    // removed_items_unacknowledged.
    final unackedRemoved = edited.packItems
        .where(
          (i) => i.status == PackItemStatus.removed && !i.removedAcknowledged,
        )
        .toList();
    if (unackedRemoved.isNotEmpty) {
      final unackedRes = await harness.httpClient.post(
        harness.uri(cateringOrderPackPath(created.order.id)),
        headers: <String, String>{
          HttpHeaders.authorizationHeader:
              'Bearer ${stationSession.deviceToken}',
          actingStaffTokenHeader: actingSession.actingToken,
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode(
          const MarkOrderPackedRequest(containerCount: 4).toJson(),
        ),
      );
      expect(unackedRes.statusCode, HttpStatus.conflict);
      expect(
        ApiErrorEnvelope.fromJson(
          jsonDecode(unackedRes.body) as Map<String, Object?>,
        ).error.code,
        ApiErrorCodes.removedItemsUnacknowledged,
      );

      for (final removed in unackedRemoved) {
        final ackRes = await harness.httpClient.post(
          harness.uri(
            cateringOrderPackItemAcknowledgeRemovalPath(
              created.order.id,
              removed.id,
            ),
          ),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${stationSession.deviceToken}',
            actingStaffTokenHeader: actingSession.actingToken,
          },
        );
        expect(ackRes.statusCode, HttpStatus.ok);
      }
    }

    final ws = await _subscribeEvents(
      harness,
      token: adminSession.accessToken,
      topics: const <EventTopic>[EventTopic.orders, EventTopic.packaging],
    );
    addTearDown(() async => ws.socket.close());

    // Now mark Packed with 4 containers (2 hot, 1 cold, 1 dry).
    final packedRes = await harness.httpClient.post(
      harness.uri(cateringOrderPackPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${stationSession.deviceToken}',
        actingStaffTokenHeader: actingSession.actingToken,
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        const MarkOrderPackedRequest(
          containerCount: 4,
          hotContainers: 2,
          coldContainers: 1,
          dryContainers: 1,
        ).toJson(),
      ),
    );
    expect(packedRes.statusCode, HttpStatus.ok, reason: packedRes.body);
    final packed = CateringOrderDetail.fromJson(
      jsonDecode(packedRes.body) as Map<String, Object?>,
    );
    expect(packed.order.status, CateringOrderStatus.packed);
    expect(packed.order.packedContainerCount, 4);
    expect(packed.order.packedHotContainers, 2);
    expect(packed.order.packedColdContainers, 1);
    expect(packed.order.packedDryContainers, 1);
    expect(packed.order.packedByStaffId, packager.id);
    expect(packed.order.packedStationId, stationSession.station.id);
    expect(packed.order.packedAtUtc, isNotNull);

    await _waitForEvents(
      ws.events,
      (list) =>
          list.any(
            (e) =>
                e.topic == EventTopic.orders &&
                e.eventType == RealtimeEventTypes.orderPacked,
          ) &&
          list.any(
            (e) =>
                e.topic == EventTopic.packaging &&
                e.eventType == RealtimeEventTypes.orderPacked,
          ),
    );

    // Reopening a packed order clears packed metadata.
    final reopenRes = await harness.httpClient.put(
      harness.uri(cateringOrderPath(created.order.id)),
      headers: <String, String>{
        HttpHeaders.authorizationHeader: 'Bearer ${adminSession.accessToken}',
        HttpHeaders.contentTypeHeader: 'application/json',
      },
      body: jsonEncode(
        UpdateCateringOrderRequest(
          clientName: 'Red River Health',
          fulfillmentType: FulfillmentType.delivery,
          deliveryAddress: '100 Main St',
          handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
          confirmReopenPacked: true,
          lines: <CateringOrderLineInput>[
            CateringOrderLineInput(
              menuItemId: extraItem.id,
              quantity: 12,
            ),
          ],
        ).toJson(),
      ),
    );
    expect(reopenRes.statusCode, HttpStatus.ok, reason: reopenRes.body);
    final reopened = CateringOrderDetail.fromJson(
      jsonDecode(reopenRes.body) as Map<String, Object?>,
    );
    expect(reopened.order.status, CateringOrderStatus.inPrep);
    expect(reopened.order.packedAtUtc, isNull);
    expect(reopened.order.packedContainerCount, isNull);
  });
}
