import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

final List<int> _samplePdfBytes =
    utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj');

final List<int> _samplePngBytes = <int>[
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
];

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
  return MenuItem.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
}

Future<MediaObjectSummary> _uploadMedia(
  ApiTestHarness harness, {
  required String token,
  required MediaContentType contentType,
  required List<int> bytes,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(mediaUploadPath),
    headers: <String, String>{
      HttpHeaders.authorizationHeader: 'Bearer $token',
      HttpHeaders.contentTypeHeader: contentType.wireValue,
    },
    body: bytes,
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return MediaObjectSummary.fromJson(
    jsonDecode(response.body) as Map<String, Object?>,
  );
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
  final socket = await WebSocket.connect(
    harness.wsUri(realtimeEventsPath).toString(),
    headers: <String, Object>{
      HttpHeaders.authorizationHeader: 'Bearer $token',
    },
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
  return (socket: socket, messages: stream);
}

void main() {
  late ApiTestHarness harness;
  late String adminEmail;
  late String adminPassword;

  setUpAll(() async {
    // 2026-12-17 15:00 UTC = 2026-12-17 09:00 America/Winnipeg.
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 17, 15),
    );
    adminEmail = harness.dependencies.config.auth.bootstrapAdminEmail;
    adminPassword = harness.dependencies.config.auth.bootstrapAdminPassword;
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 12, 17, 15));
    await harness.resetState();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group('Catering Order entry, invoice PDF, Pack List & cancellation (Seam 1)',
      () {
    test(
      'creates scheduled order with sequential order_number, lead-time '
      'defaults vs overrides, invoice PDF validation, and Pack List snapshot '
      'isolation from later catalog edits',
      () async {
        final admin = await _loginIndividual(
          harness,
          email: adminEmail,
          password: adminPassword,
        );
        await _createStaffMember(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Jordan Manager',
          email: 'manager@shellysbistro.local',
          password: 'manager-password',
          roles: const <StaffRole>[StaffRole.manager],
        );
        final manager = await _loginIndividual(
          harness,
          email: 'manager@shellysbistro.local',
          password: 'manager-password',
        );

        final bannockTacoBar = await _createMenuItem(
          harness,
          adminToken: admin.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Bannock Taco Bar',
            defaultColdLeadMinutes: 90,
            defaultHotLeadMinutes: 45,
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Cutlery Sets',
                zone: PackZone.dry,
                prepHorizon: PackPrepHorizon.advance,
                quantityMode: PackQuantityMode.weightPerUnit,
                weightPerUnit: 18,
                unitLabel: 'g',
                packNotes: 'Weigh on counter scale',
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
                componentName: 'Hot Taco Filling Tray',
                zone: PackZone.hot,
                prepHorizon: PackPrepHorizon.dayOf,
                quantityMode: PackQuantityMode.fixed,
                quantity: 1,
                unitLabel: 'tray',
              ),
            ],
          ),
        );

        final soupItem = await _createMenuItem(
          harness,
          adminToken: admin.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Wild Rice Soup',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Cutlery Sets',
                zone: PackZone.dry,
                prepHorizon: PackPrepHorizon.advance,
                quantityMode: PackQuantityMode.weightPerUnit,
                weightPerUnit: 18,
                unitLabel: 'g',
                packNotes: 'Weigh on counter scale',
              ),
            ],
          ),
        );

        final pdfMedia = await _uploadMedia(
          harness,
          token: manager.accessToken,
          contentType: MediaContentType.pdf,
          bytes: _samplePdfBytes,
        );
        final pngMedia = await _uploadMedia(
          harness,
          token: manager.accessToken,
          contentType: MediaContentType.png,
          bytes: _samplePngBytes,
        );

        final handoffUtc = DateTime.utc(2026, 12, 17, 19);

        // Non-PDF media is rejected with 400 invalid_media_type.
        final badPdfRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${manager.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Red River Health',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: handoffUtc,
              invoicePdfMediaId: pngMedia.id,
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: bannockTacoBar.id,
                  quantity: 25,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(badPdfRes.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(badPdfRes.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.invalidMediaType,
        );

        // Delivery without deliveryAddress is rejected with
        // delivery_address_required.
        final missingAddressRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${manager.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Red River Health',
              fulfillmentType: FulfillmentType.delivery,
              handoffAtUtc: handoffUtc,
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: bannockTacoBar.id,
                  quantity: 25,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(missingAddressRes.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(missingAddressRes.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.deliveryAddressRequired,
        );

        // Subscribe to orders & packaging WebSocket topics before creating.
        final ws = await _connectAndSubscribe(
          harness,
          token: manager.accessToken,
          topics: const <EventTopic>[EventTopic.orders, EventTopic.packaging],
        );
        addTearDown(() async => ws.socket.close());

        final wsEvents = <RealtimeEventEnvelope>[];
        final wsSub = ws.messages.listen((msg) {
          if (msg is EventServerMessage) {
            wsEvents.add(msg.event);
          }
        });
        addTearDown(wsSub.cancel);

        // Create scheduled order with two lines (one with GF dietary tag to
        // verify allergen isolation vs consolidation).
        final createRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${manager.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Assembly of Manitoba Chiefs',
              clientContactName: 'Morgan Sinclair',
              clientPhone: '204-555-0199',
              fulfillmentType: FulfillmentType.delivery,
              deliveryAddress: '200-275 Portage Ave, Winnipeg, MB',
              handoffAtUtc: handoffUtc,
              externalInvoiceRef: 'INV-4410',
              invoicePdfMediaId: pdfMedia.id,
              dietaryTags: const <String>['Nut-Free'],
              specialInstructions: 'Call reception on arrival',
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: bannockTacoBar.id,
                  quantity: 25,
                ),
                CateringOrderLineInput(
                  menuItemId: soupItem.id,
                  quantity: 10,
                  dietaryTags: const <String>['Gluten-Free'],
                ),
              ],
            ).toJson(),
          ),
        );
        expect(
          createRes.statusCode,
          HttpStatus.created,
          reason: createRes.body,
        );
        final created = CateringOrderDetail.fromJson(
          jsonDecode(createRes.body) as Map<String, Object?>,
        );

        expect(created.order.orderNumber, 'CO-1001');
        expect(created.order.status, CateringOrderStatus.scheduled);
        expect(created.order.invoicePdfMediaId, pdfMedia.id);
        expect(
          created.order.invoicePdfDownloadUrl,
          mediaContentPath(pdfMedia.id),
        );
        // Lead times: max(90, bistro default 60) = 90m cold -> 17:30 UTC;
        // max(45, bistro default 30) = 45m hot -> 18:15 UTC.
        expect(
          created.order.coldReadyTargetAtUtc,
          DateTime.utc(2026, 12, 17, 17, 30),
        );
        expect(
          created.order.hotReadyTargetAtUtc,
          DateTime.utc(2026, 12, 17, 18, 15),
        );
        expect(created.lines, hasLength(2));
        // Cutlery Sets (standard 450g), Serving Tongs (2 tongs), Hot Taco
        // Filling Tray (1 tray), plus isolated GF Cutlery Sets (180g).
        expect(created.packItems, hasLength(4));
        expect(created.packItems[0].componentName, 'Cutlery Sets');
        expect(created.packItems[0].formattedQuantity, '450g');
        expect(created.packItems[1].componentName, 'Serving Tongs');
        expect(created.packItems[1].formattedQuantity, '2 tongs');
        expect(created.packItems[2].componentName, 'Hot Taco Filling Tray');
        expect(created.packItems[2].formattedQuantity, '1 tray');
        expect(created.packItems[3].componentName, 'Cutlery Sets');
        expect(created.packItems[3].formattedQuantity, '180g');
        expect(created.packItems[3].dietaryTags, <String>['Gluten-Free']);

        // WebSocket received order.created on both orders and packaging topics.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          wsEvents.where(
            (e) =>
                e.eventType == RealtimeEventTypes.orderCreated &&
                e.topic == EventTopic.orders,
          ),
          hasLength(1),
        );
        expect(
          wsEvents.where(
            (e) =>
                e.eventType == RealtimeEventTypes.orderCreated &&
                e.topic == EventTopic.packaging,
          ),
          hasLength(1),
        );

        // Explicit per-order target overrides win over defaults.
        final explicitCold = DateTime.utc(2026, 12, 17, 16, 45);
        final explicitHot = DateTime.utc(2026, 12, 17, 18, 40);
        final overrideRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Treaty One Nation',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: handoffUtc,
              coldReadyTargetAtUtc: explicitCold,
              hotReadyTargetAtUtc: explicitHot,
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: bannockTacoBar.id,
                  quantity: 10,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(overrideRes.statusCode, HttpStatus.created);
        final overrideOrder = CateringOrderDetail.fromJson(
          jsonDecode(overrideRes.body) as Map<String, Object?>,
        );
        expect(overrideOrder.order.orderNumber, 'CO-1002');
        expect(overrideOrder.order.coldReadyTargetAtUtc, explicitCold);
        expect(overrideOrder.order.hotReadyTargetAtUtc, explicitHot);

        // Mutating and deactivating the Menu Item later must NOT alter the
        // snapshotted Pack List on CO-1001.
        final updateItemRes = await harness.httpClient.put(
          harness.uri(menuItemPath(bannockTacoBar.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const UpdateMenuItemRequest(
              name: 'Renamed Taco Bar',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Completely Different Item',
                  zone: PackZone.cold,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 99,
                  unitLabel: 'boxes',
                ),
              ],
            ).toJson(),
          ),
        );
        expect(updateItemRes.statusCode, HttpStatus.ok);

        final deactivateRes = await harness.httpClient.post(
          harness.uri(menuItemDeactivatePath(bannockTacoBar.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          },
        );
        expect(deactivateRes.statusCode, HttpStatus.ok);

        // Existing order CO-1001 retains original line snapshot & Pack List.
        final fetchAfterEditRes = await harness.httpClient.get(
          harness.uri(cateringOrderPath(created.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${manager.accessToken}',
          },
        );
        expect(fetchAfterEditRes.statusCode, HttpStatus.ok);
        final fetchedAfterEdit = CateringOrderDetail.fromJson(
          jsonDecode(fetchAfterEditRes.body) as Map<String, Object?>,
        );
        expect(fetchedAfterEdit.lines.first.menuItemName, 'Bannock Taco Bar');
        expect(fetchedAfterEdit.packItems, hasLength(4));
        expect(fetchedAfterEdit.packItems.first.formattedQuantity, '450g');

        // Creating a new order with the now-inactive Menu Item fails with
        // 400 menu_item_inactive.
        final inactiveOrderRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${manager.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Late Client',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: handoffUtc,
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(
                  menuItemId: bannockTacoBar.id,
                  quantity: 5,
                ),
              ],
            ).toJson(),
          ),
        );
        expect(inactiveOrderRes.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(inactiveOrderRes.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.menuItemInactive,
        );
      },
    );

    test(
      'draft orders stay hidden from Kitchen/Packaging until published, '
      'cancellation requires reason and broadcasts on orders/packaging/alerts, '
      'and RBAC/Station boundaries and date/status filters are enforced',
      () async {
        final admin = await _loginIndividual(
          harness,
          email: adminEmail,
          password: adminPassword,
        );
        await _createStaffMember(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Sam Cook',
          email: 'cook@shellysbistro.local',
          password: 'cook-password',
          roles: const <StaffRole>[StaffRole.cook],
        );
        await _createStaffMember(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Alex Packager',
          email: 'packager@shellysbistro.local',
          password: 'packager-password',
          roles: const <StaffRole>[StaffRole.packager],
        );
        await _createStaffMember(
          harness,
          adminToken: admin.accessToken,
          displayName: 'Devon Driver',
          email: 'driver@shellysbistro.local',
          password: 'driver-password',
          roles: const <StaffRole>[StaffRole.driver],
        );

        final cook = await _loginIndividual(
          harness,
          email: 'cook@shellysbistro.local',
          password: 'cook-password',
        );
        final packager = await _loginIndividual(
          harness,
          email: 'packager@shellysbistro.local',
          password: 'packager-password',
        );
        final driver = await _loginIndividual(
          harness,
          email: 'driver@shellysbistro.local',
          password: 'driver-password',
        );

        final kitchenStation = await _provisionAndPairStation(
          harness,
          adminToken: admin.accessToken,
          name: 'Main Kitchen',
          defaultView: StationDefaultView.kitchen,
        );
        final packagingStation = await _provisionAndPairStation(
          harness,
          adminToken: admin.accessToken,
          name: 'Packaging Counter',
          defaultView: StationDefaultView.packaging,
        );

        final menuItem = await _createMenuItem(
          harness,
          adminToken: admin.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Bison Sliders',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Slider Tray',
                zone: PackZone.hot,
                prepHorizon: PackPrepHorizon.dayOf,
                quantityMode: PackQuantityMode.perUnit,
                quantity: 1,
                unitLabel: 'sliders',
              ),
            ],
          ),
        );

        // Cook, Packager, Driver, and Station cannot create orders.
        final createPayload = jsonEncode(
          CreateCateringOrderRequest(
            clientName: 'Unauthorized Client',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 17, 19),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 10),
            ],
          ).toJson(),
        );
        for (final token in <String>[
          cook.accessToken,
          packager.accessToken,
          driver.accessToken,
        ]) {
          final res = await harness.httpClient.post(
            harness.uri(cateringOrdersPath),
            headers: <String, String>{
              HttpHeaders.authorizationHeader: 'Bearer $token',
              HttpHeaders.contentTypeHeader: 'application/json',
            },
            body: createPayload,
          );
          expect(res.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(res.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );
        }

        final stationCreateRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${packagingStation.deviceToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: createPayload,
        );
        expect(stationCreateRes.statusCode, HttpStatus.forbidden);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(stationCreateRes.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.individualSessionRequired,
        );

        // Driver-only cannot read Sprint 2 operational order queues.
        final driverListRes = await harness.httpClient.get(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${driver.accessToken}',
          },
        );
        expect(driverListRes.statusCode, HttpStatus.forbidden);

        // Subscribe to orders, packaging, alerts.
        final ws = await _connectAndSubscribe(
          harness,
          token: admin.accessToken,
          topics: const <EventTopic>[
            EventTopic.orders,
            EventTopic.packaging,
            EventTopic.alerts,
          ],
        );
        addTearDown(() async => ws.socket.close());
        final wsEvents = <RealtimeEventEnvelope>[];
        final wsSub = ws.messages.listen((msg) {
          if (msg is EventServerMessage) wsEvents.add(msg.event);
        });
        addTearDown(wsSub.cancel);

        // Create a draft order for Today (2026-12-17) and a scheduled order for
        // Tomorrow (2026-12-18).
        final draftRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Tentative Quote Client',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 17, 20),
              status: CateringOrderStatus.draft,
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 15),
              ],
            ).toJson(),
          ),
        );
        expect(draftRes.statusCode, HttpStatus.created);
        final draftOrder = CateringOrderDetail.fromJson(
          jsonDecode(draftRes.body) as Map<String, Object?>,
        );
        expect(draftOrder.order.status, CateringOrderStatus.draft);
        expect(draftOrder.packItems, isEmpty);

        // Draft does not broadcast order.created.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(wsEvents, isEmpty);

        // Create a scheduled order for Tomorrow (2026-12-18 18:00 UTC = 12:00
        // local in America/Winnipeg).
        final tomorrowRes = await harness.httpClient.post(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            CreateCateringOrderRequest(
              clientName: 'Tomorrow Client',
              fulfillmentType: FulfillmentType.pickup,
              handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
              lines: <CateringOrderLineInput>[
                CateringOrderLineInput(menuItemId: menuItem.id, quantity: 20),
              ],
            ).toJson(),
          ),
        );
        expect(tomorrowRes.statusCode, HttpStatus.created);
        final tomorrowOrder = CateringOrderDetail.fromJson(
          jsonDecode(tomorrowRes.body) as Map<String, Object?>,
        );

        // Cook, Packager, Kitchen Station, and Packaging Station see only the
        // scheduled order — never the draft.
        for (final token in <String>[
          cook.accessToken,
          packager.accessToken,
          kitchenStation.deviceToken,
          packagingStation.deviceToken,
        ]) {
          final listRes = await harness.httpClient.get(
            harness.uri(cateringOrdersPath),
            headers: <String, String>{
              HttpHeaders.authorizationHeader: 'Bearer $token',
            },
          );
          expect(listRes.statusCode, HttpStatus.ok);
          final parsed = CateringOrderListResponse.fromJson(
            jsonDecode(listRes.body) as Map<String, Object?>,
          );
          expect(
            parsed.orders.map((o) => o.id),
            <String>[tomorrowOrder.order.id],
          );

          final getDraftRes = await harness.httpClient.get(
            harness.uri(cateringOrderPath(draftOrder.order.id)),
            headers: <String, String>{
              HttpHeaders.authorizationHeader: 'Bearer $token',
            },
          );
          expect(getDraftRes.statusCode, HttpStatus.notFound);
        }

        // Manager/Admin date-window & status filters.
        final todayOnlyRes = await harness.httpClient.get(
          harness.uri('$cateringOrdersPath?window=today'),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          },
        );
        expect(
          CateringOrderListResponse.fromJson(
            jsonDecode(todayOnlyRes.body) as Map<String, Object?>,
          ).orders.map((o) => o.id),
          <String>[draftOrder.order.id],
        );

        final tomorrowPlusRes = await harness.httpClient.get(
          harness.uri('$cateringOrdersPath?window=tomorrow_plus'),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          },
        );
        expect(
          CateringOrderListResponse.fromJson(
            jsonDecode(tomorrowPlusRes.body) as Map<String, Object?>,
          ).orders.map((o) => o.id),
          <String>[tomorrowOrder.order.id],
        );

        final specificDateRes = await harness.httpClient.get(
          harness.uri('$cateringOrdersPath?date=2026-12-18&status=scheduled'),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          },
        );
        expect(
          CateringOrderListResponse.fromJson(
            jsonDecode(specificDateRes.body) as Map<String, Object?>,
          ).orders.map((o) => o.id),
          <String>[tomorrowOrder.order.id],
        );

        // Publish draft -> generates Pack List and broadcasts order.created.
        harness.clock.advance(const Duration(minutes: 1));
        wsEvents.clear();
        final publishRes = await harness.httpClient.post(
          harness.uri(cateringOrderPublishPath(draftOrder.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
          },
        );
        expect(publishRes.statusCode, HttpStatus.ok, reason: publishRes.body);
        final published = CateringOrderDetail.fromJson(
          jsonDecode(publishRes.body) as Map<String, Object?>,
        );
        expect(published.order.status, CateringOrderStatus.scheduled);
        expect(published.packItems, hasLength(1));
        expect(published.packItems.single.formattedQuantity, '15 sliders');

        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          wsEvents.where(
            (e) =>
                e.eventType == RealtimeEventTypes.orderCreated &&
                e.topic == EventTopic.orders,
          ),
          hasLength(1),
        );
        expect(
          wsEvents.where(
            (e) =>
                e.eventType == RealtimeEventTypes.orderCreated &&
                e.topic == EventTopic.packaging,
          ),
          hasLength(1),
        );

        // Cancelling without reason fails with 400 validation_error.
        final emptyCancelRes = await harness.httpClient.post(
          harness.uri(cateringOrderCancelPath(published.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const CancelCateringOrderRequest(reason: '  ').toJson(),
          ),
        );
        expect(emptyCancelRes.statusCode, HttpStatus.badRequest);

        // Cancelling with reason succeeds, removes from Kitchen/Packaging
        // queues, and broadcasts order.cancelled on orders, packaging, alerts.
        harness.clock.advance(const Duration(minutes: 1));
        wsEvents.clear();
        final cancelRes = await harness.httpClient.post(
          harness.uri(cateringOrderCancelPath(published.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const CancelCateringOrderRequest(
              reason: 'Client postponed due to weather.',
            ).toJson(),
          ),
        );
        expect(cancelRes.statusCode, HttpStatus.ok, reason: cancelRes.body);
        final cancelled = CateringOrderDetail.fromJson(
          jsonDecode(cancelRes.body) as Map<String, Object?>,
        );
        expect(cancelled.order.status, CateringOrderStatus.cancelled);
        expect(
          cancelled.order.cancellationReason,
          'Client postponed due to weather.',
        );
        expect(cancelled.order.cancelledAtUtc, isNotNull);

        await Future<void>.delayed(const Duration(milliseconds: 100));
        for (final topic in const <EventTopic>[
          EventTopic.orders,
          EventTopic.packaging,
          EventTopic.alerts,
        ]) {
          expect(
            wsEvents.where(
              (e) =>
                  e.eventType == RealtimeEventTypes.orderCancelled &&
                  e.topic == topic,
            ),
            hasLength(1),
          );
        }

        // Cancelled order is removed from active Kitchen/Packaging queues and
        // hidden from operational detail lookups.
        final kitchenListAfterCancel = await harness.httpClient.get(
          harness.uri(cateringOrdersPath),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${kitchenStation.deviceToken}',
          },
        );
        expect(
          CateringOrderListResponse.fromJson(
            jsonDecode(kitchenListAfterCancel.body) as Map<String, Object?>,
          ).orders.map((o) => o.id),
          <String>[tomorrowOrder.order.id],
        );

        final kitchenGetCancelled = await harness.httpClient.get(
          harness.uri(cateringOrderPath(published.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader:
                'Bearer ${kitchenStation.deviceToken}',
          },
        );
        expect(kitchenGetCancelled.statusCode, HttpStatus.notFound);

        // Append-only catering_order_events recorded draft creation, publish,
        // and cancellation.
        final eventRows = await harness.dependencies.pool.execute(
          'SELECT event_type FROM catering_order_events '
          "WHERE catering_order_id = '${published.order.id}' "
          'ORDER BY created_at ASC, id ASC',
        );
        expect(
          eventRows.map((row) => row[0]! as String).toList(),
          <String>[
            RealtimeEventTypes.orderCreated,
            RealtimeEventTypes.orderCreated,
            RealtimeEventTypes.orderCancelled,
          ],
        );

        // Cancelling an already-cancelled order returns 409
        // order_already_cancelled.
        final doubleCancelRes = await harness.httpClient.post(
          harness.uri(cateringOrderCancelPath(published.order.id)),
          headers: <String, String>{
            HttpHeaders.authorizationHeader: 'Bearer ${admin.accessToken}',
            HttpHeaders.contentTypeHeader: 'application/json',
          },
          body: jsonEncode(
            const CancelCateringOrderRequest(reason: 'Duplicate').toJson(),
          ),
        );
        expect(doubleCancelRes.statusCode, HttpStatus.conflict);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(doubleCancelRes.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.orderAlreadyCancelled,
        );
      },
    );
  });
}
