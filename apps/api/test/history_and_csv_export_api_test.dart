import 'dart:convert';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      // 2026-12-24 18:00 UTC = 2026-12-24 12:00 CST (America/Winnipeg, UTC-6).
      initialTimeUtc: DateTime.utc(2026, 12, 24, 18),
    );
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    harness.clock.set(DateTime.utc(2026, 12, 24, 18));
    await harness.resetState();
  });

  Future<Map<String, String>> authHeader(String token) async =>
      <String, String>{
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      };

  Future<String> loginAdmin() async {
    final authConfig = harness.dependencies.config.auth;
    final res = await harness.httpClient.post(
      harness.uri('/api/v1/auth/login'),
      headers: const <String, String>{'content-type': 'application/json'},
      body: jsonEncode(
        IndividualLoginRequest(
          email: authConfig.bootstrapAdminEmail,
          password: authConfig.bootstrapAdminPassword,
        ).toJson(),
      ),
    );
    expect(res.statusCode, 200);
    return AuthSession.fromJson(
      jsonDecode(res.body) as Map<String, Object?>,
    ).accessToken;
  }

  Future<({String id, String accessToken})> createAndLoginStaff({
    required String adminToken,
    required String displayName,
    required String email,
    required String password,
    required List<StaffRole> roles,
  }) async {
    final createdRes = await harness.httpClient.post(
      harness.uri('/api/v1/admin/staff'),
      headers: await authHeader(adminToken),
      body: jsonEncode(
        CreateStaffMemberRequest(
          displayName: displayName,
          email: email,
          password: password,
          roles: roles,
        ).toJson(),
      ),
    );
    expect(createdRes.statusCode, 201);
    final staff = StaffMemberSummary.fromJson(
      jsonDecode(createdRes.body) as Map<String, Object?>,
    );

    final loginRes = await harness.httpClient.post(
      harness.uri('/api/v1/auth/login'),
      headers: const <String, String>{'content-type': 'application/json'},
      body: jsonEncode(
        IndividualLoginRequest(email: email, password: password).toJson(),
      ),
    );
    expect(loginRes.statusCode, 200);
    final session = AuthSession.fromJson(
      jsonDecode(loginRes.body) as Map<String, Object?>,
    );
    return (id: staff.id, accessToken: session.accessToken);
  }

  Future<String> createPairedStationToken(String adminToken) async {
    final stationRes = await harness.httpClient.post(
      harness.uri('/api/v1/admin/stations'),
      headers: await authHeader(adminToken),
      body: jsonEncode(
        const CreateStationRequest(
          name: 'Main Kitchen',
          defaultView: StationDefaultView.kitchen,
        ).toJson(),
      ),
    );
    expect(stationRes.statusCode, 201);
    final station = StationSummary.fromJson(
      jsonDecode(stationRes.body) as Map<String, Object?>,
    );

    final codeRes = await harness.httpClient.post(
      harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
      headers: await authHeader(adminToken),
    );
    expect(codeRes.statusCode, 200);
    final code = StationPairingCode.fromJson(
      jsonDecode(codeRes.body) as Map<String, Object?>,
    );

    final pairRes = await harness.httpClient.post(
      harness.uri('/api/v1/stations/pair'),
      headers: const <String, String>{'content-type': 'application/json'},
      body: jsonEncode(
        PairStationRequest(pairingCode: code.pairingCode).toJson(),
      ),
    );
    expect(pairRes.statusCode, 200);
    return StationSession.fromJson(
      jsonDecode(pairRes.body) as Map<String, Object?>,
    ).deviceToken;
  }

  group('History & CSV export endpoints (Seam 1)', () {
    test(
        'rejects unauthenticated, Station tokens, and non-Manager/Admin Roles '
        'across all six History JSON and CSV export endpoints', () async {
      final adminToken = await loginAdmin();
      final cook = await createAndLoginStaff(
        adminToken: adminToken,
        displayName: 'Line Cook',
        email: 'cook@restaurant.local',
        password: 'cook-password',
        roles: const <StaffRole>[StaffRole.cook],
      );
      final driver = await createAndLoginStaff(
        adminToken: adminToken,
        displayName: 'Delivery Driver',
        email: 'driver@restaurant.local',
        password: 'driver-password',
        roles: const <StaffRole>[StaffRole.driver],
      );
      final manager = await createAndLoginStaff(
        adminToken: adminToken,
        displayName: 'Floor Manager',
        email: 'manager@restaurant.local',
        password: 'manager-password',
        roles: const <StaffRole>[StaffRole.manager],
      );
      final stationToken = await createPairedStationToken(adminToken);

      const endpoints = <String>[
        historyChecklistsPath,
        historyChecklistsExportPath,
        historyTripsPath,
        historyTripsExportPath,
        historyFulfillmentPath,
        historyFulfillmentExportPath,
      ];

      for (final path in endpoints) {
        final unauth = await harness.httpClient.get(harness.uri(path));
        expect(unauth.statusCode, 401, reason: 'Unauth on $path');

        final stationRes = await harness.httpClient.get(
          harness.uri(path),
          headers: await authHeader(stationToken),
        );
        expect(stationRes.statusCode, 403, reason: 'Station token on $path');

        final cookRes = await harness.httpClient.get(
          harness.uri(path),
          headers: await authHeader(cook.accessToken),
        );
        expect(cookRes.statusCode, 403, reason: 'Cook on $path');

        final driverRes = await harness.httpClient.get(
          harness.uri(path),
          headers: await authHeader(driver.accessToken),
        );
        expect(driverRes.statusCode, 403, reason: 'Driver on $path');

        final managerRes = await harness.httpClient.get(
          harness.uri(path),
          headers: await authHeader(manager.accessToken),
        );
        expect(managerRes.statusCode, 200, reason: 'Manager on $path');
      }
    });

    test(
        'Checklists History filters, paginates, computes lateness & staff '
        'attribution, and exports RFC 4180 CSV with bistro-local times and '
        'formula escaping', () async {
      final adminToken = await loginAdmin();
      final cook = await createAndLoginStaff(
        adminToken: adminToken,
        displayName: 'Maya Prep',
        email: 'maya@restaurant.local',
        password: 'maya-password',
        roles: const <StaffRole>[StaffRole.cook],
      );

      // Create two Checklist Templates (one with formula-injection title).
      final tplARes = await harness.httpClient.post(
        harness.uri('/api/v1/checklists/templates'),
        headers: await authHeader(adminToken),
        body: jsonEncode(
          const CreateChecklistTemplateRequest(
            title: '=Opening Temps',
            assignedRoles: <StaffRole>[StaffRole.cook],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Cooler Temp',
                itemType: ChecklistItemType.measurement,
                measurementUnit: 'C',
                minValue: 0,
                maxValue: 4,
              ),
              ChecklistTemplateItemInput(
                label: 'Sanitize prep table',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ).toJson(),
        ),
      );
      expect(tplARes.statusCode, 201);
      final tplA = ChecklistTemplate.fromJson(
        jsonDecode(tplARes.body) as Map<String, Object?>,
      );

      final tplBRes = await harness.httpClient.post(
        harness.uri('/api/v1/checklists/templates'),
        headers: await authHeader(adminToken),
        body: jsonEncode(
          const CreateChecklistTemplateRequest(
            title: 'Closing Checklist',
            assignedRoles: <StaffRole>[StaffRole.cook],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Lock doors',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ).toJson(),
        ),
      );
      expect(tplBRes.statusCode, 201);
      final tplB = ChecklistTemplate.fromJson(
        jsonDecode(tplBRes.body) as Map<String, Object?>,
      );

      // Seed three runs:
      // 1) 2026-12-23 completed_late (due 14:00 UTC = 08:00 CST, completed
      //    14:25 UTC = 08:25 CST -> 25 min late, 1 out-of-range, Maya Prep)
      // 2) 2026-12-20 completed (on time)
      // 3) 2026-10-01 completed (outside default 30-day window)
      await harness.dependencies.pool.run((session) async {
        final run1 = await session.execute(
          Sql.named('''
            INSERT INTO checklist_runs (
              template_id, template_version, title, assigned_roles, run_type,
              scheduled_date, status, opened_at, due_at, completed_at
            ) VALUES (
              @tplId::UUID, 1, '=Opening Temps', ARRAY['cook'], 'scheduled',
              '2026-12-23', 'completed_late',
              '2026-12-23T12:00:00Z', '2026-12-23T14:00:00Z',
              '2026-12-23T14:25:00Z'
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{'tplId': tplA.id},
        );
        final run1Id = run1.single[0]! as String;

        await session.execute(
          Sql.named('''
            INSERT INTO checklist_run_items (
              run_id, sort_order, label, item_type, measurement_unit,
              min_value, max_value, state, measurement_value, is_out_of_range,
              updated_by_staff_member_id, updated_at
            ) VALUES
              (@runId::UUID, 0, 'Cooler Temp', 'measurement', 'C', 0, 4,
               'measured', 7.5, TRUE, @staffId::UUID, '2026-12-23T14:10:00Z'),
              (@runId::UUID, 1, 'Sanitize prep table', 'checkbox', NULL, NULL,
               NULL, 'checked', NULL, FALSE, @staffId::UUID,
               '2026-12-23T14:25:00Z')
          '''),
          parameters: <String, Object?>{
            'runId': run1Id,
            'staffId': cook.id,
          },
        );

        await session.execute(
          Sql.named('''
            INSERT INTO checklist_runs (
              template_id, template_version, title, assigned_roles, run_type,
              scheduled_date, status, opened_at, due_at, completed_at
            ) VALUES
              (@tplBId::UUID, 1, 'Closing Checklist', ARRAY['cook'], 'scheduled',
               '2026-12-20', 'completed', '2026-12-20T20:00:00Z',
               '2026-12-20T23:00:00Z', '2026-12-20T22:45:00Z'),
              (@tplBId::UUID, 1, 'Old Closing Run', ARRAY['cook'], 'scheduled',
               '2026-10-01', 'completed', '2026-10-01T20:00:00Z',
               '2026-10-01T23:00:00Z', '2026-10-01T22:50:00Z')
          '''),
          parameters: <String, Object?>{'tplBId': tplB.id},
        );
      });

      // Default 30-day window (2026-11-25..2026-12-24) returns 2 runs,
      // paged by 1.
      final page1Res = await harness.httpClient.get(
        harness.uri('$historyChecklistsPath?page=1&pageSize=1'),
        headers: await authHeader(adminToken),
      );
      expect(page1Res.statusCode, 200);
      final page1 = PaginatedHistoryResponse<ChecklistHistoryRow>.fromJson(
        jsonDecode(page1Res.body) as Map<String, Object?>,
        ChecklistHistoryRow.fromJson,
      );
      expect(page1.fromDate, '2026-11-25');
      expect(page1.toDate, '2026-12-24');
      expect(page1.totalCount, 2);
      expect(page1.hasNextPage, isTrue);
      expect(page1.items, hasLength(1));

      final row = page1.items.single;
      expect(row.templateTitle, '=Opening Temps');
      expect(row.status, ChecklistRunStatus.completedLate);
      expect(row.latenessMinutes, 25);
      expect(row.completedItemCount, 2);
      expect(row.totalItemCount, 2);
      expect(row.contributingStaffNames, equals(<String>['Maya Prep']));
      expect(row.outOfRangeCount, 1);

      // Filter by templateId + status.
      final filteredRes = await harness.httpClient.get(
        harness.uri(
          '$historyChecklistsPath?templateId=${tplA.id}&status=completed_late',
        ),
        headers: await authHeader(adminToken),
      );
      expect(filteredRes.statusCode, 200);
      final filtered = PaginatedHistoryResponse<ChecklistHistoryRow>.fromJson(
        jsonDecode(filteredRes.body) as Map<String, Object?>,
        ChecklistHistoryRow.fromJson,
      );
      expect(filtered.totalCount, 1);

      // CSV export returns ALL 2 matching rows (not just pageSize=1), with
      // America/Winnipeg local timestamps (UTC-6) and formula escaping.
      final csvRes = await harness.httpClient.get(
        harness.uri('$historyChecklistsExportPath?page=1&pageSize=1'),
        headers: await authHeader(adminToken),
      );
      expect(csvRes.statusCode, 200);
      expect(csvRes.headers['content-type'], contains('text/csv'));
      expect(
        csvRes.headers['content-disposition'],
        contains('attachment; filename="checklists-history-'),
      );
      expect(csvRes.body, contains("'=Opening Temps"));
      expect(csvRes.body, contains('2026-12-23 09:00'));
      expect(csvRes.body, contains('2026-12-23 09:25'));
      expect(csvRes.body, contains('Closing Checklist'));
      expect(csvRes.body, isNot(contains('Old Closing Run')));
    });

    test(
        'Trips & Mileage and Fulfillment & Variances History filter, paginate, '
        'and export RFC 4180 CSV cleanly', () async {
      final adminToken = await loginAdmin();
      final driver = await createAndLoginStaff(
        adminToken: adminToken,
        displayName: 'Alex Driver',
        email: 'alex.driver@restaurant.local',
        password: 'driver-password',
        roles: const <StaffRole>[StaffRole.driver],
      );

      // Create a Vehicle.
      final vehicleRes = await harness.httpClient.post(
        harness.uri('/api/v1/vehicles'),
        headers: await authHeader(adminToken),
        body: jsonEncode(
          const CreateVehicleRequest(
            name: 'Catering Vehicle 1',
            licensePlate: 'KTR-200',
            currentOdometer: 12000,
          ).toJson(),
        ),
      );
      expect(vehicleRes.statusCode, 201);
      final vehicle = Vehicle.fromJson(
        jsonDecode(vehicleRes.body) as Map<String, Object?>,
      );

      // Seed two Catering Orders (one delivered with Variance + formula-like
      // client name; one picked up on time with no Variances) and two Trips
      // (one force_closed linked to order 1 with a Condition Report, one
      // active en_route which must be excluded from historical Trips).
      await harness.dependencies.pool.run((session) async {
        final order1Rows = await session.execute(
          Sql.named('''
            INSERT INTO catering_orders (
              order_number, status, client_name, fulfillment_type,
              delivery_address, handoff_at, cold_ready_target_at,
              hot_ready_target_at, packed_at
            ) VALUES (
              'CO-9001', 'delivered', '=Acme, "Inc."', 'delivery',
              '123 Main St', '2026-12-23T18:00:00Z', '2026-12-23T17:00:00Z',
              '2026-12-23T17:30:00Z', '2026-12-23T17:15:00Z'
            )
            RETURNING id
          '''),
        );
        final order1Id = order1Rows.single[0]! as String;

        final order2Rows = await session.execute(
          Sql.named('''
            INSERT INTO catering_orders (
              order_number, status, client_name, fulfillment_type,
              handoff_at, cold_ready_target_at, hot_ready_target_at, packed_at
            ) VALUES (
              'CO-9002', 'picked_up', 'Northwind Bistro', 'pickup',
              '2026-12-23T19:00:00Z', '2026-12-23T18:00:00Z',
              '2026-12-23T18:30:00Z', '2026-12-23T18:40:00Z'
            )
            RETURNING id
          '''),
        );
        final order2Id = order2Rows.single[0]! as String;

        // Pack item + Variance on order 1.
        final piRows = await session.execute(
          Sql.named('''
            INSERT INTO pack_items (
              catering_order_id, sort_order, component_name, zone,
              prep_horizon, quantity, unit_label, status
            ) VALUES (
              @orderId::UUID, 0, 'Napkins', 'dry', 'advance', 20, 'pcs',
              'shorted'
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{'orderId': order1Id},
        );
        final piId = piRows.single[0]! as String;

        await session.execute(
          Sql.named('''
            INSERT INTO variances (
              catering_order_id, pack_item_id, variance_type, reason, status
            ) VALUES (
              @orderId::UUID, @piId::UUID, 'shorted', 'Ran low on napkins',
              'open'
            )
          '''),
          parameters: <String, Object?>{
            'orderId': order1Id,
            'piId': piId,
          },
        );

        // Historical force_closed Trip + Stop + linked order 1 +
        // Condition Report.
        final trip1Rows = await session.execute(
          Sql.named('''
            INSERT INTO trips (
              vehicle_id, driver_staff_id, purpose, stage,
              start_odometer, end_odometer, started_at, force_closed_at,
              force_close_note
            ) VALUES (
              @vehId::UUID, @drvId::UUID, 'catering_delivery', 'force_closed',
              12000, 12035, '2026-12-23T17:20:00Z', '2026-12-23T18:30:00Z',
              '+Force closed by Manager'
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'vehId': vehicle.id,
            'drvId': driver.id,
          },
        );
        final trip1Id = trip1Rows.single[0]! as String;

        // Active en_route Trip (must NOT appear in Trips history).
        await session.execute(
          Sql.named('''
            INSERT INTO trips (
              vehicle_id, driver_staff_id, purpose, purpose_note, stage,
              start_odometer, started_at
            ) VALUES (
              @vehId::UUID, @drvId::UUID, 'supply_run', 'Produce pickup',
              'en_route', 12035, '2026-12-24T15:00:00Z'
            )
          '''),
          parameters: <String, Object?>{
            'vehId': vehicle.id,
            'drvId': driver.id,
          },
        );

        final stopRows = await session.execute(
          Sql.named('''
            INSERT INTO trip_stops (
              trip_id, sequence, destination_label, address, stage,
              completed_at
            ) VALUES (
              @tripId::UUID, 1, 'Acme Corp', '123 Main St', 'completed',
              '2026-12-23T18:10:00Z'
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{'tripId': trip1Id},
        );
        final stopId = stopRows.single[0]! as String;

        await session.execute(
          Sql.named('''
            INSERT INTO trip_stop_orders (trip_stop_id, catering_order_id)
            VALUES (@stopId::UUID, @orderId::UUID)
          '''),
          parameters: <String, Object?>{
            'stopId': stopId,
            'orderId': order1Id,
          },
        );

        await session.execute(
          Sql.named('''
            INSERT INTO handoffs (
              catering_order_id, trip_id, handoff_type,
              expected_container_count, actual_container_count,
              staff_member_id, occurred_at
            ) VALUES
              (@o1::UUID, @tripId::UUID, 'driver_load', 3, 3, @drvId::UUID,
               '2026-12-23T17:25:00Z'),
              (@o2::UUID, NULL, 'client_pickup', 2, 2, @drvId::UUID,
               '2026-12-23T18:55:00Z')
          '''),
          parameters: <String, Object?>{
            'o1': order1Id,
            'o2': order2Id,
            'tripId': trip1Id,
            'drvId': driver.id,
          },
        );

        await session.execute(
          Sql.named('''
            INSERT INTO condition_reports (
              asset_type, asset_id, trip_id, check_phase,
              reported_by_staff_id, severity, description, status
            ) VALUES (
              'vehicle', @vehId::UUID, @tripId::UUID, 'post_trip',
              @drvId::UUID, 'minor', 'Wiper blade squeaks', 'open'
            )
          '''),
          parameters: <String, Object?>{
            'vehId': vehicle.id,
            'tripId': trip1Id,
            'drvId': driver.id,
          },
        );
      });

      // Trips & Mileage History returns only the historical force_closed Trip.
      final tripsRes = await harness.httpClient.get(
        harness.uri(
          '$historyTripsPath?vehicleId=${vehicle.id}&stage=force_closed',
        ),
        headers: await authHeader(adminToken),
      );
      expect(tripsRes.statusCode, 200);
      final tripsPage = PaginatedHistoryResponse<TripHistoryRow>.fromJson(
        jsonDecode(tripsRes.body) as Map<String, Object?>,
        TripHistoryRow.fromJson,
      );
      expect(tripsPage.totalCount, 1);
      final tripRow = tripsPage.items.single;
      expect(tripRow.totalDistanceKm, 35);
      expect(tripRow.stopCount, 1);
      expect(tripRow.linkedOrderNumbers, equals(<String>['CO-9001']));
      expect(tripRow.conditionFlagCount, 1);
      expect(tripRow.forceCloseNote, '+Force closed by Manager');

      // Trips CSV export escapes formula-like forceCloseNote.
      final tripsCsvRes = await harness.httpClient.get(
        harness.uri(historyTripsExportPath),
        headers: await authHeader(adminToken),
      );
      expect(tripsCsvRes.statusCode, 200);
      expect(tripsCsvRes.body, contains("'+Force closed by Manager"));
      expect(tripsCsvRes.body, contains('CO-9001'));
      expect(tripsCsvRes.body, isNot(contains('Produce pickup')));

      // Fulfillment & Variances History with hasVariancesOnly=true.
      final fulfRes = await harness.httpClient.get(
        harness.uri('$historyFulfillmentPath?hasVariancesOnly=true'),
        headers: await authHeader(adminToken),
      );
      expect(fulfRes.statusCode, 200);
      final fulfPage = PaginatedHistoryResponse<FulfillmentHistoryRow>.fromJson(
        jsonDecode(fulfRes.body) as Map<String, Object?>,
        FulfillmentHistoryRow.fromJson,
      );
      expect(fulfPage.totalCount, 1);
      final o1 = fulfPage.items.single;
      expect(o1.orderNumber, 'CO-9001');
      expect(o1.fulfillmentDeltaMinutes, 10); // 18:10 - 18:00 = +10 min late
      expect(o1.varianceCount, 1);
      expect(o1.openVarianceCount, 1);
      expect(o1.varianceSummary, '1 shorted');

      // Fulfillment CSV export escapes '=Acme, "Inc."' cleanly.
      final fulfCsvRes = await harness.httpClient.get(
        harness.uri('$historyFulfillmentExportPath?search=CO-9001'),
        headers: await authHeader(adminToken),
      );
      expect(fulfCsvRes.statusCode, 200);
      expect(fulfCsvRes.body, contains('"\'=Acme, ""Inc."""'));
      expect(fulfCsvRes.body, contains('2026-12-23 13:00')); // 18:00 UTC local
      expect(fulfCsvRes.body, isNot(contains('CO-9002')));
    });

    test(
        'enforces 5,000-row CSV safety cap returning 422 with clear guidance '
        'to narrow the date range', () async {
      final adminToken = await loginAdmin();

      final tplRes = await harness.httpClient.post(
        harness.uri('/api/v1/checklists/templates'),
        headers: await authHeader(adminToken),
        body: jsonEncode(
          const CreateChecklistTemplateRequest(
            title: 'Bulk Cap Test',
            assignedRoles: <StaffRole>[StaffRole.cook],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Step 1',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ).toJson(),
        ),
      );
      expect(tplRes.statusCode, 201);
      final tpl = ChecklistTemplate.fromJson(
        jsonDecode(tplRes.body) as Map<String, Object?>,
      );

      // Insert 5,001 ad-hoc runs in a single SQL statement (~50ms).
      await harness.dependencies.pool.run((session) async {
        await session.execute(
          Sql.named('''
            INSERT INTO checklist_runs (
              template_id, template_version, title, assigned_roles, run_type,
              scheduled_date, status, opened_at
            )
            SELECT
              @tplId::UUID, 1, 'Bulk Cap Test', ARRAY['cook'], 'ad_hoc',
              '2026-12-23'::DATE, 'open', '2026-12-23T12:00:00Z'::TIMESTAMPTZ
            FROM generate_series(1, 5001)
          '''),
          parameters: <String, Object?>{'tplId': tpl.id},
        );
      });

      final res = await harness.httpClient.get(
        harness.uri(historyChecklistsExportPath),
        headers: await authHeader(adminToken),
      );
      expect(res.statusCode, 422);
      final envelope = ApiErrorEnvelope.fromJson(
        jsonDecode(res.body) as Map<String, Object?>,
      );
      expect(envelope.error.code, ApiErrorCodes.exportRowLimitExceeded);
      expect(envelope.error.message, contains('5000'));
      expect(envelope.error.message, contains('narrow your date range'));
    });
  });
}
