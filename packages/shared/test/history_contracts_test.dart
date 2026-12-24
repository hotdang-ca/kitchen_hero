import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('History REST paths and constants', () {
    test('defines canonical History JSON and CSV export paths', () {
      expect(historyChecklistsPath, '/api/v1/history/checklists');
      expect(historyChecklistsExportPath, '/api/v1/history/checklists/export');
      expect(historyTripsPath, '/api/v1/history/trips');
      expect(historyTripsExportPath, '/api/v1/history/trips/export');
      expect(historyFulfillmentPath, '/api/v1/history/fulfillment');
      expect(
        historyFulfillmentExportPath,
        '/api/v1/history/fulfillment/export',
      );
      expect(defaultHistoryPageSize, 50);
      expect(maxHistoryPageSize, 100);
      expect(defaultHistoryWindowDays, 30);
      expect(maxHistoryCsvRows, 5000);
      expect(ApiErrorCodes.exportRowLimitExceeded, 'export_row_limit_exceeded');
    });
  });

  group('History DTO JSON round-trips', () {
    test('ChecklistHistoryFilter serializes query parameters cleanly', () {
      const filter = ChecklistHistoryFilter(
        fromDate: '2026-12-01',
        toDate: '2026-12-24',
        templateId: 'tpl-1',
        status: ChecklistRunStatus.completedLate,
        page: 2,
        pageSize: 25,
      );
      expect(
        filter.toQueryParameters(),
        equals(<String, String>{
          'from': '2026-12-01',
          'to': '2026-12-24',
          'templateId': 'tpl-1',
          'status': 'completed_late',
          'page': '2',
          'pageSize': '25',
        }),
      );
    });

    test('PaginatedHistoryResponse<ChecklistHistoryRow> round-trips JSON', () {
      final response = PaginatedHistoryResponse<ChecklistHistoryRow>(
        items: <ChecklistHistoryRow>[
          ChecklistHistoryRow(
            runId: 'run-1',
            scheduledDate: '2026-12-23',
            templateId: 'tpl-1',
            templateTitle: 'Opening Kitchen',
            status: ChecklistRunStatus.completedLate,
            dueAtUtc: DateTime.utc(2026, 12, 23, 14),
            completedAtUtc: DateTime.utc(2026, 12, 23, 14, 18),
            latenessMinutes: 18,
            completedItemCount: 5,
            totalItemCount: 5,
            contributingStaffNames: const <String>['Maya Prep', 'Sam Cook'],
            outOfRangeCount: 1,
          ),
        ],
        page: 1,
        pageSize: 50,
        totalCount: 1,
        hasNextPage: false,
        fromDate: '2026-11-25',
        toDate: '2026-12-24',
        bistroTimezone: 'America/Winnipeg',
      );

      final roundTripped =
          PaginatedHistoryResponse<ChecklistHistoryRow>.fromJson(
        response.toJson((item) => item.toJson()),
        ChecklistHistoryRow.fromJson,
      );
      expect(roundTripped, equals(response));
    });

    test('PaginatedHistoryResponse<TripHistoryRow> round-trips JSON', () {
      final response = PaginatedHistoryResponse<TripHistoryRow>(
        items: <TripHistoryRow>[
          TripHistoryRow(
            tripId: 'trip-1',
            tripDate: '2026-12-23',
            vehicleId: 'veh-1',
            vehicleName: 'Catering Vehicle 1',
            vehicleLicensePlate: 'KTR-101',
            driverStaffId: 'drv-1',
            driverName: 'Alex Driver',
            purpose: TripPurpose.cateringDelivery,
            stage: TripStage.forceClosed,
            startOdometer: 10200,
            endOdometer: 10242,
            totalDistanceKm: 42,
            stopCount: 2,
            linkedOrderNumbers: const <String>['CO-1001', 'CO-1002'],
            conditionFlagCount: 1,
            forceCloseNote: 'Driver phone battery died before parking.',
            startedAtUtc: DateTime.utc(2026, 12, 23, 16),
            endedAtUtc: DateTime.utc(2026, 12, 23, 18, 15),
          ),
        ],
        page: 2,
        pageSize: 50,
        totalCount: 75,
        hasNextPage: false,
        fromDate: '2026-11-25',
        toDate: '2026-12-24',
        bistroTimezone: 'America/Winnipeg',
      );

      final roundTripped = PaginatedHistoryResponse<TripHistoryRow>.fromJson(
        response.toJson((item) => item.toJson()),
        TripHistoryRow.fromJson,
      );
      expect(roundTripped, equals(response));
    });

    test('PaginatedHistoryResponse<FulfillmentHistoryRow> round-trips JSON',
        () {
      final response = PaginatedHistoryResponse<FulfillmentHistoryRow>(
        items: <FulfillmentHistoryRow>[
          FulfillmentHistoryRow(
            orderId: 'ord-1',
            orderNumber: 'CO-1001',
            clientName: 'Acme Corp',
            fulfillmentType: FulfillmentType.delivery,
            status: CateringOrderStatus.delivered,
            handoffAtUtc: DateTime.utc(2026, 12, 23, 18),
            packedAtUtc: DateTime.utc(2026, 12, 23, 17, 10),
            loadedAtUtc: DateTime.utc(2026, 12, 23, 17, 30),
            deliveredAtUtc: DateTime.utc(2026, 12, 23, 18, 12),
            fulfillmentDeltaMinutes: 12,
            varianceCount: 2,
            openVarianceCount: 1,
            varianceSummary: '1 shorted, 1 substituted',
          ),
        ],
        page: 1,
        pageSize: 50,
        totalCount: 1,
        hasNextPage: false,
        fromDate: '2026-11-25',
        toDate: '2026-12-24',
        bistroTimezone: 'America/Winnipeg',
      );

      final roundTripped =
          PaginatedHistoryResponse<FulfillmentHistoryRow>.fromJson(
        response.toJson((item) => item.toJson()),
        FulfillmentHistoryRow.fromJson,
      );
      expect(roundTripped, equals(response));
    });
  });

  group('RFC 4180 CSV formatter with formula-injection escaping', () {
    test('quotes commas, quotes, and newlines per RFC 4180', () {
      expect(escapeCsvCell('plain'), 'plain');
      expect(escapeCsvCell('Acme, Inc.'), '"Acme, Inc."');
      expect(escapeCsvCell('Say "Hi"'), '"Say ""Hi"""');
      expect(escapeCsvCell('Line 1\nLine 2'), '"Line 1\nLine 2"');
    });

    test('prefixes cells starting with =, +, -, @ with single quote', () {
      expect(escapeCsvCell('=CMD()'), "'=CMD()");
      expect(escapeCsvCell('+1-204-555-0100'), "'+1-204-555-0100");
      expect(escapeCsvCell('-12'), "'-12");
      expect(escapeCsvCell('@SUM(A1:A2)'), "'@SUM(A1:A2)");
      expect(escapeCsvCell('=1+1, "evil"'), '"\'=1+1, ""evil"""');
    });

    test('formats full RFC 4180 document with CRLF line endings', () {
      final csv = formatCsvDocument(
        headers: const <String>['Order #', 'Client', 'Delta'],
        rows: const <List<String>>[
          <String>['CO-1001', 'Acme, Inc.', '-5'],
          <String>['CO-1002', '=HYPERLINK("http://bad")', '+12'],
        ],
      );
      expect(
        csv,
        'Order #,Client,Delta\r\n'
        'CO-1001,"Acme, Inc.",\'-5\r\n'
        'CO-1002,"\'=HYPERLINK(""http://bad"")",\'+12\r\n',
      );
    });
  });
}
