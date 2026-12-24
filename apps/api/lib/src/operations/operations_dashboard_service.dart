import 'package:kitchen_hero_api/src/checklists/checklist_run_service.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

/// Aggregates live operational health for the Manager/Admin **Operations
/// Dashboard** across **Checklist Runs**, today's **Catering Order** pipeline,
/// active **Vehicles** & live **Trips**, and all unresolved **Variances** and
/// **Condition Reports**.
class OperationsDashboardService {
  OperationsDashboardService({
    required Pool<void> pool,
    required ChecklistRunService checklistRunService,
    Clock? clock,
  })  : _pool = pool,
        _checklistRunService = checklistRunService,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final ChecklistRunService _checklistRunService;
  final Clock _clock;

  Future<OperationsDashboardSnapshot> getDashboardSnapshot() async {
    final nowUtc = _clock().toUtc();

    final bistroWindow = await _pool.run((session) async {
      final rows = await session.execute(
        Sql.named('''
          SELECT
            bistro_timezone,
            TO_CHAR(
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE,
              'YYYY-MM-DD'
            ) AS today_date,
            TO_CHAR(
              ((@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE + 1),
              'YYYY-MM-DD'
            ) AS tomorrow_date
          FROM bistro_settings
          WHERE id = 1
        '''),
        parameters: <String, Object?>{'nowUtc': nowUtc},
      );
      final row = rows.single;
      return (
        bistroTimezone: row[0]! as String,
        todayDate: row[1]! as String,
        tomorrowDate: row[2]! as String,
      );
    });

    final runs = await _checklistRunService.listRunsForDashboard(
      todayDate: bistroWindow.todayDate,
    );

    var openCount = 0;
    var overdueCount = 0;
    var completedCount = 0;
    var completedLateCount = 0;
    var carryoverOverdueCount = 0;

    for (final run in runs) {
      switch (run.status) {
        case ChecklistRunStatus.open:
          openCount += 1;
        case ChecklistRunStatus.overdue:
          overdueCount += 1;
          if (run.scheduledDate.compareTo(bistroWindow.todayDate) < 0) {
            carryoverOverdueCount += 1;
          }
        case ChecklistRunStatus.completed:
          completedCount += 1;
        case ChecklistRunStatus.completedLate:
          completedLateCount += 1;
      }
    }

    final checklists = DashboardChecklistsSection(
      openCount: openCount,
      overdueCount: overdueCount,
      completedCount: completedCount,
      completedLateCount: completedLateCount,
      carryoverOverdueCount: carryoverOverdueCount,
      runs: runs,
    );

    final (cateringPipeline, fleet, attentionQueue) = await _pool.run(
      (session) async {
        final pipeline = await _loadCateringPipeline(
          session,
          bistroTimezone: bistroWindow.bistroTimezone,
          todayDate: bistroWindow.todayDate,
          tomorrowDate: bistroWindow.tomorrowDate,
        );
        final activeFleet = await _loadActiveFleet(session);
        final attention = await _loadAttentionQueue(session);
        return (pipeline, activeFleet, attention);
      },
    );

    return OperationsDashboardSnapshot(
      bistroTimezone: bistroWindow.bistroTimezone,
      todayDate: bistroWindow.todayDate,
      tomorrowDate: bistroWindow.tomorrowDate,
      generatedAtUtc: nowUtc,
      checklists: checklists,
      cateringPipeline: cateringPipeline,
      fleet: fleet,
      attentionQueue: attentionQueue,
    );
  }

  Future<DashboardCateringPipelineSection> _loadCateringPipeline(
    Session session, {
    required String bistroTimezone,
    required String todayDate,
    required String tomorrowDate,
  }) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT
          COUNT(*) FILTER (
            WHERE (o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = @todayDate::DATE
              AND o.status IN ('scheduled', 'in_prep')
          )::INT AS prepping_count,
          COUNT(*) FILTER (
            WHERE (o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = @todayDate::DATE
              AND o.status = 'packed'
          )::INT AS packed_count,
          COUNT(*) FILTER (
            WHERE (o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = @todayDate::DATE
              AND o.status = 'loaded'
          )::INT AS loaded_count,
          COUNT(*) FILTER (
            WHERE (o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = @todayDate::DATE
              AND o.status IN ('delivered', 'picked_up')
          )::INT AS completed_count,
          COUNT(*) FILTER (
            WHERE (o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = @todayDate::DATE
              AND o.status = 'cancelled'
          )::INT AS cancelled_count,
          COUNT(*) FILTER (
            WHERE (o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = @tomorrowDate::DATE
              AND o.status NOT IN ('draft', 'cancelled')
          )::INT AS tomorrow_advance_prep_count
        FROM catering_orders o
        WHERE o.handoff_at >= (
                @todayDate::DATE::TIMESTAMP AT TIME ZONE @bistroTimezone
              )
          AND o.handoff_at < (
                (@tomorrowDate::DATE + 1)::TIMESTAMP AT TIME ZONE @bistroTimezone
              )
      '''),
      parameters: <String, Object?>{
        'bistroTimezone': bistroTimezone,
        'todayDate': todayDate,
        'tomorrowDate': tomorrowDate,
      },
    );
    final row = rows.single;
    return DashboardCateringPipelineSection(
      preppingCount: row[0]! as int,
      packedCount: row[1]! as int,
      loadedCount: row[2]! as int,
      completedCount: row[3]! as int,
      cancelledCount: row[4]! as int,
      tomorrowAdvancePrepCount: row[5]! as int,
    );
  }

  Future<List<DashboardVehicleStatus>> _loadActiveFleet(Session session) async {
    final rows = await session.execute('''
      SELECT
        v.id,
        v.name,
        v.license_plate,
        v.status,
        v.current_odometer,
        (
          SELECT COUNT(*)::INT
          FROM condition_reports cr
          WHERE cr.asset_type = 'vehicle'
            AND cr.asset_id = v.id
            AND cr.severity = 'unsafe_do_not_use'
            AND cr.status IN ('open', 'acknowledged')
        ) AS open_unsafe_report_count,
        t.id AS trip_id,
        t.stage AS trip_stage,
        t.purpose AS trip_purpose,
        t.purpose_note AS trip_purpose_note,
        t.driver_staff_id AS trip_driver_staff_id,
        driver.display_name AS trip_driver_name,
        (
          SELECT COUNT(*)::INT
          FROM trip_stops ts
          WHERE ts.trip_id = t.id
            AND ts.stage = 'completed'
        ) AS completed_stop_count,
        (
          SELECT COUNT(*)::INT
          FROM trip_stops ts
          WHERE ts.trip_id = t.id
        ) AS total_stop_count,
        CASE
          WHEN t.id IS NULL THEN NULL
          ELSE GREATEST(
            COALESCE(
              (SELECT MAX(ts.completed_at) FROM trip_stops ts WHERE ts.trip_id = t.id),
              t.updated_at
            ),
            COALESCE(
              (SELECT MAX(ts.arrived_at) FROM trip_stops ts WHERE ts.trip_id = t.id),
              t.updated_at
            ),
            COALESCE(t.returned_at, t.updated_at),
            COALESCE(t.started_at, t.updated_at),
            t.updated_at
          )
        END AS last_check_in_at
      FROM vehicles v
      LEFT JOIN trips t
        ON t.vehicle_id = v.id
        AND t.stage IN ('en_route', 'on_non_delivery_trip', 'returning')
      LEFT JOIN staff_members driver
        ON driver.id = t.driver_staff_id
      WHERE v.is_active = TRUE
      ORDER BY LOWER(v.name) ASC, v.id ASC
    ''');

    return rows.map((row) {
      final tripId = row[6] as String?;
      final activeTrip = tripId == null
          ? null
          : DashboardActiveTripSummary(
              tripId: tripId,
              stage: TripStage.fromWireValue(row[7]! as String),
              purpose: TripPurpose.fromWireValue(row[8]! as String),
              purposeNote: row[9] as String?,
              driverStaffId: row[10]! as String,
              driverName: row[11]! as String,
              completedStopCount: (row[12] as int?) ?? 0,
              totalStopCount: (row[13] as int?) ?? 0,
              lastCheckInAtUtc: (row[14]! as DateTime).toUtc(),
            );

      return DashboardVehicleStatus(
        vehicleId: row[0]! as String,
        name: row[1]! as String,
        licensePlate: row[2]! as String,
        status: VehicleStatus.fromWireValue(row[3]! as String),
        currentOdometer: row[4]! as int,
        openUnsafeReportCount: row[5]! as int,
        activeTrip: activeTrip,
      );
    }).toList(growable: false);
  }

  Future<List<DashboardAttentionItem>> _loadAttentionQueue(
    Session session,
  ) async {
    final varianceRows = await session.execute('''
      SELECT
        v.id,
        v.catering_order_id,
        o.order_number,
        o.client_name,
        v.pack_item_id,
        v.handoff_id,
        pi.component_name,
        v.variance_type,
        v.reason,
        v.substitution_note,
        v.staff_member_id,
        actor.display_name AS staff_member_name,
        v.station_id,
        v.status,
        v.resolved_by_staff_id,
        resolver.display_name AS resolved_by_staff_name,
        v.resolved_at,
        v.resolution_note,
        v.created_at,
        v.updated_at
      FROM variances v
      JOIN catering_orders o ON o.id = v.catering_order_id
      LEFT JOIN pack_items pi ON pi.id = v.pack_item_id
      LEFT JOIN staff_members actor ON actor.id = v.staff_member_id
      LEFT JOIN staff_members resolver ON resolver.id = v.resolved_by_staff_id
      WHERE v.status IN ('open', 'acknowledged')
    ''');

    final reportRows = await session.execute('''
      SELECT
        cr.id,
        cr.asset_type,
        cr.asset_id,
        CASE
          WHEN cr.asset_type = 'vehicle' AND v.id IS NOT NULL
            THEN v.name || ' (' || v.license_plate || ')'
          ELSE NULL
        END AS asset_label,
        cr.trip_id,
        cr.check_phase,
        cr.reported_by_staff_id,
        reporter.display_name AS reported_by_staff_name,
        cr.severity,
        cr.description,
        cr.photo_media_id,
        cr.status,
        cr.acknowledged_by_staff_id,
        acker.display_name AS acknowledged_by_staff_name,
        cr.acknowledged_at,
        cr.resolved_by_staff_id,
        resolver.display_name AS resolved_by_staff_name,
        cr.resolved_at,
        cr.resolution_note,
        cr.created_at,
        cr.updated_at,
        v.status AS vehicle_status,
        CASE
          WHEN cr.asset_type = 'vehicle' AND v.id IS NOT NULL THEN (
            SELECT COUNT(*)::INT
            FROM condition_reports cr2
            WHERE cr2.asset_type = 'vehicle'
              AND cr2.asset_id = v.id
              AND cr2.severity = 'unsafe_do_not_use'
              AND cr2.status IN ('open', 'acknowledged')
          )
          ELSE 0
        END AS vehicle_open_unsafe_report_count
      FROM condition_reports cr
      LEFT JOIN vehicles v
        ON cr.asset_type = 'vehicle' AND v.id = cr.asset_id
      LEFT JOIN staff_members reporter
        ON reporter.id = cr.reported_by_staff_id
      LEFT JOIN staff_members acker
        ON acker.id = cr.acknowledged_by_staff_id
      LEFT JOIN staff_members resolver
        ON resolver.id = cr.resolved_by_staff_id
      WHERE cr.status IN ('open', 'acknowledged')
    ''');

    final items = <DashboardAttentionItem>[
      for (final row in varianceRows)
        DashboardVarianceAttentionItem(
          cateringOrderId: row[1]! as String,
          orderNumber: row[2]! as String,
          clientName: row[3]! as String,
          variance: CateringVariance(
            id: row[0]! as String,
            cateringOrderId: row[1]! as String,
            packItemId: row[4] as String?,
            handoffId: row[5] as String?,
            packItemComponentName: row[6] as String?,
            varianceType: VarianceType.fromWireValue(row[7]! as String),
            reason: row[8]! as String,
            substitutionNote: row[9] as String?,
            staffMemberId: row[10] as String?,
            staffMemberName: row[11] as String?,
            stationId: row[12] as String?,
            status: VarianceStatus.fromWireValue(row[13]! as String),
            resolvedByStaffId: row[14] as String?,
            resolvedByStaffName: row[15] as String?,
            resolvedAtUtc: (row[16] as DateTime?)?.toUtc(),
            resolutionNote: row[17] as String?,
            createdAtUtc: (row[18]! as DateTime).toUtc(),
            updatedAtUtc: (row[19]! as DateTime).toUtc(),
          ),
        ),
      for (final row in reportRows)
        DashboardConditionReportAttentionItem(
          conditionReport: ConditionReport(
            id: row[0]! as String,
            assetType: ConditionReportAssetType.fromWireValue(
              row[1]! as String,
            ),
            assetId: row[2]! as String,
            assetLabel: row[3] as String?,
            tripId: row[4] as String?,
            checkPhase: ConditionReportCheckPhase.fromWireValue(
              row[5]! as String,
            ),
            reportedByStaffId: row[6]! as String,
            reportedByStaffName: row[7] as String?,
            severity: ConditionReportSeverity.fromWireValue(row[8]! as String),
            description: row[9]! as String,
            photoMediaId: row[10] as String?,
            photoDownloadUrl:
                row[10] == null ? null : mediaContentPath(row[10]! as String),
            status: ConditionReportStatus.fromWireValue(row[11]! as String),
            acknowledgedByStaffId: row[12] as String?,
            acknowledgedByStaffName: row[13] as String?,
            acknowledgedAtUtc: (row[14] as DateTime?)?.toUtc(),
            resolvedByStaffId: row[15] as String?,
            resolvedByStaffName: row[16] as String?,
            resolvedAtUtc: (row[17] as DateTime?)?.toUtc(),
            resolutionNote: row[18] as String?,
            createdAtUtc: (row[19]! as DateTime).toUtc(),
            updatedAtUtc: (row[20]! as DateTime).toUtc(),
          ),
          vehicleStatus: row[21] == null
              ? null
              : VehicleStatus.fromWireValue(row[21]! as String),
          vehicleOpenUnsafeReportCount: (row[22] as int?) ?? 0,
        ),
    ]..sort(compareDashboardAttentionItems);

    return items;
  }
}
