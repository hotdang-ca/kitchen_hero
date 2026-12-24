import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/http/api_http_exception.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Domain exception for invalid History filter parameters or CSV row-limit
/// rejections.
class HistoryException implements ApiHttpException {
  const HistoryException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details,
  });

  factory HistoryException.validation(String message) => HistoryException(
        statusCode: 400,
        code: ApiErrorCodes.validationError,
        message: message,
      );

  factory HistoryException.rowLimitExceeded({
    required int totalCount,
    required int maxRows,
  }) =>
      HistoryException(
        statusCode: 422,
        code: ApiErrorCodes.exportRowLimitExceeded,
        message: 'CSV export exceeds the $maxRows-row limit '
            '($totalCount matching rows). Please narrow your date range or '
            'filters and try again.',
        details: <String, Object?>{
          'totalCount': totalCount,
          'maxRows': maxRows,
        },
      );

  @override
  final int statusCode;

  @override
  final String code;

  @override
  final String message;

  @override
  final Map<String, Object?>? details;
}

/// Server-side query and RFC 4180 CSV export service for Manager/Admin
/// operational **History** tables (**Checklists**, **Trips & Mileage**, and
/// **Fulfillment & Variances**).
class HistoryService {
  HistoryService({
    required Pool<void> pool,
    Clock? clock,
    int maxCsvRows = maxHistoryCsvRows,
  })  : _pool = pool,
        _clock = clock ?? systemClock,
        _maxCsvRows = maxCsvRows;

  final Pool<void> _pool;
  final Clock _clock;
  final int _maxCsvRows;

  // ---------------------------------------------------------------------------
  // Checklists History
  // ---------------------------------------------------------------------------

  Future<PaginatedHistoryResponse<ChecklistHistoryRow>> getChecklistHistory(
    ChecklistHistoryFilter filter,
  ) async {
    _validatePagination(filter.page, filter.pageSize);
    _validateOptionalUuid(filter.templateId, 'templateId');
    final nowUtc = _clock().toUtc();

    return _pool.run((session) async {
      final window = await _resolveDateWindow(
        session,
        nowUtc: nowUtc,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
      );

      final where = <String>[
        'r.scheduled_date >= @fromDate::DATE',
        'r.scheduled_date <= @toDate::DATE',
      ];
      final whereParams = <String, Object?>{
        'fromDate': window.fromDate,
        'toDate': window.toDate,
      };
      if (filter.templateId != null && filter.templateId!.trim().isNotEmpty) {
        where.add('r.template_id = @templateId::UUID');
        whereParams['templateId'] = filter.templateId!.trim();
      }
      if (filter.status != null) {
        where.add('r.status = @status');
        whereParams['status'] = filter.status!.wireValue;
      }
      final whereSql = where.join(' AND ');

      final countRows = await session.execute(
        Sql.named('SELECT COUNT(*)::INT FROM checklist_runs r WHERE $whereSql'),
        parameters: whereParams,
      );
      final totalCount = countRows.single[0]! as int;

      final offset = (filter.page - 1) * filter.pageSize;
      final rows = await session.execute(
        Sql.named('''
          SELECT
            r.id,
            TO_CHAR(r.scheduled_date, 'YYYY-MM-DD') AS scheduled_date,
            r.template_id,
            r.title,
            r.status,
            r.due_at,
            r.completed_at,
            CASE
              WHEN r.due_at IS NULL THEN NULL
              WHEN r.completed_at IS NOT NULL THEN
                GREATEST(
                  0,
                  FLOOR(EXTRACT(EPOCH FROM (r.completed_at - r.due_at)) / 60)
                )::INT
              WHEN r.status = 'overdue' THEN
                GREATEST(
                  0,
                  FLOOR(
                    EXTRACT(EPOCH FROM (@nowUtc::TIMESTAMPTZ - r.due_at)) / 60
                  )
                )::INT
              ELSE 0
            END AS lateness_minutes,
            (
              SELECT COUNT(*)::INT
              FROM checklist_run_items i
              WHERE i.run_id = r.id AND i.state <> 'pending'
            ) AS completed_item_count,
            (
              SELECT COUNT(*)::INT
              FROM checklist_run_items i
              WHERE i.run_id = r.id
            ) AS total_item_count,
            COALESCE(
              (
                SELECT ARRAY_AGG(DISTINCT sm.display_name ORDER BY sm.display_name)
                FROM checklist_run_items i
                JOIN staff_members sm ON sm.id = i.updated_by_staff_member_id
                WHERE i.run_id = r.id
              ),
              ARRAY[]::TEXT[]
            ) AS contributing_staff_names,
            (
              SELECT COUNT(*)::INT
              FROM checklist_run_items i
              WHERE i.run_id = r.id AND i.is_out_of_range = TRUE
            ) AS out_of_range_count
          FROM checklist_runs r
          WHERE $whereSql
          ORDER BY r.scheduled_date DESC, r.due_at DESC NULLS LAST,
            r.created_at DESC, r.id DESC
          LIMIT @limit OFFSET @offset
        '''),
        parameters: <String, Object?>{
          ...whereParams,
          'nowUtc': nowUtc,
          'limit': filter.pageSize,
          'offset': offset,
        },
      );

      final items = rows.map(_mapChecklistRow).toList(growable: false);
      return PaginatedHistoryResponse<ChecklistHistoryRow>(
        items: items,
        page: filter.page,
        pageSize: filter.pageSize,
        totalCount: totalCount,
        hasNextPage: offset + items.length < totalCount,
        fromDate: window.fromDate,
        toDate: window.toDate,
        bistroTimezone: window.bistroTimezone,
      );
    });
  }

  Future<CsvExportResult> exportChecklistHistoryCsv(
    ChecklistHistoryFilter filter,
  ) async {
    _validateOptionalUuid(filter.templateId, 'templateId');
    final nowUtc = _clock().toUtc();

    return _pool.run((session) async {
      final window = await _resolveDateWindow(
        session,
        nowUtc: nowUtc,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
      );

      final where = <String>[
        'r.scheduled_date >= @fromDate::DATE',
        'r.scheduled_date <= @toDate::DATE',
      ];
      final whereParams = <String, Object?>{
        'fromDate': window.fromDate,
        'toDate': window.toDate,
      };
      if (filter.templateId != null && filter.templateId!.trim().isNotEmpty) {
        where.add('r.template_id = @templateId::UUID');
        whereParams['templateId'] = filter.templateId!.trim();
      }
      if (filter.status != null) {
        where.add('r.status = @status');
        whereParams['status'] = filter.status!.wireValue;
      }
      final whereSql = where.join(' AND ');

      final countRows = await session.execute(
        Sql.named('SELECT COUNT(*)::INT FROM checklist_runs r WHERE $whereSql'),
        parameters: whereParams,
      );
      final totalCount = countRows.single[0]! as int;
      if (totalCount > _maxCsvRows) {
        throw HistoryException.rowLimitExceeded(
          totalCount: totalCount,
          maxRows: _maxCsvRows,
        );
      }

      final rows = await session.execute(
        Sql.named('''
          SELECT
            TO_CHAR(r.scheduled_date, 'YYYY-MM-DD') AS scheduled_date,
            r.title,
            r.status,
            CASE
              WHEN r.due_at IS NULL THEN ''
              ELSE TO_CHAR(
                r.due_at AT TIME ZONE @bistroTimezone,
                'YYYY-MM-DD HH24:MI'
              )
            END AS due_local,
            CASE
              WHEN r.completed_at IS NULL THEN ''
              ELSE TO_CHAR(
                r.completed_at AT TIME ZONE @bistroTimezone,
                'YYYY-MM-DD HH24:MI'
              )
            END AS completed_local,
            CASE
              WHEN r.due_at IS NULL THEN NULL
              WHEN r.completed_at IS NOT NULL THEN
                GREATEST(
                  0,
                  FLOOR(EXTRACT(EPOCH FROM (r.completed_at - r.due_at)) / 60)
                )::INT
              WHEN r.status = 'overdue' THEN
                GREATEST(
                  0,
                  FLOOR(
                    EXTRACT(EPOCH FROM (@nowUtc::TIMESTAMPTZ - r.due_at)) / 60
                  )
                )::INT
              ELSE 0
            END AS lateness_minutes,
            (
              SELECT COUNT(*)::INT
              FROM checklist_run_items i
              WHERE i.run_id = r.id AND i.state <> 'pending'
            ) AS completed_item_count,
            (
              SELECT COUNT(*)::INT
              FROM checklist_run_items i
              WHERE i.run_id = r.id
            ) AS total_item_count,
            COALESCE(
              (
                SELECT ARRAY_AGG(DISTINCT sm.display_name ORDER BY sm.display_name)
                FROM checklist_run_items i
                JOIN staff_members sm ON sm.id = i.updated_by_staff_member_id
                WHERE i.run_id = r.id
              ),
              ARRAY[]::TEXT[]
            ) AS contributing_staff_names,
            (
              SELECT COUNT(*)::INT
              FROM checklist_run_items i
              WHERE i.run_id = r.id AND i.is_out_of_range = TRUE
            ) AS out_of_range_count
          FROM checklist_runs r
          WHERE $whereSql
          ORDER BY r.scheduled_date DESC, r.due_at DESC NULLS LAST,
            r.created_at DESC, r.id DESC
        '''),
        parameters: <String, Object?>{
          ...whereParams,
          'nowUtc': nowUtc,
          'bistroTimezone': window.bistroTimezone,
        },
      );

      final tz = window.bistroTimezone;
      final csv = formatCsvDocument(
        headers: <String>[
          'Date',
          'Checklist Template',
          'Status',
          'Due Time ($tz)',
          'Completed Time ($tz)',
          'Lateness (min)',
          'Completion',
          'Contributing Staff Members',
          'Out-of-Range Count',
        ],
        rows: rows.map((row) {
          final status = ChecklistRunStatus.fromWireValue(row[2]! as String);
          final lateness = row[5] as int?;
          final completedCount = row[6]! as int;
          final totalItems = row[7]! as int;
          final staffNames = _readStringList(row[8]);
          return <String>[
            row[0]! as String,
            row[1]! as String,
            status.displayName,
            row[3]! as String,
            row[4]! as String,
            if (lateness == null) '' else lateness.toString(),
            '$completedCount/$totalItems',
            staffNames.join('; '),
            (row[9]! as int).toString(),
          ];
        }),
      );

      return CsvExportResult(
        filename:
            'checklists-history-${window.fromDate}-to-${window.toDate}.csv',
        csvContent: csv,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Trips & Mileage History
  // ---------------------------------------------------------------------------

  Future<PaginatedHistoryResponse<TripHistoryRow>> getTripHistory(
    TripHistoryFilter filter,
  ) async {
    _validatePagination(filter.page, filter.pageSize);
    _validateOptionalUuid(filter.vehicleId, 'vehicleId');
    _validateOptionalUuid(filter.driverStaffId, 'driverStaffId');
    if (filter.stage != null && !historicalTripStages.contains(filter.stage)) {
      throw HistoryException.validation(
        'Trip history stage filter must be one of: '
        'parked, force_closed, cancelled.',
      );
    }
    final nowUtc = _clock().toUtc();

    return _pool.run((session) async {
      final window = await _resolveDateWindow(
        session,
        nowUtc: nowUtc,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
      );

      const tripDateFromClause =
          '(COALESCE(t.started_at, t.created_at) AT TIME ZONE '
          '@bistroTimezone)::DATE >= @fromDate::DATE';
      const tripDateToClause =
          '(COALESCE(t.started_at, t.created_at) AT TIME ZONE '
          '@bistroTimezone)::DATE <= @toDate::DATE';
      final where = <String>[tripDateFromClause, tripDateToClause];
      final params = <String, Object?>{
        'bistroTimezone': window.bistroTimezone,
        'fromDate': window.fromDate,
        'toDate': window.toDate,
      };
      if (filter.stage != null) {
        where.add('t.stage = @stage');
        params['stage'] = filter.stage!.wireValue;
      } else {
        where.add("t.stage IN ('parked', 'force_closed', 'cancelled')");
      }
      if (filter.vehicleId != null && filter.vehicleId!.trim().isNotEmpty) {
        where.add('t.vehicle_id = @vehicleId::UUID');
        params['vehicleId'] = filter.vehicleId!.trim();
      }
      if (filter.driverStaffId != null &&
          filter.driverStaffId!.trim().isNotEmpty) {
        where.add('t.driver_staff_id = @driverStaffId::UUID');
        params['driverStaffId'] = filter.driverStaffId!.trim();
      }
      if (filter.purpose != null) {
        where.add('t.purpose = @purpose');
        params['purpose'] = filter.purpose!.wireValue;
      }
      final whereSql = where.join(' AND ');

      final countRows = await session.execute(
        Sql.named('SELECT COUNT(*)::INT FROM trips t WHERE $whereSql'),
        parameters: params,
      );
      final totalCount = countRows.single[0]! as int;

      final offset = (filter.page - 1) * filter.pageSize;
      final rows = await session.execute(
        Sql.named('''
          SELECT
            t.id,
            TO_CHAR(
              (COALESCE(t.started_at, t.created_at) AT TIME ZONE
                @bistroTimezone)::DATE,
              'YYYY-MM-DD'
            ) AS trip_date,
            t.vehicle_id,
            v.name AS vehicle_name,
            v.license_plate AS vehicle_license_plate,
            t.driver_staff_id,
            driver.display_name AS driver_name,
            t.purpose,
            t.purpose_note,
            t.stage,
            t.start_odometer,
            t.end_odometer,
            CASE
              WHEN t.start_odometer IS NOT NULL
                AND t.end_odometer IS NOT NULL
                AND t.end_odometer >= t.start_odometer
                THEN (t.end_odometer - t.start_odometer)::INT
              ELSE NULL
            END AS total_distance_km,
            (
              SELECT COUNT(*)::INT
              FROM trip_stops ts
              WHERE ts.trip_id = t.id
            ) AS stop_count,
            COALESCE(
              (
                SELECT ARRAY_AGG(DISTINCT o.order_number ORDER BY o.order_number)
                FROM trip_stops ts
                JOIN trip_stop_orders tso ON tso.trip_stop_id = ts.id
                JOIN catering_orders o ON o.id = tso.catering_order_id
                WHERE ts.trip_id = t.id
              ),
              ARRAY[]::TEXT[]
            ) AS linked_order_numbers,
            (
              SELECT COUNT(*)::INT
              FROM condition_reports cr
              WHERE cr.trip_id = t.id
            ) AS condition_flag_count,
            t.force_close_note,
            t.started_at,
            COALESCE(t.parked_at, t.force_closed_at) AS ended_at
          FROM trips t
          JOIN vehicles v ON v.id = t.vehicle_id
          JOIN staff_members driver ON driver.id = t.driver_staff_id
          WHERE $whereSql
          ORDER BY COALESCE(t.started_at, t.created_at) DESC, t.id DESC
          LIMIT @limit OFFSET @offset
        '''),
        parameters: <String, Object?>{
          ...params,
          'limit': filter.pageSize,
          'offset': offset,
        },
      );

      final items = rows.map(_mapTripRow).toList(growable: false);
      return PaginatedHistoryResponse<TripHistoryRow>(
        items: items,
        page: filter.page,
        pageSize: filter.pageSize,
        totalCount: totalCount,
        hasNextPage: offset + items.length < totalCount,
        fromDate: window.fromDate,
        toDate: window.toDate,
        bistroTimezone: window.bistroTimezone,
      );
    });
  }

  Future<CsvExportResult> exportTripHistoryCsv(
    TripHistoryFilter filter,
  ) async {
    _validateOptionalUuid(filter.vehicleId, 'vehicleId');
    _validateOptionalUuid(filter.driverStaffId, 'driverStaffId');
    if (filter.stage != null && !historicalTripStages.contains(filter.stage)) {
      throw HistoryException.validation(
        'Trip history stage filter must be one of: '
        'parked, force_closed, cancelled.',
      );
    }
    final nowUtc = _clock().toUtc();

    return _pool.run((session) async {
      final window = await _resolveDateWindow(
        session,
        nowUtc: nowUtc,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
      );

      const tripDateFromClause =
          '(COALESCE(t.started_at, t.created_at) AT TIME ZONE '
          '@bistroTimezone)::DATE >= @fromDate::DATE';
      const tripDateToClause =
          '(COALESCE(t.started_at, t.created_at) AT TIME ZONE '
          '@bistroTimezone)::DATE <= @toDate::DATE';
      final where = <String>[tripDateFromClause, tripDateToClause];
      final params = <String, Object?>{
        'bistroTimezone': window.bistroTimezone,
        'fromDate': window.fromDate,
        'toDate': window.toDate,
      };
      if (filter.stage != null) {
        where.add('t.stage = @stage');
        params['stage'] = filter.stage!.wireValue;
      } else {
        where.add("t.stage IN ('parked', 'force_closed', 'cancelled')");
      }
      if (filter.vehicleId != null && filter.vehicleId!.trim().isNotEmpty) {
        where.add('t.vehicle_id = @vehicleId::UUID');
        params['vehicleId'] = filter.vehicleId!.trim();
      }
      if (filter.driverStaffId != null &&
          filter.driverStaffId!.trim().isNotEmpty) {
        where.add('t.driver_staff_id = @driverStaffId::UUID');
        params['driverStaffId'] = filter.driverStaffId!.trim();
      }
      if (filter.purpose != null) {
        where.add('t.purpose = @purpose');
        params['purpose'] = filter.purpose!.wireValue;
      }
      final whereSql = where.join(' AND ');

      final countRows = await session.execute(
        Sql.named('SELECT COUNT(*)::INT FROM trips t WHERE $whereSql'),
        parameters: params,
      );
      final totalCount = countRows.single[0]! as int;
      if (totalCount > _maxCsvRows) {
        throw HistoryException.rowLimitExceeded(
          totalCount: totalCount,
          maxRows: _maxCsvRows,
        );
      }

      final rows = await session.execute(
        Sql.named('''
          SELECT
            TO_CHAR(
              (COALESCE(t.started_at, t.created_at) AT TIME ZONE
                @bistroTimezone)::DATE,
              'YYYY-MM-DD'
            ) AS trip_date,
            v.name AS vehicle_name,
            v.license_plate AS vehicle_license_plate,
            driver.display_name AS driver_name,
            t.purpose,
            t.stage,
            t.start_odometer,
            t.end_odometer,
            CASE
              WHEN t.start_odometer IS NOT NULL
                AND t.end_odometer IS NOT NULL
                AND t.end_odometer >= t.start_odometer
                THEN (t.end_odometer - t.start_odometer)::INT
              ELSE NULL
            END AS total_distance_km,
            (
              SELECT COUNT(*)::INT
              FROM trip_stops ts
              WHERE ts.trip_id = t.id
            ) AS stop_count,
            COALESCE(
              (
                SELECT ARRAY_AGG(DISTINCT o.order_number ORDER BY o.order_number)
                FROM trip_stops ts
                JOIN trip_stop_orders tso ON tso.trip_stop_id = ts.id
                JOIN catering_orders o ON o.id = tso.catering_order_id
                WHERE ts.trip_id = t.id
              ),
              ARRAY[]::TEXT[]
            ) AS linked_order_numbers,
            (
              SELECT COUNT(*)::INT
              FROM condition_reports cr
              WHERE cr.trip_id = t.id
            ) AS condition_flag_count,
            COALESCE(t.force_close_note, '') AS force_close_note,
            CASE
              WHEN t.started_at IS NULL THEN ''
              ELSE TO_CHAR(
                t.started_at AT TIME ZONE @bistroTimezone,
                'YYYY-MM-DD HH24:MI'
              )
            END AS started_local,
            CASE
              WHEN COALESCE(t.parked_at, t.force_closed_at) IS NULL THEN ''
              ELSE TO_CHAR(
                COALESCE(t.parked_at, t.force_closed_at)
                  AT TIME ZONE @bistroTimezone,
                'YYYY-MM-DD HH24:MI'
              )
            END AS ended_local
          FROM trips t
          JOIN vehicles v ON v.id = t.vehicle_id
          JOIN staff_members driver ON driver.id = t.driver_staff_id
          WHERE $whereSql
          ORDER BY COALESCE(t.started_at, t.created_at) DESC, t.id DESC
        '''),
        parameters: params,
      );

      final tz = window.bistroTimezone;
      final csv = formatCsvDocument(
        headers: <String>[
          'Date',
          'Vehicle',
          'License Plate',
          'Driver',
          'Trip Purpose',
          'Stage',
          'Start Odometer (km)',
          'End Odometer (km)',
          'Total Distance (km)',
          'Stop Count',
          'Linked Orders',
          'Condition Flags',
          'Force-Close Note',
          'Started ($tz)',
          'Ended ($tz)',
        ],
        rows: rows.map((row) {
          final purpose = TripPurpose.fromWireValue(row[4]! as String);
          final stage = TripStage.fromWireValue(row[5]! as String);
          final orders = _readStringList(row[10]);
          return <String>[
            row[0]! as String,
            row[1]! as String,
            row[2]! as String,
            row[3]! as String,
            purpose.displayName,
            stage.displayName,
            if (row[6] == null) '' else (row[6]! as int).toString(),
            if (row[7] == null) '' else (row[7]! as int).toString(),
            if (row[8] == null) '' else (row[8]! as int).toString(),
            (row[9]! as int).toString(),
            orders.join('; '),
            (row[11]! as int).toString(),
            row[12]! as String,
            row[13]! as String,
            row[14]! as String,
          ];
        }),
      );

      return CsvExportResult(
        filename: 'trips-mileage-${window.fromDate}-to-${window.toDate}.csv',
        csvContent: csv,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Fulfillment & Variances History
  // ---------------------------------------------------------------------------

  Future<PaginatedHistoryResponse<FulfillmentHistoryRow>> getFulfillmentHistory(
    FulfillmentHistoryFilter filter,
  ) async {
    _validatePagination(filter.page, filter.pageSize);
    final nowUtc = _clock().toUtc();

    return _pool.run((session) async {
      final window = await _resolveDateWindow(
        session,
        nowUtc: nowUtc,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
      );

      final where = <String>[
        '(o.handoff_at AT TIME ZONE @bistroTimezone)::DATE >= @fromDate::DATE',
        '(o.handoff_at AT TIME ZONE @bistroTimezone)::DATE <= @toDate::DATE',
      ];
      final params = <String, Object?>{
        'bistroTimezone': window.bistroTimezone,
        'fromDate': window.fromDate,
        'toDate': window.toDate,
      };
      if (filter.status != null) {
        where.add('o.status = @status');
        params['status'] = filter.status!.wireValue;
      } else {
        where.add("o.status <> 'draft'");
      }
      if (filter.search != null && filter.search!.trim().isNotEmpty) {
        where.add(
          '(o.order_number ILIKE @searchPattern '
          'OR o.client_name ILIKE @searchPattern)',
        );
        params['searchPattern'] = '%${filter.search!.trim()}%';
      }
      if (filter.hasVariancesOnly) {
        where.add(
          'EXISTS (SELECT 1 FROM variances v WHERE v.catering_order_id = o.id)',
        );
      }
      final whereSql = where.join(' AND ');

      final countRows = await session.execute(
        Sql.named(
          'SELECT COUNT(*)::INT FROM catering_orders o WHERE $whereSql',
        ),
        parameters: params,
      );
      final totalCount = countRows.single[0]! as int;

      final offset = (filter.page - 1) * filter.pageSize;
      final rows = await session.execute(
        Sql.named('''
          SELECT
            o.id,
            o.order_number,
            o.client_name,
            o.fulfillment_type,
            o.status,
            o.handoff_at,
            o.packed_at,
            (
              SELECT MIN(h.occurred_at)
              FROM handoffs h
              WHERE h.catering_order_id = o.id
                AND h.handoff_type = 'driver_load'
            ) AS loaded_at,
            (
              SELECT MAX(ts.completed_at)
              FROM trip_stop_orders tso
              JOIN trip_stops ts ON ts.id = tso.trip_stop_id
              WHERE tso.catering_order_id = o.id
                AND ts.completed_at IS NOT NULL
            ) AS delivered_at,
            (
              SELECT MAX(h.occurred_at)
              FROM handoffs h
              WHERE h.catering_order_id = o.id
                AND h.handoff_type = 'client_pickup'
            ) AS picked_up_at,
            (
              SELECT COUNT(*)::INT
              FROM variances v
              WHERE v.catering_order_id = o.id
            ) AS variance_count,
            (
              SELECT COUNT(*)::INT
              FROM variances v
              WHERE v.catering_order_id = o.id
                AND v.status IN ('open', 'acknowledged')
            ) AS open_variance_count,
            (
              SELECT STRING_AGG(
                vt.cnt || ' ' || vt.variance_type,
                ', '
                ORDER BY vt.variance_type
              )
              FROM (
                SELECT v.variance_type, COUNT(*)::INT AS cnt
                FROM variances v
                WHERE v.catering_order_id = o.id
                GROUP BY v.variance_type
              ) vt
            ) AS variance_summary
          FROM catering_orders o
          WHERE $whereSql
          ORDER BY o.handoff_at DESC, o.id DESC
          LIMIT @limit OFFSET @offset
        '''),
        parameters: <String, Object?>{
          ...params,
          'limit': filter.pageSize,
          'offset': offset,
        },
      );

      final items = rows.map(_mapFulfillmentRow).toList(growable: false);
      return PaginatedHistoryResponse<FulfillmentHistoryRow>(
        items: items,
        page: filter.page,
        pageSize: filter.pageSize,
        totalCount: totalCount,
        hasNextPage: offset + items.length < totalCount,
        fromDate: window.fromDate,
        toDate: window.toDate,
        bistroTimezone: window.bistroTimezone,
      );
    });
  }

  Future<CsvExportResult> exportFulfillmentHistoryCsv(
    FulfillmentHistoryFilter filter,
  ) async {
    final nowUtc = _clock().toUtc();

    return _pool.run((session) async {
      final window = await _resolveDateWindow(
        session,
        nowUtc: nowUtc,
        fromDate: filter.fromDate,
        toDate: filter.toDate,
      );

      final where = <String>[
        '(o.handoff_at AT TIME ZONE @bistroTimezone)::DATE >= @fromDate::DATE',
        '(o.handoff_at AT TIME ZONE @bistroTimezone)::DATE <= @toDate::DATE',
      ];
      final params = <String, Object?>{
        'bistroTimezone': window.bistroTimezone,
        'fromDate': window.fromDate,
        'toDate': window.toDate,
      };
      if (filter.status != null) {
        where.add('o.status = @status');
        params['status'] = filter.status!.wireValue;
      } else {
        where.add("o.status <> 'draft'");
      }
      if (filter.search != null && filter.search!.trim().isNotEmpty) {
        where.add(
          '(o.order_number ILIKE @searchPattern '
          'OR o.client_name ILIKE @searchPattern)',
        );
        params['searchPattern'] = '%${filter.search!.trim()}%';
      }
      if (filter.hasVariancesOnly) {
        where.add(
          'EXISTS (SELECT 1 FROM variances v WHERE v.catering_order_id = o.id)',
        );
      }
      final whereSql = where.join(' AND ');

      final countRows = await session.execute(
        Sql.named(
          'SELECT COUNT(*)::INT FROM catering_orders o WHERE $whereSql',
        ),
        parameters: params,
      );
      final totalCount = countRows.single[0]! as int;
      if (totalCount > _maxCsvRows) {
        throw HistoryException.rowLimitExceeded(
          totalCount: totalCount,
          maxRows: _maxCsvRows,
        );
      }

      final rows = await session.execute(
        Sql.named('''
          SELECT
            o.order_number,
            o.client_name,
            o.fulfillment_type,
            o.status,
            o.handoff_at,
            TO_CHAR(
              o.handoff_at AT TIME ZONE @bistroTimezone,
              'YYYY-MM-DD HH24:MI'
            ) AS handoff_local,
            CASE
              WHEN o.packed_at IS NULL THEN ''
              ELSE TO_CHAR(
                o.packed_at AT TIME ZONE @bistroTimezone,
                'YYYY-MM-DD HH24:MI'
              )
            END AS packed_local,
            COALESCE(
              (
                SELECT TO_CHAR(
                  MIN(h.occurred_at) AT TIME ZONE @bistroTimezone,
                  'YYYY-MM-DD HH24:MI'
                )
                FROM handoffs h
                WHERE h.catering_order_id = o.id
                  AND h.handoff_type = 'driver_load'
              ),
              ''
            ) AS loaded_local,
            (
              SELECT MAX(ts.completed_at)
              FROM trip_stop_orders tso
              JOIN trip_stops ts ON ts.id = tso.trip_stop_id
              WHERE tso.catering_order_id = o.id
                AND ts.completed_at IS NOT NULL
            ) AS delivered_at,
            COALESCE(
              (
                SELECT TO_CHAR(
                  MAX(ts.completed_at) AT TIME ZONE @bistroTimezone,
                  'YYYY-MM-DD HH24:MI'
                )
                FROM trip_stop_orders tso
                JOIN trip_stops ts ON ts.id = tso.trip_stop_id
                WHERE tso.catering_order_id = o.id
                  AND ts.completed_at IS NOT NULL
              ),
              ''
            ) AS delivered_local,
            (
              SELECT MAX(h.occurred_at)
              FROM handoffs h
              WHERE h.catering_order_id = o.id
                AND h.handoff_type = 'client_pickup'
            ) AS picked_up_at,
            COALESCE(
              (
                SELECT TO_CHAR(
                  MAX(h.occurred_at) AT TIME ZONE @bistroTimezone,
                  'YYYY-MM-DD HH24:MI'
                )
                FROM handoffs h
                WHERE h.catering_order_id = o.id
                  AND h.handoff_type = 'client_pickup'
              ),
              ''
            ) AS picked_up_local,
            (
              SELECT COUNT(*)::INT
              FROM variances v
              WHERE v.catering_order_id = o.id
            ) AS variance_count,
            (
              SELECT COUNT(*)::INT
              FROM variances v
              WHERE v.catering_order_id = o.id
                AND v.status IN ('open', 'acknowledged')
            ) AS open_variance_count,
            COALESCE(
              (
                SELECT STRING_AGG(
                  vt.cnt || ' ' || vt.variance_type,
                  ', '
                  ORDER BY vt.variance_type
                )
                FROM (
                  SELECT v.variance_type, COUNT(*)::INT AS cnt
                  FROM variances v
                  WHERE v.catering_order_id = o.id
                  GROUP BY v.variance_type
                ) vt
              ),
              ''
            ) AS variance_summary
          FROM catering_orders o
          WHERE $whereSql
          ORDER BY o.handoff_at DESC, o.id DESC
        '''),
        parameters: params,
      );

      final tz = window.bistroTimezone;
      final csv = formatCsvDocument(
        headers: <String>[
          'Order #',
          'Client',
          'Fulfillment Type',
          'Status',
          'Scheduled Handoff ($tz)',
          'Packed ($tz)',
          'Loaded ($tz)',
          'Delivered ($tz)',
          'Picked Up ($tz)',
          'On-Time / Late Delta (min)',
          'Variance Count',
          'Open Variances',
          'Variance Summary',
        ],
        rows: rows.map((row) {
          final fulfillmentType =
              FulfillmentType.fromWireValue(row[2]! as String);
          final status = CateringOrderStatus.fromWireValue(row[3]! as String);
          final handoffAt = (row[4]! as DateTime).toUtc();
          final deliveredAt = (row[8] as DateTime?)?.toUtc();
          final pickedUpAt = (row[10] as DateTime?)?.toUtc();
          final actualCompletion = deliveredAt ?? pickedUpAt;
          final deltaMin = actualCompletion == null
              ? ''
              : actualCompletion.difference(handoffAt).inMinutes.toString();
          return <String>[
            row[0]! as String,
            row[1]! as String,
            fulfillmentType.displayName,
            status.displayName,
            row[5]! as String,
            row[6]! as String,
            row[7]! as String,
            row[9]! as String,
            row[11]! as String,
            deltaMin,
            (row[12]! as int).toString(),
            (row[13]! as int).toString(),
            row[14]! as String,
          ];
        }),
      );

      return CsvExportResult(
        filename:
            'fulfillment-variances-${window.fromDate}-to-${window.toDate}.csv',
        csvContent: csv,
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  Future<({String bistroTimezone, String fromDate, String toDate})>
      _resolveDateWindow(
    Session session, {
    required DateTime nowUtc,
    String? fromDate,
    String? toDate,
  }) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT
          bistro_timezone,
          TO_CHAR(
            (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE,
            'YYYY-MM-DD'
          ) AS today_date,
          TO_CHAR(
            ((@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE - @offsetDays::INT),
            'YYYY-MM-DD'
          ) AS default_from_date
        FROM bistro_settings
        WHERE id = 1
      '''),
      parameters: <String, Object?>{
        'nowUtc': nowUtc,
        'offsetDays': defaultHistoryWindowDays - 1,
      },
    );
    final row = rows.single;
    final bistroTimezone = row[0]! as String;
    final todayDate = row[1]! as String;
    final defaultFromDate = row[2]! as String;

    final normalizedTo = _normalizeDateParam(toDate, 'to');
    final resolvedFrom = _normalizeDateParam(fromDate, 'from') ??
        (normalizedTo == null
            ? defaultFromDate
            : _shiftDate(normalizedTo, -(defaultHistoryWindowDays - 1)));
    final resolvedTo = normalizedTo ?? todayDate;

    if (resolvedFrom.compareTo(resolvedTo) > 0) {
      throw HistoryException.validation(
        'Query parameter "from" ($resolvedFrom) must be on or before '
        '"to" ($resolvedTo).',
      );
    }

    return (
      bistroTimezone: bistroTimezone,
      fromDate: resolvedFrom,
      toDate: resolvedTo,
    );
  }

  String? _normalizeDateParam(String? raw, String fieldName) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (!_isoDatePattern.hasMatch(trimmed)) {
      throw HistoryException.validation(
        'Query parameter "$fieldName" must be formatted as YYYY-MM-DD.',
      );
    }
    final parsed = DateTime.tryParse('${trimmed}T00:00:00Z');
    if (parsed == null) {
      throw HistoryException.validation(
        'Query parameter "$fieldName" is not a valid calendar date.',
      );
    }
    final roundTripped = '${parsed.year.toString().padLeft(4, '0')}-'
        '${parsed.month.toString().padLeft(2, '0')}-'
        '${parsed.day.toString().padLeft(2, '0')}';
    if (roundTripped != trimmed) {
      throw HistoryException.validation(
        'Query parameter "$fieldName" is not a valid calendar date.',
      );
    }
    return trimmed;
  }

  String _shiftDate(String validIsoDate, int deltaDays) {
    final normalized = _normalizeDateParam(validIsoDate, 'to')!;
    final base = DateTime.parse('${normalized}T00:00:00Z');
    final shifted = base.add(Duration(days: deltaDays));
    return '${shifted.year.toString().padLeft(4, '0')}-'
        '${shifted.month.toString().padLeft(2, '0')}-'
        '${shifted.day.toString().padLeft(2, '0')}';
  }

  void _validatePagination(int page, int pageSize) {
    if (page < 1) {
      throw HistoryException.validation(
        'Query parameter "page" must be >= 1.',
      );
    }
    if (pageSize < 1 || pageSize > maxHistoryPageSize) {
      throw HistoryException.validation(
        'Query parameter "pageSize" must be between 1 and $maxHistoryPageSize.',
      );
    }
  }

  void _validateOptionalUuid(String? raw, String fieldName) {
    if (raw == null || raw.trim().isEmpty) return;
    if (!_uuidPattern.hasMatch(raw.trim())) {
      throw HistoryException.validation(
        'Query parameter "$fieldName" must be a valid UUID.',
      );
    }
  }

  ChecklistHistoryRow _mapChecklistRow(ResultRow row) {
    return ChecklistHistoryRow(
      runId: row[0]! as String,
      scheduledDate: row[1]! as String,
      templateId: row[2]! as String,
      templateTitle: row[3]! as String,
      status: ChecklistRunStatus.fromWireValue(row[4]! as String),
      dueAtUtc: (row[5] as DateTime?)?.toUtc(),
      completedAtUtc: (row[6] as DateTime?)?.toUtc(),
      latenessMinutes: row[7] as int?,
      completedItemCount: row[8]! as int,
      totalItemCount: row[9]! as int,
      contributingStaffNames: _readStringList(row[10]),
      outOfRangeCount: row[11]! as int,
    );
  }

  TripHistoryRow _mapTripRow(ResultRow row) {
    return TripHistoryRow(
      tripId: row[0]! as String,
      tripDate: row[1]! as String,
      vehicleId: row[2]! as String,
      vehicleName: row[3]! as String,
      vehicleLicensePlate: row[4]! as String,
      driverStaffId: row[5]! as String,
      driverName: row[6]! as String,
      purpose: TripPurpose.fromWireValue(row[7]! as String),
      purposeNote: row[8] as String?,
      stage: TripStage.fromWireValue(row[9]! as String),
      startOdometer: row[10] as int?,
      endOdometer: row[11] as int?,
      totalDistanceKm: row[12] as int?,
      stopCount: row[13]! as int,
      linkedOrderNumbers: _readStringList(row[14]),
      conditionFlagCount: row[15]! as int,
      forceCloseNote: row[16] as String?,
      startedAtUtc: (row[17] as DateTime?)?.toUtc(),
      endedAtUtc: (row[18] as DateTime?)?.toUtc(),
    );
  }

  FulfillmentHistoryRow _mapFulfillmentRow(ResultRow row) {
    final handoffAtUtc = (row[5]! as DateTime).toUtc();
    final packedAtUtc = (row[6] as DateTime?)?.toUtc();
    final loadedAtUtc = (row[7] as DateTime?)?.toUtc();
    final deliveredAtUtc = (row[8] as DateTime?)?.toUtc();
    final pickedUpAtUtc = (row[9] as DateTime?)?.toUtc();
    final actualCompletionUtc = deliveredAtUtc ?? pickedUpAtUtc;
    final deltaMinutes =
        actualCompletionUtc?.difference(handoffAtUtc).inMinutes;

    return FulfillmentHistoryRow(
      orderId: row[0]! as String,
      orderNumber: row[1]! as String,
      clientName: row[2]! as String,
      fulfillmentType: FulfillmentType.fromWireValue(row[3]! as String),
      status: CateringOrderStatus.fromWireValue(row[4]! as String),
      handoffAtUtc: handoffAtUtc,
      packedAtUtc: packedAtUtc,
      loadedAtUtc: loadedAtUtc,
      deliveredAtUtc: deliveredAtUtc,
      pickedUpAtUtc: pickedUpAtUtc,
      fulfillmentDeltaMinutes: deltaMinutes,
      varianceCount: row[10]! as int,
      openVarianceCount: row[11]! as int,
      varianceSummary: row[12] as String?,
    );
  }

  List<String> _readStringList(Object? raw) {
    if (raw is List) {
      return raw.whereType<String>().toList(growable: false);
    }
    return const <String>[];
  }
}
