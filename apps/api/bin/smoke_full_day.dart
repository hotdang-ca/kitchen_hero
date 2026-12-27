import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Automated full-day end-to-end smoke suite targeting a live Docker Compose
/// stack (`postgres`, `minio`, compiled `api`).
///
/// Exercises the complete simulated catering day over real HTTP and
/// WebSockets:
/// 1. Pilot seed verification + Admin bootstrap login + Station pairing & PIN
/// 2. Collaborative Checklist Run execution (out-of-range temp + photo)
/// 3. Catering Order creation (invoice PDF), Advance Prep completion,
///    mid-flight order edit diffing, Kitchen Ready signals, Variance logging,
///    and Packaging `Packed` with container counts
/// 4. Driver `Loaded` Handoff, 2-stop delivery Trip with monotonic odometer
///    readings, delivery proof photo, `Parked` end condition check, plus
///    Manager resolution of both the Condition Report and the Variance
/// 5. Manager Operations Dashboard verification and all 3 History CSV exports
Future<void> main() async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  final envBaseUrl = Platform.environment['SMOKE_API_BASE_URL']?.trim() ?? '';
  final baseUrl = envBaseUrl.isNotEmpty
      ? envBaseUrl
      : 'http://localhost:${Platform.environment['API_PORT'] ?? '8080'}';
  final runner = _SmokeRunner(baseUri: Uri.parse(baseUrl), config: config);
  try {
    await runner.run();
    stdout.writeln('\n[SMOKE PASS] Full-day catering smoke suite passed!');
  } on Object catch (error, stackTrace) {
    stderr
      ..writeln('\n[SMOKE FAIL] $error')
      ..writeln(stackTrace);
    exitCode = 1;
  } finally {
    await runner.dispose();
  }
}

class _SmokeRunner {
  _SmokeRunner({
    required this.baseUri,
    required this.config,
  });

  final Uri baseUri;
  final ApiConfig config;
  final http.Client _http = http.Client();
  WebSocketChannel? _wsChannel;
  StreamSubscription<Object?>? _wsSub;
  final List<RealtimeEventEnvelope> _wsEvents = <RealtimeEventEnvelope>[];
  final List<String> _createdSmokeStaffIds = <String>[];
  String? _adminToken;

  Future<void> run() async {
    final runTag = DateTime.now().toUtc().millisecondsSinceEpoch.toString();

    _log('1/7 Waiting for API readiness at $baseUri$healthReadyPath ...');
    await _waitForReady();

    _log('2/7 Bootstrap Admin login & starter pilot records check ...');
    final adminSession = await _login(
      email: config.auth.bootstrapAdminEmail,
      password: config.auth.bootstrapAdminPassword,
    );
    _adminToken = adminSession.accessToken;

    final stations = await _listStations(_adminToken!);
    final mainKitchen = stations.firstWhere(
      (s) => s.name == 'Main Kitchen',
      orElse: () => _fail('Starter Station "Main Kitchen" not found.'),
    );
    final packagingStation = stations.firstWhere(
      (s) => s.name == 'Packaging Station',
      orElse: () => _fail('Starter Station "Packaging Station" not found.'),
    );

    final templates = await _listTemplates(_adminToken!);
    final midDayTemplate = templates.firstWhere(
      (t) => t.title == 'Mid-Day Temp Log',
      orElse: () => _fail('Starter Template "Mid-Day Temp Log" not found.'),
    );

    final menuItems = await _listMenuItems(_adminToken!);
    final sandwichPlatter = menuItems.firstWhere(
      (m) => m.name == 'Artisan Sandwich Platter',
      orElse: () => _fail('Starter Menu Item "Artisan Sandwich Platter" '
          'not found.'),
    );
    final shortRibPan = menuItems.firstWhere(
      (m) => m.name == 'Braised Short Rib Hot Pan',
      orElse: () => _fail('Starter Menu Item "Braised Short Rib Hot Pan" '
          'not found.'),
    );
    final saladBowl = menuItems.firstWhere(
      (m) => m.name == 'Seasonal Garden Salad Bowl',
      orElse: () => _fail('Starter Menu Item "Seasonal Garden Salad Bowl" '
          'not found.'),
    );

    final vehicles = await _listVehicles(_adminToken!);
    final vehicle = vehicles.firstWhere(
      (v) => v.name == 'Catering Van #1',
      orElse: () => _fail('Starter Vehicle "Catering Van #1" not found.'),
    );
    _expect(
      vehicle.status == VehicleStatus.parked,
      'Expected Catering Van #1 to be parked before smoke run, '
      'got ${vehicle.status.wireValue}.',
    );

    // Create ephemeral smoke Staff Members (deactivated in dispose).
    final cookProfile = await _createStaff(
      _adminToken!,
      CreateStaffMemberRequest(
        displayName: 'Smoke Cook $runTag',
        email: 'smoke.cook.$runTag@restaurant.local',
        pin: '4829',
        roles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
      ),
    );
    final managerEmail = 'smoke.manager.$runTag@restaurant.local';
    const managerPassword = 'smoke-manager-pass-123';
    await _createStaff(
      _adminToken!,
      CreateStaffMemberRequest(
        displayName: 'Smoke Manager $runTag',
        email: managerEmail,
        password: managerPassword,
        roles: const <StaffRole>[StaffRole.manager],
      ),
    );
    final driverEmail = 'smoke.driver.$runTag@restaurant.local';
    const driverPassword = 'smoke-driver-pass-123';
    await _createStaff(
      _adminToken!,
      CreateStaffMemberRequest(
        displayName: 'Smoke Driver $runTag',
        email: driverEmail,
        password: driverPassword,
        roles: const <StaffRole>[StaffRole.driver],
      ),
    );

    final managerSession = await _login(
      email: managerEmail,
      password: managerPassword,
    );
    final driverSession = await _login(
      email: driverEmail,
      password: driverPassword,
    );

    // Pair Main Kitchen & Packaging Station + verify Cook/Packager PIN.
    final kitchenDeviceToken = await _pairStation(_adminToken!, mainKitchen.id);
    final packagingDeviceToken =
        await _pairStation(_adminToken!, packagingStation.id);
    final kitchenActingToken = await _verifyStationPin(
      stationDeviceToken: kitchenDeviceToken,
      staffMemberId: cookProfile.id,
      pin: '4829',
    );
    final packagingActingToken = await _verifyStationPin(
      stationDeviceToken: packagingDeviceToken,
      staffMemberId: cookProfile.id,
      pin: '4829',
    );

    // Connect Manager WebSocket across all 5 topics.
    await _connectWebSocket(managerSession.accessToken);

    _log('3/7 Collaborative Checklist Run (out-of-range temp & photo) ...');
    final runDetail = await _startAdHocChecklistRun(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      templateId: midDayTemplate.id,
    );
    _expect(
      runDetail.items.length == 3,
      'Expected 3 items on Mid-Day Temp Log run, '
      'got ${runDetail.items.length}.',
    );

    // Item 1: out-of-range measurement (7.5 °C > 4.0 °C) by Cook on Station.
    final item1Update = await _updateChecklistItem(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      runId: runDetail.run.id,
      itemId: runDetail.items[0].id,
      request: const UpdateChecklistRunItemRequest(
        state: ChecklistRunItemState.measured,
        measurementValue: 7.5,
        note: 'Door propped open during morning receiving',
      ),
    );
    _expect(
      item1Update.item.isOutOfRange,
      'Expected walk-in cooler reading 7.5 °C to be flagged out of range.',
    );

    // Upload a tiny valid JPEG to MinIO and attach it to Item 1.
    final tempPhoto = await _uploadMedia(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      bytes: _minimalValidJpegBytes,
      contentType: MediaContentType.jpeg,
    );
    await _attachChecklistPhoto(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      runId: runDetail.run.id,
      itemId: runDetail.items[0].id,
      mediaObjectId: tempPhoto.id,
    );

    // Item 2: Cook on Main Kitchen; Item 3: Manager (collaborative).
    await _updateChecklistItem(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      runId: runDetail.run.id,
      itemId: runDetail.items[1].id,
      request: const UpdateChecklistRunItemRequest(
        state: ChecklistRunItemState.measured,
        measurementValue: 2.5,
      ),
    );
    final finalChecklistUpdate = await _updateChecklistItem(
      token: managerSession.accessToken,
      runId: runDetail.run.id,
      itemId: runDetail.items[2].id,
      request: const UpdateChecklistRunItemRequest(
        state: ChecklistRunItemState.measured,
        measurementValue: 68,
      ),
    );
    _expect(
      finalChecklistUpdate.detail.run.status == ChecklistRunStatus.completed ||
          finalChecklistUpdate.detail.run.status ==
              ChecklistRunStatus.completedLate,
      'Expected Checklist Run to be completed, '
      'got ${finalChecklistUpdate.detail.run.status.wireValue}.',
    );
    await _waitForWsEvent(RealtimeEventTypes.alertMeasurementOutOfRange);

    _log('4/7 Catering Orders, Advance Prep, edit diff, Kitchen & Packed ...');
    final invoicePdf = await _uploadMedia(
      token: managerSession.accessToken,
      bytes: _minimalValidPdfBytes,
      contentType: MediaContentType.pdf,
    );

    final handoffAt = DateTime.now().toUtc().add(const Duration(hours: 2));
    final order1Created = await _createCateringOrder(
      managerSession.accessToken,
      CreateCateringOrderRequest(
        clientName: 'Riverview Legal',
        clientContactName: 'Alex Mercer',
        clientPhone: '204-555-0142',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '201 Portage Ave, Suite 1400',
        handoffAtUtc: handoffAt,
        externalInvoiceRef: 'INV-SMOKE-$runTag-1',
        invoicePdfMediaId: invoicePdf.id,
        status: CateringOrderStatus.draft,
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: sandwichPlatter.id, quantity: 2),
          CateringOrderLineInput(menuItemId: shortRibPan.id, quantity: 1),
        ],
      ),
    );
    var order1 = await _publishCateringOrder(
      managerSession.accessToken,
      order1Created.order.id,
    );

    final order2Created = await _createCateringOrder(
      managerSession.accessToken,
      CreateCateringOrderRequest(
        clientName: 'Prairie Tech Studio',
        clientContactName: 'Samira Patel',
        clientPhone: '204-555-0199',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '100 Innovation Dr, Building B',
        handoffAtUtc: handoffAt.add(const Duration(minutes: 30)),
        externalInvoiceRef: 'INV-SMOKE-$runTag-2',
        status: CateringOrderStatus.draft,
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: saladBowl.id, quantity: 2),
          CateringOrderLineInput(menuItemId: sandwichPlatter.id, quantity: 1),
        ],
      ),
    );
    var order2 = await _publishCateringOrder(
      managerSession.accessToken,
      order2Created.order.id,
    );

    // Complete an Advance Prep Pack Item on Order 1 before mid-flight edit.
    final advanceItem = order1.packItems.firstWhere(
      (item) => item.prepHorizon == PackPrepHorizon.advance,
      orElse: () => _fail('Expected an Advance Prep Pack Item on Order 1.'),
    );
    await _resolvePackItem(
      token: packagingDeviceToken,
      actingStaffToken: packagingActingToken,
      orderId: order1.order.id,
      packItemId: advanceItem.id,
      request: const ResolvePackItemRequest(status: PackItemStatus.packed),
    );

    // Mid-flight order edit: double Artisan Sandwich Platter quantity (2 -> 4).
    order1 = await _updateCateringOrder(
      managerSession.accessToken,
      order1.order.id,
      UpdateCateringOrderRequest(
        clientName: order1.order.clientName,
        clientContactName: order1.order.clientContactName,
        clientPhone: order1.order.clientPhone,
        fulfillmentType: order1.order.fulfillmentType,
        deliveryAddress: order1.order.deliveryAddress,
        handoffAtUtc: order1.order.handoffAtUtc,
        externalInvoiceRef: order1.order.externalInvoiceRef,
        invoicePdfMediaId: order1.order.invoicePdfMediaId,
        lines: <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: sandwichPlatter.id, quantity: 4),
          CateringOrderLineInput(menuItemId: shortRibPan.id, quantity: 1),
        ],
      ),
    );
    final updatedSandwiches = order1.packItems.firstWhere(
      (item) => item.componentName == 'Assorted Sandwiches',
    );
    _expect(
      updatedSandwiches.quantity == 4,
      'Expected mid-flight edit to update Assorted Sandwiches qty to 4, '
      'got ${updatedSandwiches.quantity}.',
    );
    await _waitForWsEvent(RealtimeEventTypes.orderMidFlightEdited);

    // Kitchen Ready signals (Cold + Hot on Order 1, Cold on Order 2).
    await _updateKitchenReadiness(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      orderId: order1.order.id,
      request: const UpdateKitchenReadinessRequest(
        zone: KitchenReadinessZone.cold,
        action: KitchenReadinessAction.markReady,
      ),
    );
    await _updateKitchenReadiness(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      orderId: order1.order.id,
      request: const UpdateKitchenReadinessRequest(
        zone: KitchenReadinessZone.hot,
        action: KitchenReadinessAction.markReady,
      ),
    );
    await _updateKitchenReadiness(
      token: kitchenDeviceToken,
      actingStaffToken: kitchenActingToken,
      orderId: order2.order.id,
      request: const UpdateKitchenReadinessRequest(
        zone: KitchenReadinessZone.cold,
        action: KitchenReadinessAction.markReady,
      ),
    );

    // Complete remaining Pack Items on Order 1 (with 1 substituted Variance).
    String? createdVarianceId;
    var recordedVariance = false;
    for (final item in order1.packItems) {
      if (item.status == PackItemStatus.packed ||
          item.status == PackItemStatus.removed) {
        continue;
      }
      if (!recordedVariance && item.componentName == 'Serving Tongs') {
        recordedVariance = true;
        final result = await _resolvePackItem(
          token: packagingDeviceToken,
          actingStaffToken: packagingActingToken,
          orderId: order1.order.id,
          packItemId: item.id,
          request: const ResolvePackItemRequest(
            status: PackItemStatus.substituted,
            reason: 'Standard tongs in dish pit',
            substitutionNote: 'Substituted bamboo serving tongs',
          ),
        );
        createdVarianceId = result.variances.last.id;
      } else {
        await _resolvePackItem(
          token: packagingDeviceToken,
          actingStaffToken: packagingActingToken,
          orderId: order1.order.id,
          packItemId: item.id,
          request: const ResolvePackItemRequest(status: PackItemStatus.packed),
        );
      }
    }
    _expect(
      createdVarianceId != null,
      'Expected a Variance to be created on Order 1.',
    );

    order1 = await _markOrderPacked(
      token: packagingDeviceToken,
      actingStaffToken: packagingActingToken,
      orderId: order1.order.id,
      request: const MarkOrderPackedRequest(
        containerCount: 4,
        hotContainers: 1,
        coldContainers: 2,
        dryContainers: 1,
      ),
    );
    _expect(
      order1.order.status == CateringOrderStatus.packed,
      'Expected Order 1 to be packed.',
    );

    // Complete all Pack Items on Order 2 and mark Packed.
    for (final item in order2.packItems) {
      if (item.status == PackItemStatus.packed ||
          item.status == PackItemStatus.removed) {
        continue;
      }
      await _resolvePackItem(
        token: packagingDeviceToken,
        actingStaffToken: packagingActingToken,
        orderId: order2.order.id,
        packItemId: item.id,
        request: const ResolvePackItemRequest(status: PackItemStatus.packed),
      );
    }
    order2 = await _markOrderPacked(
      token: packagingDeviceToken,
      actingStaffToken: packagingActingToken,
      orderId: order2.order.id,
      request: const MarkOrderPackedRequest(
        containerCount: 2,
        coldContainers: 1,
        dryContainers: 1,
      ),
    );
    _expect(
      order2.order.status == CateringOrderStatus.packed,
      'Expected Order 2 to be packed.',
    );

    _log('5/7 Driver Loaded Handoff, 2-stop delivery Trip & Parked check ...');
    final startOdometer = vehicle.currentOdometer + 1;
    final stop1Odometer = startOdometer + 6;
    final stop2Odometer = startOdometer + 14;
    final endOdometer = startOdometer + 21;

    final startedTrip = await _startDeliveryTrip(
      driverSession.accessToken,
      StartDeliveryTripRequest(
        vehicleId: vehicle.id,
        stops: <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Riverview Legal',
            address: '201 Portage Ave, Suite 1400',
            cateringOrderIds: <String>[order1.order.id],
          ),
          TripStopInput(
            destinationLabel: 'Prairie Tech Studio',
            address: '100 Innovation Dr, Building B',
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
        startOdometer: startOdometer,
        conditionCheck: const TripConditionCheckInput.passed(),
      ),
    );
    _expect(
      startedTrip.stage == TripStage.enRoute && startedTrip.stops.length == 2,
      'Expected 2-stop en_route Trip after Driver Loaded Handoff.',
    );

    final deliveryProofPhoto = await _uploadMedia(
      token: driverSession.accessToken,
      bytes: _minimalValidJpegBytes,
      contentType: MediaContentType.jpeg,
    );

    await _completeDeliveryStop(
      driverSession.accessToken,
      tripId: startedTrip.id,
      stopId: startedTrip.stops[0].id,
      arrivalOdometer: stop1Odometer,
      deliveryNote: 'Delivered to 14th floor reception',
      deliveryPhotoMediaId: deliveryProofPhoto.id,
    );
    await _completeDeliveryStop(
      driverSession.accessToken,
      tripId: startedTrip.id,
      stopId: startedTrip.stops[1].id,
      arrivalOdometer: stop2Odometer,
      deliveryNote: 'Delivered to Building B breakroom',
    );

    // Park the Trip with a post-trip needs_attention Condition Report.
    final parkedTrip = await _parkTrip(
      driverSession.accessToken,
      tripId: startedTrip.id,
      request: ParkTripRequest(
        endOdometer: endOdometer,
        conditionCheck: const TripConditionCheckInput.issue(
          severity: ConditionReportSeverity.needsAttention,
          description: 'Rear cargo latch sticking on close',
        ),
      ),
    );
    _expect(
      parkedTrip.stage == TripStage.parked &&
          parkedTrip.endOdometer == endOdometer,
      'Expected Trip to be parked with endOdometer=$endOdometer.',
    );

    _log('6/7 Resolving Variance & Condition Report + Dashboard check ...');
    await _resolveVariance(
      managerSession.accessToken,
      orderId: order1.order.id,
      varianceId: createdVarianceId!,
      resolutionNote: 'Confirmed bamboo tongs substitution approved by client.',
    );

    final conditionReports = await _listConditionReports(
      managerSession.accessToken,
      vehicleId: vehicle.id,
    );
    final latchReport = conditionReports.firstWhere(
      (r) =>
          r.status != ConditionReportStatus.resolved &&
          r.description.contains('Rear cargo latch sticking'),
      orElse: () => _fail('Expected open post-trip Condition Report for '
          'rear cargo latch.'),
    );
    await _resolveConditionReport(
      managerSession.accessToken,
      reportId: latchReport.id,
      resolutionNote: 'Lubricated rear cargo latch and verified smooth close.',
    );

    final dashboard = await _fetchDashboard(managerSession.accessToken);
    _expect(
      dashboard.checklists.completedCount +
              dashboard.checklists.completedLateCount >=
          1,
      'Expected Dashboard checklists section to include completed run.',
    );
    _expect(
      dashboard.cateringPipeline.completedCount >= 2,
      'Expected Dashboard catering section to include >= 2 completed orders.',
    );
    final dashboardVehicle = dashboard.fleet.firstWhere(
      (entry) => entry.vehicleId == vehicle.id,
      orElse: () => _fail('Expected Catering Van #1 in Dashboard fleet.'),
    );
    _expect(
      dashboardVehicle.status == VehicleStatus.parked &&
          dashboardVehicle.currentOdometer == endOdometer,
      'Expected Dashboard fleet Vehicle parked at odometer $endOdometer.',
    );
    _expect(
      !dashboard.attentionQueue.any(
        (item) => item.id == createdVarianceId || item.id == latchReport.id,
      ),
      'Expected resolved Variance and Condition Report to be cleared from '
      'Dashboard attention queue.',
    );

    _log('7/7 Verifying all three History CSV exports ...');
    final checklistCsv = await _downloadHistoryCsv(
      managerSession.accessToken,
      historyChecklistsExportPath,
    );
    _expect(
      checklistCsv.contains('Mid-Day Temp Log'),
      'Expected Checklists CSV export to include Mid-Day Temp Log.',
    );

    final tripsCsv = await _downloadHistoryCsv(
      managerSession.accessToken,
      historyTripsExportPath,
    );
    _expect(
      tripsCsv.contains('Catering Van #1') &&
          tripsCsv.contains('${endOdometer - startOdometer}'),
      'Expected Trips & Mileage CSV export to include Catering Van #1 '
      'and trip distance.',
    );

    final fulfillmentCsv = await _downloadHistoryCsv(
      managerSession.accessToken,
      historyFulfillmentExportPath,
    );
    _expect(
      fulfillmentCsv.contains('Riverview Legal') &&
          fulfillmentCsv.contains('Prairie Tech Studio'),
      'Expected Fulfillment & Variances CSV export to include both '
      'Catering Orders.',
    );
  }

  Future<void> dispose() async {
    await _wsSub?.cancel();
    await _wsChannel?.sink.close();
    // Deactivate ephemeral smoke Staff Members so the pilot roster stays clean.
    if (_adminToken != null) {
      for (final staffId in _createdSmokeStaffIds) {
        try {
          await _http.post(
            _uri(adminStaffMemberDeactivatePath(staffId)),
            headers: _headers(token: _adminToken),
          );
        } on Object {
          // Best-effort cleanup.
        }
      }
    }
    _http.close();
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    return baseUri.replace(
      path: path,
      queryParameters: query == null || query.isEmpty ? null : query,
    );
  }

  Map<String, String> _headers({
    String? token,
    String? actingStaffToken,
    String? contentType,
  }) {
    return <String, String>{
      if (token != null) 'authorization': 'Bearer $token',
      if (actingStaffToken != null) actingStaffTokenHeader: actingStaffToken,
      if (contentType != null) 'content-type': contentType,
    };
  }

  Future<void> _waitForReady() async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final response = await _http.get(_uri(healthReadyPath));
        if (response.statusCode == 200) {
          final json = _decodeJsonMap(response.body);
          if (json['status'] == HealthStatuses.ok) {
            return;
          }
        }
      } on Object {
        // Retry until API is ready.
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    _fail('Timed out waiting for $baseUri$healthReadyPath to report healthy.');
  }

  Future<void> _connectWebSocket(String token) async {
    final wsScheme = baseUri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = baseUri.replace(
      scheme: wsScheme,
      path: realtimeEventsPath,
      queryParameters: <String, String>{
        realtimeAuthTokenQueryParam: token,
      },
    );
    _wsChannel = WebSocketChannel.connect(wsUri);
    await _wsChannel!.ready;
    final subscribedCompleter = Completer<void>();
    _wsSub = _wsChannel!.stream.listen((raw) {
      if (raw is! String) return;
      final decoded = _decodeJsonMap(raw);
      final type = decoded['type'] as String?;
      if (type == RealtimeMessageTypes.subscribed &&
          !subscribedCompleter.isCompleted) {
        subscribedCompleter.complete();
      } else if (type == RealtimeMessageTypes.event) {
        final eventMap = Map<String, Object?>.from(
          decoded['event']! as Map<Object?, Object?>,
        );
        _wsEvents.add(RealtimeEventEnvelope.fromJson(eventMap));
      }
    });
    _wsChannel!.sink.add(
      jsonEncode(<String, Object?>{
        'type': RealtimeMessageTypes.subscribe,
        'topics': EventTopic.values.map((t) => t.wireValue).toList(),
      }),
    );
    await subscribedCompleter.future.timeout(const Duration(seconds: 10));
  }

  Future<void> _waitForWsEvent(String eventType) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      if (_wsEvents.any((e) => e.eventType == eventType)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _fail(
      'Timed out waiting for WebSocket event "$eventType". '
      'Received: ${_wsEvents.map((e) => e.eventType).toList()}',
    );
  }

  Future<AuthSession> _login({
    required String email,
    required String password,
  }) async {
    final response = await _postJson(
      authLoginPath,
      IndividualLoginRequest(email: email, password: password).toJson(),
    );
    return AuthSession.fromJson(response);
  }

  Future<List<StationSummary>> _listStations(String token) async {
    final json = await _getJson(adminStationsPath, token: token);
    return StationListResponse.fromJson(json).stations;
  }

  Future<List<ChecklistTemplate>> _listTemplates(String token) async {
    final json = await _getJson(checklistTemplatesPath, token: token);
    return ChecklistTemplateListResponse.fromJson(json).templates;
  }

  Future<List<MenuItem>> _listMenuItems(String token) async {
    final json = await _getJson(menuItemsPath, token: token);
    return MenuItemListResponse.fromJson(json).menuItems;
  }

  Future<List<Vehicle>> _listVehicles(String token) async {
    final json = await _getJson(vehiclesPath, token: token);
    return VehicleListResponse.fromJson(json).vehicles;
  }

  Future<StaffMemberSummary> _createStaff(
    String token,
    CreateStaffMemberRequest request,
  ) async {
    final json = await _postJson(
      adminStaffPath,
      request.toJson(),
      token: token,
      expectedStatus: 201,
    );
    final staff = StaffMemberSummary.fromJson(json);
    _createdSmokeStaffIds.add(staff.id);
    return staff;
  }

  Future<String> _pairStation(String adminToken, String stationId) async {
    final codeJson = await _postJson(
      adminStationPairingCodePath(stationId),
      const <String, Object?>{},
      token: adminToken,
    );
    final pairing = StationPairingCode.fromJson(codeJson);
    final pairJson = await _postJson(
      stationPairPath,
      PairStationRequest(pairingCode: pairing.pairingCode).toJson(),
    );
    return StationSession.fromJson(pairJson).deviceToken;
  }

  Future<String> _verifyStationPin({
    required String stationDeviceToken,
    required String staffMemberId,
    required String pin,
  }) async {
    final json = await _postJson(
      stationPinVerifyPath,
      VerifyStationPinRequest(
        staffMemberId: staffMemberId,
        pin: pin,
      ).toJson(),
      token: stationDeviceToken,
    );
    return StationActingSession.fromJson(json).actingToken;
  }

  Future<ChecklistRunDetail> _startAdHocChecklistRun({
    required String token,
    required String actingStaffToken,
    required String templateId,
  }) async {
    final json = await _postJson(
      checklistRunsPath,
      StartAdHocChecklistRunRequest(templateId: templateId).toJson(),
      token: token,
      actingStaffToken: actingStaffToken,
      expectedStatus: 201,
    );
    return ChecklistRunDetail.fromJson(json);
  }

  Future<({ChecklistRunDetail detail, ChecklistRunItem item})>
      _updateChecklistItem({
    required String token,
    required String runId,
    required String itemId,
    required UpdateChecklistRunItemRequest request,
    String? actingStaffToken,
  }) async {
    final json = await _patchJson(
      checklistRunItemPath(runId, itemId),
      request.toJson(),
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final detail = ChecklistRunDetail.fromJson(json);
    final item = detail.items.firstWhere((i) => i.id == itemId);
    return (detail: detail, item: item);
  }

  Future<MediaObjectSummary> _uploadMedia({
    required String token,
    required Uint8List bytes,
    required MediaContentType contentType,
    String? actingStaffToken,
  }) async {
    final response = await _http.post(
      _uri(mediaUploadPath),
      headers: _headers(
        token: token,
        actingStaffToken: actingStaffToken,
        contentType: contentType.wireValue,
      ),
      body: bytes,
    );
    _expectStatus(response, 201, 'POST $mediaUploadPath');
    return MediaObjectSummary.fromJson(_decodeJsonMap(response.body));
  }

  Future<void> _attachChecklistPhoto({
    required String token,
    required String actingStaffToken,
    required String runId,
    required String itemId,
    required String mediaObjectId,
  }) async {
    await _postJson(
      checklistRunItemPhotosPath(runId, itemId),
      AttachChecklistRunItemPhotoRequest(mediaObjectId: mediaObjectId).toJson(),
      token: token,
      actingStaffToken: actingStaffToken,
      expectedStatus: 201,
    );
  }

  Future<CateringOrderDetail> _createCateringOrder(
    String token,
    CreateCateringOrderRequest request,
  ) async {
    final json = await _postJson(
      cateringOrdersPath,
      request.toJson(),
      token: token,
      expectedStatus: 201,
    );
    return CateringOrderDetail.fromJson(json);
  }

  Future<CateringOrderDetail> _publishCateringOrder(
    String token,
    String orderId,
  ) async {
    final json = await _postJson(
      cateringOrderPublishPath(orderId),
      const <String, Object?>{},
      token: token,
    );
    return CateringOrderDetail.fromJson(json);
  }

  Future<CateringOrderDetail> _updateCateringOrder(
    String token,
    String orderId,
    UpdateCateringOrderRequest request,
  ) async {
    final json = await _putJson(
      cateringOrderPath(orderId),
      request.toJson(),
      token: token,
    );
    return CateringOrderDetail.fromJson(json);
  }

  Future<void> _updateKitchenReadiness({
    required String token,
    required String actingStaffToken,
    required String orderId,
    required UpdateKitchenReadinessRequest request,
  }) async {
    await _postJson(
      cateringOrderKitchenReadinessPath(orderId),
      request.toJson(),
      token: token,
      actingStaffToken: actingStaffToken,
    );
  }

  Future<CateringOrderDetail> _resolvePackItem({
    required String token,
    required String actingStaffToken,
    required String orderId,
    required String packItemId,
    required ResolvePackItemRequest request,
  }) async {
    final json = await _patchJson(
      cateringOrderPackItemPath(orderId, packItemId),
      request.toJson(),
      token: token,
      actingStaffToken: actingStaffToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  Future<CateringOrderDetail> _markOrderPacked({
    required String token,
    required String actingStaffToken,
    required String orderId,
    required MarkOrderPackedRequest request,
  }) async {
    final json = await _postJson(
      cateringOrderPackPath(orderId),
      request.toJson(),
      token: token,
      actingStaffToken: actingStaffToken,
    );
    return CateringOrderDetail.fromJson(json);
  }

  Future<Trip> _startDeliveryTrip(
    String token,
    StartDeliveryTripRequest request,
  ) async {
    final json = await _postJson(
      tripDeliveryPath,
      request.toJson(),
      token: token,
      expectedStatus: 201,
    );
    return Trip.fromJson(json);
  }

  Future<void> _completeDeliveryStop(
    String token, {
    required String tripId,
    required String stopId,
    required int arrivalOdometer,
    required String deliveryNote,
    String? deliveryPhotoMediaId,
  }) async {
    await _updateTripStop(
      token,
      tripId: tripId,
      stopId: stopId,
      request: const UpdateTripStopRequest(stage: TripStopStage.enRoute),
    );
    await _updateTripStop(
      token,
      tripId: tripId,
      stopId: stopId,
      request: UpdateTripStopRequest(
        stage: TripStopStage.arrived,
        arrivalOdometer: arrivalOdometer,
      ),
    );
    await _updateTripStop(
      token,
      tripId: tripId,
      stopId: stopId,
      request: UpdateTripStopRequest(
        stage: TripStopStage.completed,
        deliveryNote: deliveryNote,
        deliveryPhotoMediaId: deliveryPhotoMediaId,
      ),
    );
  }

  Future<Trip> _updateTripStop(
    String token, {
    required String tripId,
    required String stopId,
    required UpdateTripStopRequest request,
  }) async {
    final json = await _patchJson(
      tripStopPath(tripId, stopId),
      request.toJson(),
      token: token,
    );
    return Trip.fromJson(json);
  }

  Future<Trip> _parkTrip(
    String token, {
    required String tripId,
    required ParkTripRequest request,
  }) async {
    final json = await _postJson(
      tripParkPath(tripId),
      request.toJson(),
      token: token,
    );
    return Trip.fromJson(json);
  }

  Future<void> _resolveVariance(
    String token, {
    required String orderId,
    required String varianceId,
    required String resolutionNote,
  }) async {
    await _patchJson(
      cateringOrderVariancePath(orderId, varianceId),
      UpdateVarianceRequest(
        status: VarianceStatus.resolved,
        resolutionNote: resolutionNote,
      ).toJson(),
      token: token,
    );
  }

  Future<List<ConditionReport>> _listConditionReports(
    String token, {
    required String vehicleId,
  }) async {
    final json = await _getJson(
      conditionReportsPath,
      token: token,
      query: <String, String>{'assetId': vehicleId},
    );
    return ConditionReportListResponse.fromJson(json).conditionReports;
  }

  Future<void> _resolveConditionReport(
    String token, {
    required String reportId,
    required String resolutionNote,
  }) async {
    await _patchJson(
      conditionReportPath(reportId),
      UpdateConditionReportRequest(
        status: ConditionReportStatus.resolved,
        resolutionNote: resolutionNote,
      ).toJson(),
      token: token,
    );
  }

  Future<OperationsDashboardSnapshot> _fetchDashboard(String token) async {
    final json = await _getJson(operationsDashboardPath, token: token);
    return OperationsDashboardSnapshot.fromJson(json);
  }

  Future<String> _downloadHistoryCsv(String token, String path) async {
    final response = await _http.get(
      _uri(path),
      headers: _headers(token: token),
    );
    _expectStatus(response, 200, 'GET $path');
    final contentType = response.headers['content-type'] ?? '';
    _expect(
      contentType.toLowerCase().contains('text/csv'),
      'Expected text/csv content-type on $path, got "$contentType".',
    );
    return response.body;
  }

  Future<Map<String, Object?>> _getJson(
    String path, {
    String? token,
    Map<String, String>? query,
  }) async {
    final response = await _http.get(
      _uri(path, query),
      headers: _headers(token: token),
    );
    _expectStatus(response, 200, 'GET $path');
    return _decodeJsonMap(response.body);
  }

  Future<Map<String, Object?>> _postJson(
    String path,
    Map<String, Object?> body, {
    String? token,
    String? actingStaffToken,
    int expectedStatus = 200,
  }) async {
    final response = await _http.post(
      _uri(path),
      headers: _headers(
        token: token,
        actingStaffToken: actingStaffToken,
        contentType: 'application/json',
      ),
      body: jsonEncode(body),
    );
    _expectStatus(response, expectedStatus, 'POST $path');
    return _decodeJsonMap(response.body);
  }

  Future<Map<String, Object?>> _putJson(
    String path,
    Map<String, Object?> body, {
    String? token,
    int expectedStatus = 200,
  }) async {
    final response = await _http.put(
      _uri(path),
      headers: _headers(
        token: token,
        contentType: 'application/json',
      ),
      body: jsonEncode(body),
    );
    _expectStatus(response, expectedStatus, 'PUT $path');
    return _decodeJsonMap(response.body);
  }

  Future<Map<String, Object?>> _patchJson(
    String path,
    Map<String, Object?> body, {
    String? token,
    String? actingStaffToken,
    int expectedStatus = 200,
  }) async {
    final response = await _http.patch(
      _uri(path),
      headers: _headers(
        token: token,
        actingStaffToken: actingStaffToken,
        contentType: 'application/json',
      ),
      body: jsonEncode(body),
    );
    _expectStatus(response, expectedStatus, 'PATCH $path');
    return _decodeJsonMap(response.body);
  }

  Map<String, Object?> _decodeJsonMap(String body) {
    return Map<String, Object?>.from(
      jsonDecode(body) as Map<Object?, Object?>,
    );
  }

  void _expectStatus(http.Response response, int expected, String op) {
    if (response.statusCode != expected) {
      _fail(
        '$op failed: expected HTTP $expected, got ${response.statusCode}: '
        '${response.body}',
      );
    }
  }

  void _expect(bool condition, String message) {
    if (!condition) {
      _fail(message);
    }
  }

  Never _fail(String message) => throw StateError(message);

  void _log(String message) => stdout.writeln(message);
}

/// Minimal valid JPEG magic-byte header + EOI marker for smoke media uploads.
final Uint8List _minimalValidJpegBytes = Uint8List.fromList(const <int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x00,
  0x10,
  0x4A,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0x01,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x00,
  0x00,
  0xFF,
  0xD9,
]);

/// Minimal valid PDF payload for smoke invoice PDF uploads.
final Uint8List _minimalValidPdfBytes = Uint8List.fromList(
  utf8.encode(
    '%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n'
    'trailer << /Root 1 0 R >>\n%%EOF\n',
  ),
);
