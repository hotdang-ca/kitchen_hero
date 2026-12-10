import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_exceptions.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Result returned by [ChecklistRunService.runScheduledCatchUp].
class ChecklistCatchUpResult {
  const ChecklistCatchUpResult({
    required this.createdRuns,
    required this.overdueRuns,
  });

  final List<ChecklistRunSummary> createdRuns;
  final List<ChecklistRunSummary> overdueRuns;
}

/// Manages automated bistro-timezone **Checklist Run** generation, ad-hoc run
/// creation, `overdue` transitions, Role/Station visibility scoping, and
/// real-time `checklists` WebSocket broadcasts.
class ChecklistRunService {
  ChecklistRunService({
    required Pool<void> pool,
    required EventBroadcaster eventBroadcaster,
    Clock? clock,
  })  : _pool = pool,
        _eventBroadcaster = eventBroadcaster,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final EventBroadcaster _eventBroadcaster;
  final Clock _clock;

  /// Runs one idempotent catch-up sweep at the current clock instant:
  /// 1. Generates any due scheduled Checklist Runs for today's bistro local
  ///    date in `bistro_settings.bistro_timezone`.
  /// 2. Transitions any past-due `open` runs (scheduled or deadline-bearing
  ///    ad-hoc) to `overdue`.
  /// 3. Broadcasts `checklist.run_created` and `checklist.run_overdue` events
  ///    on `EventTopic.checklists` after database transactions commit.
  Future<ChecklistCatchUpResult> runScheduledCatchUp() async {
    final nowUtc = _clock().toUtc();

    final createdRuns = await _generateDueScheduledRuns(nowUtc);
    for (final run in createdRuns) {
      _publishRunEvent(RealtimeEventTypes.checklistRunCreated, run, nowUtc);
    }

    final overdueRuns = await _sweepOverdueRuns(nowUtc);
    for (final run in overdueRuns) {
      _publishRunEvent(RealtimeEventTypes.checklistRunOverdue, run, nowUtc);
    }

    return ChecklistCatchUpResult(
      createdRuns: createdRuns,
      overdueRuns: overdueRuns,
    );
  }

  /// Evaluates a single newly created or reactivated scheduled template for
  /// immediate mid-day run generation.
  ///
  /// Generates today's scheduled run immediately ONLY when the template is
  /// active, matches today's bistro weekday, and the current bistro local time
  /// is strictly inside `[open_time, due_time)`. Otherwise defers until
  /// `open_time` or the next scheduled day.
  Future<ChecklistRunSummary?> generateScheduledRunForTemplateIfEligible(
    String templateId,
  ) async {
    final normalizedId = templateId.trim();
    if (!_uuidPattern.hasMatch(normalizedId)) {
      return null;
    }

    final nowUtc = _clock().toUtc();
    final created = await _pool.runTx((session) async {
      final candidateRows = await session.execute(
        Sql.named('''
          WITH bistro_now AS (
            SELECT
              bistro_timezone AS tz,
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone) AS local_ts,
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE
                AS local_date,
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::TIME
                AS local_time,
              EXTRACT(
                ISODOW FROM (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)
              )::SMALLINT AS local_isodow
            FROM bistro_settings
            WHERE id = 1
          )
          SELECT
            t.id,
            t.version,
            t.title,
            t.description,
            t.default_station_id,
            bn.local_date,
            ((bn.local_date + t.due_time) AT TIME ZONE bn.tz) AS due_at_utc
          FROM checklist_templates t
          CROSS JOIN bistro_now bn
          WHERE t.id = @templateId
            AND t.is_active = TRUE
            AND t.schedule_type IN ('daily', 'weekdays', 'weekly')
            AND (
              t.schedule_type = 'daily'
              OR (
                t.schedule_type = 'weekdays'
                AND bn.local_isodow BETWEEN 1 AND 5
              )
              OR (
                t.schedule_type = 'weekly'
                AND bn.local_isodow = ANY(t.weekly_days)
              )
            )
            AND bn.local_time >= t.open_time
            AND bn.local_time < t.due_time
        '''),
        parameters: <String, Object?>{
          'templateId': TypedValue(Type.uuid, normalizedId),
          'nowUtc': nowUtc,
        },
      );

      if (candidateRows.isEmpty) {
        return null;
      }

      final row = candidateRows.first;
      final runId = await _insertScheduledRunSnapshot(
        session: session,
        templateId: row[0]! as String,
        templateVersion: row[1]! as int,
        title: row[2]! as String,
        description: row[3] as String?,
        defaultStationId: row[4] as String?,
        scheduledDate: row[5]! as DateTime,
        dueAtUtc: (row[6]! as DateTime).toUtc(),
        nowUtc: nowUtc,
      );
      if (runId == null) {
        return null;
      }

      final loaded = await _loadRunSummariesByIds(session, <String>[runId]);
      return loaded.isEmpty ? null : loaded.first;
    });

    if (created != null) {
      _publishRunEvent(RealtimeEventTypes.checklistRunCreated, created, nowUtc);
    }
    return created;
  }

  /// Lists Checklist Runs for [date] (defaults to today's bistro local date),
  /// running idempotent read-time catch-up and enforcing Role/Station
  /// visibility scoping.
  Future<ChecklistRunListResponse> listRuns({
    required RequestPrincipal principal,
    String? date,
  }) async {
    final trimmedDate = date?.trim();
    if (trimmedDate != null &&
        trimmedDate.isNotEmpty &&
        !isValidChecklistDate(trimmedDate)) {
      throw ChecklistException.validation(
        'Query parameter "date" must be a valid calendar date in YYYY-MM-DD '
        'format.',
      );
    }

    final nowUtc = _clock().toUtc();
    final bistroContext = await _readBistroDateContext(nowUtc);
    final requestedDate = (trimmedDate == null || trimmedDate.isEmpty)
        ? bistroContext.todayDate
        : trimmedDate;

    if (requestedDate == bistroContext.todayDate) {
      await runScheduledCatchUp();
    } else {
      final overdueRuns = await _sweepOverdueRuns(nowUtc);
      for (final run in overdueRuns) {
        _publishRunEvent(RealtimeEventTypes.checklistRunOverdue, run, nowUtc);
      }
    }

    final runs = await _pool.run((session) async {
      final List<String> runIds;

      switch (principal) {
        case IndividualPrincipal(:final staffMember):
          final isPrivileged = staffMember.hasAnyRole(
            const <StaffRole>[StaffRole.admin, StaffRole.manager],
          );
          if (isPrivileged) {
            final rows = await session.execute(
              Sql.named('''
                SELECT r.id
                FROM checklist_runs r
                WHERE r.scheduled_date = @scheduledDate::DATE
                ORDER BY
                  CASE r.status
                    WHEN 'overdue' THEN 0
                    WHEN 'open' THEN 1
                    WHEN 'completed' THEN 2
                    ELSE 3
                  END ASC,
                  r.due_at ASC NULLS LAST,
                  r.opened_at ASC,
                  LOWER(r.title) ASC,
                  r.id ASC
              '''),
              parameters: <String, Object?>{
                'scheduledDate': requestedDate,
              },
            );
            runIds =
                rows.map((row) => row[0]! as String).toList(growable: false);
          } else {
            final roleWireValues = staffMember.roles
                .map((role) => role.wireValue)
                .toList(growable: false);
            if (roleWireValues.isEmpty) {
              return const <ChecklistRunSummary>[];
            }
            final rows = await session.execute(
              Sql.named('''
                SELECT r.id
                FROM checklist_runs r
                WHERE r.scheduled_date = @scheduledDate::DATE
                  AND r.assigned_roles && @roles::TEXT[]
                ORDER BY
                  CASE r.status
                    WHEN 'overdue' THEN 0
                    WHEN 'open' THEN 1
                    WHEN 'completed' THEN 2
                    ELSE 3
                  END ASC,
                  r.due_at ASC NULLS LAST,
                  r.opened_at ASC,
                  LOWER(r.title) ASC,
                  r.id ASC
              '''),
              parameters: <String, Object?>{
                'scheduledDate': requestedDate,
                'roles': TypedValue(Type.textArray, roleWireValues),
              },
            );
            runIds =
                rows.map((row) => row[0]! as String).toList(growable: false);
          }
        case StationPrincipal(:final stationId, :final station):
          final viewRole = _stationViewRole(station?.defaultView);
          final rows = await session.execute(
            Sql.named('''
              SELECT r.id
              FROM checklist_runs r
              WHERE r.scheduled_date = @scheduledDate::DATE
                AND (
                  r.default_station_id = @stationId
                  OR (
                    @viewRole::TEXT IS NOT NULL
                    AND @viewRole = ANY(r.assigned_roles)
                  )
                )
              ORDER BY
                CASE r.status
                  WHEN 'overdue' THEN 0
                  WHEN 'open' THEN 1
                  WHEN 'completed' THEN 2
                  ELSE 3
                END ASC,
                r.due_at ASC NULLS LAST,
                r.opened_at ASC,
                LOWER(r.title) ASC,
                r.id ASC
            '''),
            parameters: <String, Object?>{
              'scheduledDate': requestedDate,
              'stationId': TypedValue(Type.uuid, stationId),
              'viewRole': TypedValue(Type.text, viewRole?.wireValue),
            },
          );
          runIds = rows.map((row) => row[0]! as String).toList(growable: false);
      }

      return _loadRunSummariesByIds(session, runIds);
    });

    return ChecklistRunListResponse(
      date: requestedDate,
      todayDate: bistroContext.todayDate,
      bistroTimezone: bistroContext.bistroTimezone,
      runs: runs,
    );
  }

  /// Fetches full detail (including ordered snapshotted items) for [runId],
  /// sweeping past-due status and enforcing Role/Station visibility rules.
  Future<ChecklistRunDetail> getRunDetail({
    required RequestPrincipal principal,
    required String runId,
  }) async {
    final normalizedId = _requireRunUuid(runId);
    final nowUtc = _clock().toUtc();

    final overdueRuns = await _sweepOverdueRuns(nowUtc);
    for (final run in overdueRuns) {
      _publishRunEvent(RealtimeEventTypes.checklistRunOverdue, run, nowUtc);
    }

    final detail = await _pool.run((session) async {
      return _loadRunDetailById(session, normalizedId);
    });

    if (detail == null) {
      throw ChecklistException.notFound('Checklist Run not found.');
    }

    if (!_canReadRun(principal, detail.run)) {
      throw ChecklistException.forbidden(
        'You do not have permission to access this Checklist Run.',
      );
    }

    return detail;
  }

  /// Starts an ad-hoc Checklist Run from any active template for an eligible
  /// acting Staff Member (`Admin`/`Manager` or holding one of the template's
  /// `assignedRoles`), optionally setting a future `dueAtUtc`.
  Future<ChecklistRunDetail> startAdHocRun({
    required ActingStaffAttribution attribution,
    required StartAdHocChecklistRunRequest request,
  }) async {
    final trimmedTemplateId = request.templateId.trim();
    if (trimmedTemplateId.isEmpty) {
      throw ChecklistException.validation('Field "templateId" is required.');
    }
    if (!_uuidPattern.hasMatch(trimmedTemplateId)) {
      throw ChecklistException.notFound();
    }

    final nowUtc = _clock().toUtc();
    final dueAtUtc = request.dueAtUtc?.toUtc();
    if (dueAtUtc != null && !dueAtUtc.isAfter(nowUtc)) {
      throw ChecklistException.validation(
        'Field "dueAtUtc" must be in the future.',
      );
    }

    final detail = await _pool.runTx((session) async {
      final templateRows = await session.execute(
        Sql.named('''
          SELECT
            t.id,
            t.version,
            t.title,
            t.description,
            t.default_station_id,
            t.is_active,
            (@nowUtc::TIMESTAMPTZ AT TIME ZONE bs.bistro_timezone)::DATE
              AS today_local_date
          FROM checklist_templates t
          CROSS JOIN bistro_settings bs
          WHERE t.id = @templateId
            AND bs.id = 1
          FOR SHARE OF t
        '''),
        parameters: <String, Object?>{
          'templateId': TypedValue(Type.uuid, trimmedTemplateId),
          'nowUtc': nowUtc,
        },
      );

      if (templateRows.isEmpty) {
        throw ChecklistException.notFound();
      }

      final templateRow = templateRows.first;
      final templateId = templateRow[0]! as String;
      final templateVersion = templateRow[1]! as int;
      final title = templateRow[2]! as String;
      final description = templateRow[3] as String?;
      final defaultStationId = templateRow[4] as String?;
      final isActive = templateRow[5]! as bool;
      final scheduledDate = templateRow[6]! as DateTime;

      final assignedRoles = await _loadTemplateRoleWireValues(
        session,
        templateId,
      );
      final parsedRoles =
          assignedRoles.map(StaffRole.fromWireValue).toList(growable: false);

      final actingStaff = attribution.actingStaffMember;
      final isPrivileged = actingStaff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      if (!isPrivileged && !actingStaff.hasAnyRole(parsedRoles)) {
        throw ChecklistException.forbidden(
          'Your assigned Roles do not permit starting a Checklist Run from '
          'this Checklist Template.',
        );
      }

      if (!isActive) {
        throw ChecklistException.templateInactive();
      }

      final insertedRun = await session.execute(
        Sql.named('''
          INSERT INTO checklist_runs (
            template_id,
            template_version,
            title,
            description,
            default_station_id,
            assigned_roles,
            run_type,
            scheduled_date,
            status,
            opened_at,
            due_at,
            started_by_staff_member_id,
            started_at_station_id,
            created_at,
            updated_at
          )
          VALUES (
            @templateId,
            @templateVersion,
            @title,
            @description,
            @defaultStationId,
            @assignedRoles,
            'ad_hoc',
            @scheduledDate,
            'open',
            @nowUtc,
            @dueAtUtc,
            @startedByStaffId,
            @startedAtStationId,
            @nowUtc,
            @nowUtc
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'templateId': TypedValue(Type.uuid, templateId),
          'templateVersion': templateVersion,
          'title': title,
          'description': TypedValue(Type.text, description),
          'defaultStationId': TypedValue(Type.uuid, defaultStationId),
          'assignedRoles': TypedValue(Type.textArray, assignedRoles),
          'scheduledDate': TypedValue(Type.date, scheduledDate),
          'nowUtc': nowUtc,
          'dueAtUtc': TypedValue(Type.timestampTz, dueAtUtc),
          'startedByStaffId':
              TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'startedAtStationId': TypedValue(Type.uuid, attribution.stationId),
        },
      );

      final runId = insertedRun.first[0]! as String;
      await _snapshotTemplateItemsToRun(
        session: session,
        templateId: templateId,
        runId: runId,
      );

      return (await _loadRunDetailById(session, runId))!;
    });

    _publishRunEvent(
      RealtimeEventTypes.checklistRunCreated,
      detail.run,
      nowUtc,
    );

    return detail;
  }

  Future<List<ChecklistRunSummary>> _generateDueScheduledRuns(
    DateTime nowUtc,
  ) async {
    return _pool.runTx((session) async {
      final candidateRows = await session.execute(
        Sql.named('''
          WITH bistro_now AS (
            SELECT
              bistro_timezone AS tz,
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE
                AS local_date,
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::TIME
                AS local_time,
              EXTRACT(
                ISODOW FROM (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)
              )::SMALLINT AS local_isodow
            FROM bistro_settings
            WHERE id = 1
          )
          SELECT
            t.id,
            t.version,
            t.title,
            t.description,
            t.default_station_id,
            bn.local_date,
            ((bn.local_date + t.due_time) AT TIME ZONE bn.tz) AS due_at_utc
          FROM checklist_templates t
          CROSS JOIN bistro_now bn
          WHERE t.is_active = TRUE
            AND t.schedule_type IN ('daily', 'weekdays', 'weekly')
            AND (
              t.schedule_type = 'daily'
              OR (
                t.schedule_type = 'weekdays'
                AND bn.local_isodow BETWEEN 1 AND 5
              )
              OR (
                t.schedule_type = 'weekly'
                AND bn.local_isodow = ANY(t.weekly_days)
              )
            )
            AND bn.local_time >= t.open_time
            AND (
              bn.local_time < t.due_time
              OR (
                t.created_at < ((bn.local_date + t.due_time) AT TIME ZONE bn.tz)
                AND t.updated_at <
                  ((bn.local_date + t.due_time) AT TIME ZONE bn.tz)
              )
            )
            AND NOT EXISTS (
              SELECT 1
              FROM checklist_runs r
              WHERE r.template_id = t.id
                AND r.scheduled_date = bn.local_date
                AND r.run_type = 'scheduled'
            )
          ORDER BY t.open_time ASC, LOWER(t.title) ASC, t.id ASC
        '''),
        parameters: <String, Object?>{'nowUtc': nowUtc},
      );

      if (candidateRows.isEmpty) {
        return const <ChecklistRunSummary>[];
      }

      final createdRunIds = <String>[];
      for (final row in candidateRows) {
        final runId = await _insertScheduledRunSnapshot(
          session: session,
          templateId: row[0]! as String,
          templateVersion: row[1]! as int,
          title: row[2]! as String,
          description: row[3] as String?,
          defaultStationId: row[4] as String?,
          scheduledDate: row[5]! as DateTime,
          dueAtUtc: (row[6]! as DateTime).toUtc(),
          nowUtc: nowUtc,
        );
        if (runId != null) {
          createdRunIds.add(runId);
        }
      }

      return _loadRunSummariesByIds(session, createdRunIds);
    });
  }

  Future<String?> _insertScheduledRunSnapshot({
    required Session session,
    required String templateId,
    required int templateVersion,
    required String title,
    required String? description,
    required String? defaultStationId,
    required DateTime scheduledDate,
    required DateTime dueAtUtc,
    required DateTime nowUtc,
  }) async {
    final assignedRoles = await _loadTemplateRoleWireValues(
      session,
      templateId,
    );
    if (assignedRoles.isEmpty) {
      return null;
    }

    final inserted = await session.execute(
      Sql.named('''
        INSERT INTO checklist_runs (
          template_id,
          template_version,
          title,
          description,
          default_station_id,
          assigned_roles,
          run_type,
          scheduled_date,
          status,
          opened_at,
          due_at,
          created_at,
          updated_at
        )
        VALUES (
          @templateId,
          @templateVersion,
          @title,
          @description,
          @defaultStationId,
          @assignedRoles,
          'scheduled',
          @scheduledDate,
          'open',
          @nowUtc,
          @dueAtUtc,
          @nowUtc,
          @nowUtc
        )
        ON CONFLICT (template_id, scheduled_date) WHERE run_type = 'scheduled'
        DO NOTHING
        RETURNING id
      '''),
      parameters: <String, Object?>{
        'templateId': TypedValue(Type.uuid, templateId),
        'templateVersion': templateVersion,
        'title': title,
        'description': TypedValue(Type.text, description),
        'defaultStationId': TypedValue(Type.uuid, defaultStationId),
        'assignedRoles': TypedValue(Type.textArray, assignedRoles),
        'scheduledDate': TypedValue(Type.date, scheduledDate),
        'nowUtc': nowUtc,
        'dueAtUtc': dueAtUtc,
      },
    );

    if (inserted.isEmpty) {
      return null;
    }

    final runId = inserted.first[0]! as String;
    await _snapshotTemplateItemsToRun(
      session: session,
      templateId: templateId,
      runId: runId,
    );
    return runId;
  }

  Future<List<ChecklistRunSummary>> _sweepOverdueRuns(DateTime nowUtc) async {
    return _pool.runTx((session) async {
      final updatedRows = await session.execute(
        Sql.named('''
          UPDATE checklist_runs
          SET status = 'overdue',
              updated_at = @nowUtc
          WHERE status = 'open'
            AND due_at IS NOT NULL
            AND due_at <= @nowUtc
          RETURNING id
        '''),
        parameters: <String, Object?>{'nowUtc': nowUtc},
      );

      if (updatedRows.isEmpty) {
        return const <ChecklistRunSummary>[];
      }

      final ids =
          updatedRows.map((row) => row[0]! as String).toList(growable: false);
      return _loadRunSummariesByIds(session, ids);
    });
  }

  Future<List<String>> _loadTemplateRoleWireValues(
    Session session,
    String templateId,
  ) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT role_name
        FROM checklist_template_roles
        WHERE template_id = @templateId
      '''),
      parameters: <String, Object?>{
        'templateId': TypedValue(Type.uuid, templateId),
      },
    );
    final roleSet = <StaffRole>{};
    for (final row in rows) {
      final role = StaffRole.tryFromWireValue(row[0]! as String);
      if (role != null) {
        roleSet.add(role);
      }
    }
    return StaffRole.values
        .where(roleSet.contains)
        .map((role) => role.wireValue)
        .toList(growable: false);
  }

  Future<void> _snapshotTemplateItemsToRun({
    required Session session,
    required String templateId,
    required String runId,
  }) async {
    await session.execute(
      Sql.named('''
        INSERT INTO checklist_run_items (
          run_id,
          template_item_id,
          sort_order,
          label,
          item_type,
          measurement_unit,
          min_value,
          max_value,
          photo_requirement,
          is_required,
          state,
          is_out_of_range
        )
        SELECT
          @runId,
          ti.id,
          ti.sort_order,
          ti.label,
          ti.item_type,
          ti.measurement_unit,
          ti.min_value,
          ti.max_value,
          ti.photo_requirement,
          ti.is_required,
          'pending',
          FALSE
        FROM checklist_template_items ti
        WHERE ti.template_id = @templateId
        ORDER BY ti.sort_order ASC
      '''),
      parameters: <String, Object?>{
        'runId': TypedValue(Type.uuid, runId),
        'templateId': TypedValue(Type.uuid, templateId),
      },
    );
  }

  Future<({String todayDate, String bistroTimezone})> _readBistroDateContext(
    DateTime nowUtc,
  ) async {
    final rows = await _pool.execute(
      Sql.named('''
        SELECT
          bistro_timezone,
          TO_CHAR(
            (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE,
            'YYYY-MM-DD'
          )
        FROM bistro_settings
        WHERE id = 1
      '''),
      parameters: <String, Object?>{'nowUtc': nowUtc},
    );
    if (rows.isEmpty) {
      throw const BistroSettingsNotInitializedException();
    }
    return (
      bistroTimezone: rows.first[0]! as String,
      todayDate: rows.first[1]! as String,
    );
  }

  Future<List<ChecklistRunSummary>> _loadRunSummariesByIds(
    Session session,
    List<String> runIds,
  ) async {
    if (runIds.isEmpty) {
      return const <ChecklistRunSummary>[];
    }

    final rows = await session.execute(
      Sql.named('''
        SELECT
          r.id,
          r.template_id,
          r.template_version,
          r.title,
          r.description,
          r.default_station_id,
          s.name AS default_station_name,
          r.assigned_roles,
          r.run_type,
          TO_CHAR(r.scheduled_date, 'YYYY-MM-DD') AS scheduled_date,
          r.status,
          r.opened_at,
          r.due_at,
          r.completed_at,
          r.started_by_staff_member_id,
          st.display_name AS started_by_staff_name,
          r.started_at_station_id,
          r.created_at,
          r.updated_at,
          COUNT(ri.id)::INT AS total_items_count,
          COUNT(ri.id) FILTER (WHERE ri.is_required)::INT
            AS required_items_count,
          COUNT(ri.id) FILTER (
            WHERE ri.is_required AND ri.state <> 'pending'
          )::INT AS resolved_required_items_count,
          COUNT(ri.id) FILTER (WHERE ri.is_out_of_range)::INT
            AS out_of_range_items_count
        FROM checklist_runs r
        LEFT JOIN stations s ON s.id = r.default_station_id
        LEFT JOIN staff_members st ON st.id = r.started_by_staff_member_id
        LEFT JOIN checklist_run_items ri ON ri.run_id = r.id
        WHERE r.id = ANY(@ids)
        GROUP BY r.id, s.name, st.display_name
      '''),
      parameters: <String, Object?>{
        'ids': TypedValue(Type.uuidArray, runIds),
      },
    );

    final byId = <String, ChecklistRunSummary>{};
    for (final row in rows) {
      final id = row[0]! as String;
      final rawRoles = row[7]! as List<Object?>;
      final roleSet = <StaffRole>{};
      for (final rawRole in rawRoles) {
        final parsed = StaffRole.tryFromWireValue(rawRole! as String);
        if (parsed != null) {
          roleSet.add(parsed);
        }
      }
      final orderedRoles =
          StaffRole.values.where(roleSet.contains).toList(growable: false);

      byId[id] = ChecklistRunSummary(
        id: id,
        templateId: row[1]! as String,
        templateVersion: row[2]! as int,
        title: row[3]! as String,
        description: row[4] as String?,
        defaultStationId: row[5] as String?,
        defaultStationName: row[6] as String?,
        assignedRoles: orderedRoles,
        runType: ChecklistRunType.fromWireValue(row[8]! as String),
        scheduledDate: row[9]! as String,
        status: ChecklistRunStatus.fromWireValue(row[10]! as String),
        openedAtUtc: (row[11]! as DateTime).toUtc(),
        dueAtUtc: (row[12] as DateTime?)?.toUtc(),
        completedAtUtc: (row[13] as DateTime?)?.toUtc(),
        startedByStaffMemberId: row[14] as String?,
        startedByStaffMemberName: row[15] as String?,
        startedAtStationId: row[16] as String?,
        createdAtUtc: (row[17]! as DateTime).toUtc(),
        updatedAtUtc: (row[18]! as DateTime).toUtc(),
        totalItemsCount: row[19]! as int,
        requiredItemsCount: row[20]! as int,
        resolvedRequiredItemsCount: row[21]! as int,
        outOfRangeItemsCount: row[22]! as int,
      );
    }

    return <ChecklistRunSummary>[
      for (final id in runIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  Future<ChecklistRunDetail?> _loadRunDetailById(
    Session session,
    String runId,
  ) async {
    final summaries = await _loadRunSummariesByIds(session, <String>[runId]);
    if (summaries.isEmpty) {
      return null;
    }

    final itemRows = await session.execute(
      Sql.named('''
        SELECT
          ri.id,
          ri.run_id,
          ri.template_item_id,
          ri.sort_order,
          ri.label,
          ri.item_type,
          ri.measurement_unit,
          ri.min_value,
          ri.max_value,
          ri.photo_requirement,
          ri.is_required,
          ri.state,
          ri.measurement_value,
          ri.is_out_of_range,
          ri.note,
          ri.na_reason,
          ri.updated_by_staff_member_id,
          st.display_name AS updated_by_staff_name,
          ri.updated_at_station_id,
          ri.updated_at
        FROM checklist_run_items ri
        LEFT JOIN staff_members st ON st.id = ri.updated_by_staff_member_id
        WHERE ri.run_id = @runId
        ORDER BY ri.sort_order ASC
      '''),
      parameters: <String, Object?>{
        'runId': TypedValue(Type.uuid, runId),
      },
    );

    final items = itemRows
        .map(
          (row) => ChecklistRunItem(
            id: row[0]! as String,
            runId: row[1]! as String,
            templateItemId: row[2] as String?,
            sortOrder: row[3]! as int,
            label: row[4]! as String,
            itemType: ChecklistItemType.fromWireValue(row[5]! as String),
            measurementUnit: row[6] as String?,
            minValue: (row[7] as num?)?.toDouble(),
            maxValue: (row[8] as num?)?.toDouble(),
            photoRequirement: ChecklistPhotoRequirement.fromWireValue(
              row[9]! as String,
            ),
            isRequired: row[10]! as bool,
            state: ChecklistRunItemState.fromWireValue(row[11]! as String),
            measurementValue: (row[12] as num?)?.toDouble(),
            isOutOfRange: row[13]! as bool,
            note: row[14] as String?,
            naReason: row[15] as String?,
            updatedByStaffMemberId: row[16] as String?,
            updatedByStaffMemberName: row[17] as String?,
            updatedAtStationId: row[18] as String?,
            updatedAtUtc: (row[19] as DateTime?)?.toUtc(),
          ),
        )
        .toList(growable: false);

    return ChecklistRunDetail(
      run: summaries.first,
      items: items,
    );
  }

  void _publishRunEvent(
    String eventType,
    ChecklistRunSummary run,
    DateTime nowUtc,
  ) {
    _eventBroadcaster.publish(
      topic: EventTopic.checklists,
      eventType: eventType,
      timestampUtc: nowUtc,
      payload: <String, Object?>{
        'runId': run.id,
        'templateId': run.templateId,
        'title': run.title,
        'runType': run.runType.wireValue,
        'scheduledDate': run.scheduledDate,
        'status': run.status.wireValue,
        'assignedRoles':
            run.assignedRoles.map((r) => r.wireValue).toList(growable: false),
        if (run.defaultStationId != null)
          'defaultStationId': run.defaultStationId,
        if (run.dueAtUtc != null)
          'dueAtUtc': run.dueAtUtc!.toUtc().toIso8601String(),
      },
    );
  }

  bool _canReadRun(RequestPrincipal principal, ChecklistRunSummary run) {
    switch (principal) {
      case IndividualPrincipal(:final staffMember):
        if (staffMember.hasAnyRole(
          const <StaffRole>[StaffRole.admin, StaffRole.manager],
        )) {
          return true;
        }
        return staffMember.hasAnyRole(run.assignedRoles);
      case StationPrincipal(:final stationId, :final station):
        if (run.defaultStationId == stationId) return true;
        final viewRole = _stationViewRole(station?.defaultView);
        return viewRole != null && run.assignedRoles.contains(viewRole);
    }
  }

  StaffRole? _stationViewRole(StationDefaultView? defaultView) {
    return switch (defaultView) {
      StationDefaultView.kitchen => StaffRole.cook,
      StationDefaultView.packaging => StaffRole.packager,
      null => null,
    };
  }

  String _requireRunUuid(String runId) {
    final trimmed = runId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw ChecklistException.notFound('Checklist Run not found.');
    }
    return trimmed;
  }
}
