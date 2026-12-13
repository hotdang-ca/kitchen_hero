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

  /// Updates a single Checklist Run item using item-level last-write-wins,
  /// evaluates measurement bounds, appends an immutable row to
  /// `checklist_item_events`, auto-transitions run completion/reopening
  /// (rejecting prior-day completed runs with `checklist_run_locked`), and
  /// broadcasts `checklist.item_updated` (plus `alert.measurement_out_of_range`
  /// on `alerts` when out of range).
  Future<ChecklistRunDetail> updateRunItem({
    required ActingStaffAttribution attribution,
    required String runId,
    required String itemId,
    required UpdateChecklistRunItemRequest request,
  }) async {
    final normalizedRunId = _requireRunUuid(runId);
    final normalizedItemId = _requireItemUuid(itemId);
    final nowUtc = _clock().toUtc();

    final result = await _pool.runTx((session) async {
      final runRows = await session.execute(
        Sql.named('''
          SELECT
            r.id,
            r.title,
            r.assigned_roles,
            r.status,
            r.due_at,
            r.completed_at,
            TO_CHAR(r.scheduled_date, 'YYYY-MM-DD') AS scheduled_date_str,
            TO_CHAR(
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bs.bistro_timezone)::DATE,
              'YYYY-MM-DD'
            ) AS today_date_str
          FROM checklist_runs r
          CROSS JOIN bistro_settings bs
          WHERE r.id = @runId
            AND bs.id = 1
          FOR UPDATE OF r
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'nowUtc': nowUtc,
        },
      );

      if (runRows.isEmpty) {
        throw ChecklistException.notFound('Checklist Run not found.');
      }

      final runRow = runRows.first;
      final runTitle = runRow[1]! as String;
      final rawAssignedRoles = runRow[2]! as List<Object?>;
      final assignedRoles = rawAssignedRoles
          .map((raw) => StaffRole.tryFromWireValue(raw! as String))
          .whereType<StaffRole>()
          .toList(growable: false);
      final currentStatus =
          ChecklistRunStatus.fromWireValue(runRow[3]! as String);
      final dueAtUtc = (runRow[4] as DateTime?)?.toUtc();
      final currentCompletedAtUtc = (runRow[5] as DateTime?)?.toUtc();
      final scheduledDateStr = runRow[6]! as String;
      final todayDateStr = runRow[7]! as String;

      final actingStaff = attribution.actingStaffMember;
      final isPrivileged = actingStaff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      if (!isPrivileged && !actingStaff.hasAnyRole(assignedRoles)) {
        throw ChecklistException.forbidden(
          'Your assigned Roles do not permit updating items on this Checklist '
          'Run.',
        );
      }

      if (currentStatus.isCompleted &&
          scheduledDateStr.compareTo(todayDateStr) < 0) {
        throw ChecklistException.runLocked();
      }

      final itemRows = await session.execute(
        Sql.named('''
          SELECT
            ri.id,
            ri.label,
            ri.item_type,
            ri.measurement_unit,
            ri.min_value,
            ri.max_value,
            ri.state,
            ri.measurement_value,
            ri.photo_requirement
          FROM checklist_run_items ri
          WHERE ri.id = @itemId
            AND ri.run_id = @runId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'itemId': TypedValue(Type.uuid, normalizedItemId),
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );

      if (itemRows.isEmpty) {
        throw ChecklistException.notFound('Checklist Run item not found.');
      }

      final itemRow = itemRows.first;
      final itemLabel = itemRow[1]! as String;
      final itemType = ChecklistItemType.fromWireValue(itemRow[2]! as String);
      final measurementUnit = itemRow[3] as String?;
      final minValue = (itemRow[4] as num?)?.toDouble();
      final maxValue = (itemRow[5] as num?)?.toDouble();
      final previousState =
          ChecklistRunItemState.fromWireValue(itemRow[6]! as String);
      final previousMeasurementValue = (itemRow[7] as num?)?.toDouble();
      final photoRequirement =
          ChecklistPhotoRequirement.fromWireValue(itemRow[8]! as String);

      final validationError = validateChecklistRunItemUpdate(
        itemType: itemType,
        request: request,
      );
      if (validationError != null) {
        throw ChecklistException.validation(validationError);
      }

      if (photoRequirement == ChecklistPhotoRequirement.required &&
          (request.state == ChecklistRunItemState.checked ||
              request.state == ChecklistRunItemState.measured)) {
        final photoCountRows = await session.execute(
          Sql.named('''
            SELECT COUNT(*)::INT
            FROM checklist_run_item_photos
            WHERE run_item_id = @itemId
          '''),
          parameters: <String, Object?>{
            'itemId': TypedValue(Type.uuid, normalizedItemId),
          },
        );
        final photoCount = photoCountRows.first[0]! as int;
        if (photoCount == 0) {
          throw ChecklistException.photoRequired();
        }
      }

      final trimmedNote = request.note?.trim();
      final normalizedNote =
          (trimmedNote == null || trimmedNote.isEmpty) ? null : trimmedNote;
      final trimmedReason = request.reason?.trim();
      final normalizedReason = (trimmedReason == null || trimmedReason.isEmpty)
          ? null
          : trimmedReason;
      final naReason = request.state == ChecklistRunItemState.notApplicable
          ? normalizedReason
          : null;
      final newMeasurementValue =
          request.state == ChecklistRunItemState.measured
              ? request.measurementValue
              : null;
      final isOutOfRange = newMeasurementValue != null &&
          isChecklistMeasurementOutOfRange(
            value: newMeasurementValue,
            minValue: minValue,
            maxValue: maxValue,
          );

      await session.execute(
        Sql.named('''
          UPDATE checklist_run_items
          SET state = @state,
              measurement_value = @measurementValue,
              is_out_of_range = @isOutOfRange,
              note = @note,
              na_reason = @naReason,
              updated_by_staff_member_id = @staffMemberId,
              updated_at_station_id = @stationId,
              updated_at = @nowUtc
          WHERE id = @itemId
            AND run_id = @runId
        '''),
        parameters: <String, Object?>{
          'state': request.state.wireValue,
          'measurementValue': TypedValue(Type.double, newMeasurementValue),
          'isOutOfRange': isOutOfRange,
          'note': TypedValue(Type.text, normalizedNote),
          'naReason': TypedValue(Type.text, naReason),
          'staffMemberId':
              TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue(Type.uuid, attribution.stationId),
          'nowUtc': nowUtc,
          'itemId': TypedValue(Type.uuid, normalizedItemId),
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );

      await session.execute(
        Sql.named('''
          INSERT INTO checklist_item_events (
            run_id,
            run_item_id,
            event_type,
            previous_state,
            new_state,
            previous_measurement_value,
            new_measurement_value,
            reason,
            note,
            staff_member_id,
            station_id,
            occurred_at
          )
          VALUES (
            @runId,
            @runItemId,
            'state_changed',
            @previousState,
            @newState,
            @previousMeasurementValue,
            @newMeasurementValue,
            @reason,
            @note,
            @staffMemberId,
            @stationId,
            @occurredAt
          )
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'runItemId': TypedValue(Type.uuid, normalizedItemId),
          'previousState': previousState.wireValue,
          'newState': request.state.wireValue,
          'previousMeasurementValue':
              TypedValue(Type.double, previousMeasurementValue),
          'newMeasurementValue': TypedValue(Type.double, newMeasurementValue),
          'reason': TypedValue(Type.text, normalizedReason),
          'note': TypedValue(Type.text, normalizedNote),
          'staffMemberId':
              TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue(Type.uuid, attribution.stationId),
          'occurredAt': nowUtc,
        },
      );

      final countRows = await session.execute(
        Sql.named('''
          SELECT
            COUNT(*)::INT AS total_count,
            COUNT(*) FILTER (WHERE state <> 'pending')::INT AS resolved_total,
            COUNT(*) FILTER (WHERE is_required)::INT AS required_count,
            COUNT(*) FILTER (WHERE is_required AND state <> 'pending')::INT
              AS resolved_required
          FROM checklist_run_items
          WHERE run_id = @runId
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );

      final counts = countRows.first;
      final totalCount = counts[0]! as int;
      final resolvedTotal = counts[1]! as int;
      final requiredCount = counts[2]! as int;
      final resolvedRequired = counts[3]! as int;

      final allRequiredResolved = requiredCount > 0
          ? resolvedRequired == requiredCount
          : (totalCount > 0 && resolvedTotal == totalCount);
      final isPastDue = dueAtUtc != null && !nowUtc.isBefore(dueAtUtc);

      final ChecklistRunStatus nextStatus;
      final DateTime? nextCompletedAtUtc;
      if (allRequiredResolved) {
        if (currentStatus.isCompleted) {
          nextStatus = currentStatus;
          nextCompletedAtUtc = currentCompletedAtUtc ?? nowUtc;
        } else {
          final isLate =
              currentStatus == ChecklistRunStatus.overdue || isPastDue;
          nextStatus = isLate
              ? ChecklistRunStatus.completedLate
              : ChecklistRunStatus.completed;
          nextCompletedAtUtc = nowUtc;
        }
      } else {
        nextCompletedAtUtc = null;
        if (currentStatus.isCompleted) {
          nextStatus =
              isPastDue ? ChecklistRunStatus.overdue : ChecklistRunStatus.open;
        } else {
          nextStatus =
              (currentStatus == ChecklistRunStatus.overdue || isPastDue)
                  ? ChecklistRunStatus.overdue
                  : ChecklistRunStatus.open;
        }
      }

      await session.execute(
        Sql.named('''
          UPDATE checklist_runs
          SET status = @status,
              completed_at = @completedAt,
              updated_at = @nowUtc
          WHERE id = @runId
        '''),
        parameters: <String, Object?>{
          'status': nextStatus.wireValue,
          'completedAt': TypedValue(Type.timestampTz, nextCompletedAtUtc),
          'nowUtc': nowUtc,
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );

      final detail = (await _loadRunDetailById(session, normalizedRunId))!;
      return (
        detail: detail,
        runTitle: runTitle,
        itemLabel: itemLabel,
        measurementUnit: measurementUnit,
        minValue: minValue,
        maxValue: maxValue,
        previousState: previousState,
        newMeasurementValue: newMeasurementValue,
        isOutOfRange: isOutOfRange,
      );
    });

    _eventBroadcaster.publish(
      topic: EventTopic.checklists,
      eventType: RealtimeEventTypes.checklistItemUpdated,
      timestampUtc: nowUtc,
      payload: <String, Object?>{
        'runId': result.detail.run.id,
        'itemId': normalizedItemId,
        'runTitle': result.runTitle,
        'runStatus': result.detail.run.status.wireValue,
        'resolvedRequiredItemsCount':
            result.detail.run.resolvedRequiredItemsCount,
        'requiredItemsCount': result.detail.run.requiredItemsCount,
        'outOfRangeItemsCount': result.detail.run.outOfRangeItemsCount,
        'previousState': result.previousState.wireValue,
        'newState': request.state.wireValue,
        if (result.newMeasurementValue != null)
          'measurementValue': result.newMeasurementValue,
        'isOutOfRange': result.isOutOfRange,
        'staffMemberId': attribution.actingStaffMemberId,
        'staffMemberName': attribution.actingStaffMember.displayName,
        if (attribution.stationId != null) 'stationId': attribution.stationId,
        'occurredAtUtc': nowUtc.toIso8601String(),
      },
    );

    if (result.isOutOfRange) {
      _eventBroadcaster.publish(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertMeasurementOutOfRange,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': result.detail.run.id,
          'runTitle': result.runTitle,
          'itemId': normalizedItemId,
          'itemLabel': result.itemLabel,
          'measurementValue': result.newMeasurementValue,
          if (result.measurementUnit != null)
            'measurementUnit': result.measurementUnit,
          if (result.minValue != null) 'minValue': result.minValue,
          if (result.maxValue != null) 'maxValue': result.maxValue,
          'staffMemberId': attribution.actingStaffMemberId,
          'staffMemberName': attribution.actingStaffMember.displayName,
          if (attribution.stationId != null) 'stationId': attribution.stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      );
    }

    return result.detail;
  }

  /// Returns the chronological append-only Item Audit Log for [runId]
  /// (optionally filtered to a single [itemId]), enforcing Role/Station read
  /// authorization.
  Future<ChecklistItemEventListResponse> listRunEvents({
    required RequestPrincipal principal,
    required String runId,
    String? itemId,
  }) async {
    final normalizedRunId = _requireRunUuid(runId);
    final trimmedItemId = itemId?.trim();
    final String? normalizedItemId;
    if (trimmedItemId != null && trimmedItemId.isNotEmpty) {
      normalizedItemId = _requireItemUuid(trimmedItemId);
    } else {
      normalizedItemId = null;
    }

    return _pool.run((session) async {
      final summaries =
          await _loadRunSummariesByIds(session, <String>[normalizedRunId]);
      if (summaries.isEmpty) {
        throw ChecklistException.notFound('Checklist Run not found.');
      }
      if (!_canReadRun(principal, summaries.first)) {
        throw ChecklistException.forbidden(
          'You do not have permission to access this Checklist Run.',
        );
      }

      final rows = await session.execute(
        Sql.named('''
          SELECT
            e.id,
            e.run_id,
            e.run_item_id,
            ri.label AS item_label,
            e.event_type,
            e.previous_state,
            e.new_state,
            e.previous_measurement_value,
            e.new_measurement_value,
            ri.measurement_unit,
            e.media_object_id,
            e.reason,
            e.note,
            e.staff_member_id,
            st.display_name AS staff_member_name,
            e.station_id,
            s.name AS station_name,
            e.occurred_at
          FROM checklist_item_events e
          INNER JOIN checklist_run_items ri ON ri.id = e.run_item_id
          INNER JOIN staff_members st ON st.id = e.staff_member_id
          LEFT JOIN stations s ON s.id = e.station_id
          WHERE e.run_id = @runId
            AND (@itemId::UUID IS NULL OR e.run_item_id = @itemId)
          ORDER BY e.occurred_at ASC, e.id ASC
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'itemId': TypedValue(Type.uuid, normalizedItemId),
        },
      );

      final events = rows
          .map(
            (row) => ChecklistItemEvent(
              id: row[0]! as String,
              runId: row[1]! as String,
              runItemId: row[2]! as String,
              itemLabel: row[3]! as String,
              eventType:
                  ChecklistItemEventType.fromWireValue(row[4]! as String),
              previousState: row[5] == null
                  ? null
                  : ChecklistRunItemState.fromWireValue(row[5]! as String),
              newState: row[6] == null
                  ? null
                  : ChecklistRunItemState.fromWireValue(row[6]! as String),
              previousMeasurementValue: (row[7] as num?)?.toDouble(),
              newMeasurementValue: (row[8] as num?)?.toDouble(),
              measurementUnit: row[9] as String?,
              mediaObjectId: row[10] as String?,
              reason: row[11] as String?,
              note: row[12] as String?,
              staffMemberId: row[13]! as String,
              staffMemberName: row[14]! as String,
              stationId: row[15] as String?,
              stationName: row[16] as String?,
              occurredAtUtc: (row[17]! as DateTime).toUtc(),
            ),
          )
          .toList(growable: false);

      return ChecklistItemEventListResponse(
        runId: normalizedRunId,
        events: events,
      );
    });
  }

  /// Lists attached photos (`1..N`, ordered by attachment time) for a single
  /// Checklist Run item, enforcing Role/Station read authorization.
  Future<ChecklistRunItemPhotoListResponse> listItemPhotos({
    required RequestPrincipal principal,
    required String runId,
    required String itemId,
  }) async {
    final normalizedRunId = _requireRunUuid(runId);
    final normalizedItemId = _requireItemUuid(itemId);

    return _pool.run((session) async {
      final summaries =
          await _loadRunSummariesByIds(session, <String>[normalizedRunId]);
      if (summaries.isEmpty) {
        throw ChecklistException.notFound('Checklist Run not found.');
      }
      if (!_canReadRun(principal, summaries.first)) {
        throw ChecklistException.forbidden(
          'You do not have permission to access this Checklist Run.',
        );
      }

      final itemExists = await session.execute(
        Sql.named('''
          SELECT 1
          FROM checklist_run_items
          WHERE id = @itemId
            AND run_id = @runId
        '''),
        parameters: <String, Object?>{
          'itemId': TypedValue(Type.uuid, normalizedItemId),
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );
      if (itemExists.isEmpty) {
        throw ChecklistException.notFound('Checklist Run item not found.');
      }

      final photosByItemId = await _loadPhotosByRunId(session, normalizedRunId);
      return ChecklistRunItemPhotoListResponse(
        runId: normalizedRunId,
        itemId: normalizedItemId,
        photos:
            photosByItemId[normalizedItemId] ?? const <ChecklistRunItemPhoto>[],
      );
    });
  }

  /// Attaches an uploaded image media object to a Checklist Run item (`1..N`,
  /// capped at [maxChecklistRunItemPhotos]), appends a `photo_added` event to
  /// `checklist_item_events`, and broadcasts `checklist.item_updated` on
  /// `EventTopic.checklists`.
  Future<ChecklistRunDetail> attachItemPhoto({
    required ActingStaffAttribution attribution,
    required String runId,
    required String itemId,
    required AttachChecklistRunItemPhotoRequest request,
  }) async {
    final normalizedRunId = _requireRunUuid(runId);
    final normalizedItemId = _requireItemUuid(itemId);
    final trimmedMediaId = request.mediaObjectId.trim();
    if (trimmedMediaId.isEmpty) {
      throw ChecklistException.validation('Field "mediaObjectId" is required.');
    }
    if (!_uuidPattern.hasMatch(trimmedMediaId)) {
      throw ChecklistException.notFound('Media object not found.');
    }

    final nowUtc = _clock().toUtc();

    final result = await _pool.runTx((session) async {
      final runRows = await session.execute(
        Sql.named('''
          SELECT
            r.id,
            r.title,
            r.assigned_roles,
            r.status,
            TO_CHAR(r.scheduled_date, 'YYYY-MM-DD') AS scheduled_date_str,
            TO_CHAR(
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bs.bistro_timezone)::DATE,
              'YYYY-MM-DD'
            ) AS today_date_str
          FROM checklist_runs r
          CROSS JOIN bistro_settings bs
          WHERE r.id = @runId
            AND bs.id = 1
          FOR UPDATE OF r
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'nowUtc': nowUtc,
        },
      );

      if (runRows.isEmpty) {
        throw ChecklistException.notFound('Checklist Run not found.');
      }

      final runRow = runRows.first;
      final runTitle = runRow[1]! as String;
      final rawAssignedRoles = runRow[2]! as List<Object?>;
      final assignedRoles = rawAssignedRoles
          .map((raw) => StaffRole.tryFromWireValue(raw! as String))
          .whereType<StaffRole>()
          .toList(growable: false);
      final currentStatus =
          ChecklistRunStatus.fromWireValue(runRow[3]! as String);
      final scheduledDateStr = runRow[4]! as String;
      final todayDateStr = runRow[5]! as String;

      final actingStaff = attribution.actingStaffMember;
      final isPrivileged = actingStaff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      if (!isPrivileged && !actingStaff.hasAnyRole(assignedRoles)) {
        throw ChecklistException.forbidden(
          'Your assigned Roles do not permit attaching photos on this '
          'Checklist Run.',
        );
      }

      if (currentStatus.isCompleted &&
          scheduledDateStr.compareTo(todayDateStr) < 0) {
        throw ChecklistException.runLocked();
      }

      final itemRows = await session.execute(
        Sql.named('''
          SELECT ri.id, ri.photo_requirement
          FROM checklist_run_items ri
          WHERE ri.id = @itemId
            AND ri.run_id = @runId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'itemId': TypedValue(Type.uuid, normalizedItemId),
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );
      if (itemRows.isEmpty) {
        throw ChecklistException.notFound('Checklist Run item not found.');
      }

      final photoRequirement =
          ChecklistPhotoRequirement.fromWireValue(itemRows.first[1]! as String);
      if (photoRequirement == ChecklistPhotoRequirement.none) {
        throw ChecklistException.validation(
          'This Checklist Run item does not accept photo attachments.',
        );
      }

      final mediaRows = await session.execute(
        Sql.named('''
          SELECT id, content_type
          FROM media_objects
          WHERE id = @mediaId
        '''),
        parameters: <String, Object?>{
          'mediaId': TypedValue(Type.uuid, trimmedMediaId),
        },
      );
      if (mediaRows.isEmpty) {
        throw ChecklistException.notFound('Media object not found.');
      }

      final contentType =
          MediaContentType.tryFromWireValue(mediaRows.first[1]! as String);
      if (contentType == null || !contentType.isImage) {
        throw ChecklistException.validation(
          'Only image media objects (JPEG, PNG, or WebP) can be attached as '
          'Checklist Run item photos.',
        );
      }

      final existingPhotos = await session.execute(
        Sql.named('''
          SELECT media_object_id
          FROM checklist_run_item_photos
          WHERE run_item_id = @itemId
        '''),
        parameters: <String, Object?>{
          'itemId': TypedValue(Type.uuid, normalizedItemId),
        },
      );

      for (final row in existingPhotos) {
        if (row[0] == trimmedMediaId) {
          throw ChecklistException.conflict(
            'This photo is already attached to the Checklist Run item.',
          );
        }
      }
      if (existingPhotos.length >= maxChecklistRunItemPhotos) {
        throw ChecklistException.photoLimitExceeded();
      }

      await session.execute(
        Sql.named('''
          INSERT INTO checklist_run_item_photos (
            run_item_id,
            media_object_id,
            attached_by_staff_member_id,
            attached_at_station_id,
            attached_at
          )
          VALUES (
            @runItemId,
            @mediaObjectId,
            @staffMemberId,
            @stationId,
            @attachedAt
          )
        '''),
        parameters: <String, Object?>{
          'runItemId': TypedValue(Type.uuid, normalizedItemId),
          'mediaObjectId': TypedValue(Type.uuid, trimmedMediaId),
          'staffMemberId':
              TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue(Type.uuid, attribution.stationId),
          'attachedAt': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          INSERT INTO checklist_item_events (
            run_id,
            run_item_id,
            event_type,
            media_object_id,
            staff_member_id,
            station_id,
            occurred_at
          )
          VALUES (
            @runId,
            @runItemId,
            'photo_added',
            @mediaObjectId,
            @staffMemberId,
            @stationId,
            @occurredAt
          )
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'runItemId': TypedValue(Type.uuid, normalizedItemId),
          'mediaObjectId': TypedValue(Type.uuid, trimmedMediaId),
          'staffMemberId':
              TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue(Type.uuid, attribution.stationId),
          'occurredAt': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE checklist_runs
          SET updated_at = @nowUtc
          WHERE id = @runId
        '''),
        parameters: <String, Object?>{
          'nowUtc': nowUtc,
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );

      final detail = (await _loadRunDetailById(session, normalizedRunId))!;
      return (
        detail: detail,
        runTitle: runTitle,
        photoCount: existingPhotos.length + 1,
      );
    });

    _eventBroadcaster.publish(
      topic: EventTopic.checklists,
      eventType: RealtimeEventTypes.checklistItemUpdated,
      timestampUtc: nowUtc,
      payload: <String, Object?>{
        'runId': result.detail.run.id,
        'itemId': normalizedItemId,
        'runTitle': result.runTitle,
        'runStatus': result.detail.run.status.wireValue,
        'eventType': ChecklistItemEventType.photoAdded.wireValue,
        'mediaObjectId': trimmedMediaId,
        'photoCount': result.photoCount,
        'staffMemberId': attribution.actingStaffMemberId,
        'staffMemberName': attribution.actingStaffMember.displayName,
        if (attribution.stationId != null) 'stationId': attribution.stationId,
        'occurredAtUtc': nowUtc.toIso8601String(),
      },
    );

    return result.detail;
  }

  /// Removes an attached photo from a Checklist Run item, enforcing the
  /// required-photo guard when removing the final photo of a `checked` or
  /// `measured` item, appending a `photo_removed` event to
  /// `checklist_item_events`, and broadcasting `checklist.item_updated` on
  /// `EventTopic.checklists`.
  Future<ChecklistRunDetail> removeItemPhoto({
    required ActingStaffAttribution attribution,
    required String runId,
    required String itemId,
    required String photoId,
  }) async {
    final normalizedRunId = _requireRunUuid(runId);
    final normalizedItemId = _requireItemUuid(itemId);
    final normalizedPhotoId = _requirePhotoUuid(photoId);
    final nowUtc = _clock().toUtc();

    final result = await _pool.runTx((session) async {
      final runRows = await session.execute(
        Sql.named('''
          SELECT
            r.id,
            r.title,
            r.assigned_roles,
            r.status,
            TO_CHAR(r.scheduled_date, 'YYYY-MM-DD') AS scheduled_date_str,
            TO_CHAR(
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bs.bistro_timezone)::DATE,
              'YYYY-MM-DD'
            ) AS today_date_str
          FROM checklist_runs r
          CROSS JOIN bistro_settings bs
          WHERE r.id = @runId
            AND bs.id = 1
          FOR UPDATE OF r
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'nowUtc': nowUtc,
        },
      );

      if (runRows.isEmpty) {
        throw ChecklistException.notFound('Checklist Run not found.');
      }

      final runRow = runRows.first;
      final runTitle = runRow[1]! as String;
      final rawAssignedRoles = runRow[2]! as List<Object?>;
      final assignedRoles = rawAssignedRoles
          .map((raw) => StaffRole.tryFromWireValue(raw! as String))
          .whereType<StaffRole>()
          .toList(growable: false);
      final currentStatus =
          ChecklistRunStatus.fromWireValue(runRow[3]! as String);
      final scheduledDateStr = runRow[4]! as String;
      final todayDateStr = runRow[5]! as String;

      final actingStaff = attribution.actingStaffMember;
      final isPrivileged = actingStaff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      if (!isPrivileged && !actingStaff.hasAnyRole(assignedRoles)) {
        throw ChecklistException.forbidden(
          'Your assigned Roles do not permit removing photos on this '
          'Checklist Run.',
        );
      }

      if (currentStatus.isCompleted &&
          scheduledDateStr.compareTo(todayDateStr) < 0) {
        throw ChecklistException.runLocked();
      }

      final itemRows = await session.execute(
        Sql.named('''
          SELECT ri.id, ri.photo_requirement, ri.state
          FROM checklist_run_items ri
          WHERE ri.id = @itemId
            AND ri.run_id = @runId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'itemId': TypedValue(Type.uuid, normalizedItemId),
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );
      if (itemRows.isEmpty) {
        throw ChecklistException.notFound('Checklist Run item not found.');
      }

      final photoRequirement =
          ChecklistPhotoRequirement.fromWireValue(itemRows.first[1]! as String);
      final itemState =
          ChecklistRunItemState.fromWireValue(itemRows.first[2]! as String);

      final photoRows = await session.execute(
        Sql.named('''
          SELECT id, media_object_id
          FROM checklist_run_item_photos
          WHERE run_item_id = @itemId
        '''),
        parameters: <String, Object?>{
          'itemId': TypedValue(Type.uuid, normalizedItemId),
        },
      );

      String? removedMediaObjectId;
      for (final row in photoRows) {
        if (row[0] == normalizedPhotoId) {
          removedMediaObjectId = row[1]! as String;
          break;
        }
      }
      if (removedMediaObjectId == null) {
        throw ChecklistException.notFound(
          'Checklist Run item photo not found.',
        );
      }

      if (photoRequirement == ChecklistPhotoRequirement.required &&
          (itemState == ChecklistRunItemState.checked ||
              itemState == ChecklistRunItemState.measured) &&
          photoRows.length <= 1) {
        throw ChecklistException.photoRequired(
          'Cannot remove the final remaining photo while this required-photo '
          'item is checked or measured.',
        );
      }

      await session.execute(
        Sql.named('''
          DELETE FROM checklist_run_item_photos
          WHERE id = @photoId
            AND run_item_id = @itemId
        '''),
        parameters: <String, Object?>{
          'photoId': TypedValue(Type.uuid, normalizedPhotoId),
          'itemId': TypedValue(Type.uuid, normalizedItemId),
        },
      );

      await session.execute(
        Sql.named('''
          INSERT INTO checklist_item_events (
            run_id,
            run_item_id,
            event_type,
            media_object_id,
            staff_member_id,
            station_id,
            occurred_at
          )
          VALUES (
            @runId,
            @runItemId,
            'photo_removed',
            @mediaObjectId,
            @staffMemberId,
            @stationId,
            @occurredAt
          )
        '''),
        parameters: <String, Object?>{
          'runId': TypedValue(Type.uuid, normalizedRunId),
          'runItemId': TypedValue(Type.uuid, normalizedItemId),
          'mediaObjectId': TypedValue(Type.uuid, removedMediaObjectId),
          'staffMemberId':
              TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue(Type.uuid, attribution.stationId),
          'occurredAt': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE checklist_runs
          SET updated_at = @nowUtc
          WHERE id = @runId
        '''),
        parameters: <String, Object?>{
          'nowUtc': nowUtc,
          'runId': TypedValue(Type.uuid, normalizedRunId),
        },
      );

      final detail = (await _loadRunDetailById(session, normalizedRunId))!;
      return (
        detail: detail,
        runTitle: runTitle,
        removedMediaObjectId: removedMediaObjectId,
        photoCount: photoRows.length - 1,
      );
    });

    _eventBroadcaster.publish(
      topic: EventTopic.checklists,
      eventType: RealtimeEventTypes.checklistItemUpdated,
      timestampUtc: nowUtc,
      payload: <String, Object?>{
        'runId': result.detail.run.id,
        'itemId': normalizedItemId,
        'runTitle': result.runTitle,
        'runStatus': result.detail.run.status.wireValue,
        'eventType': ChecklistItemEventType.photoRemoved.wireValue,
        'mediaObjectId': result.removedMediaObjectId,
        'photoCount': result.photoCount,
        'staffMemberId': attribution.actingStaffMemberId,
        'staffMemberName': attribution.actingStaffMember.displayName,
        if (attribution.stationId != null) 'stationId': attribution.stationId,
        'occurredAtUtc': nowUtc.toIso8601String(),
      },
    );

    return result.detail;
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
          s.name AS updated_at_station_name,
          ri.updated_at
        FROM checklist_run_items ri
        LEFT JOIN staff_members st ON st.id = ri.updated_by_staff_member_id
        LEFT JOIN stations s ON s.id = ri.updated_at_station_id
        WHERE ri.run_id = @runId
        ORDER BY ri.sort_order ASC
      '''),
      parameters: <String, Object?>{
        'runId': TypedValue(Type.uuid, runId),
      },
    );

    final photosByItemId = await _loadPhotosByRunId(session, runId);

    final items = itemRows.map(
      (row) {
        final itemId = row[0]! as String;
        return ChecklistRunItem(
          id: itemId,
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
          updatedAtStationName: row[19] as String?,
          updatedAtUtc: (row[20] as DateTime?)?.toUtc(),
          photos: photosByItemId[itemId] ?? const <ChecklistRunItemPhoto>[],
        );
      },
    ).toList(growable: false);

    return ChecklistRunDetail(
      run: summaries.first,
      items: items,
    );
  }

  Future<Map<String, List<ChecklistRunItemPhoto>>> _loadPhotosByRunId(
    Session session,
    String runId,
  ) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT
          p.id,
          p.run_item_id,
          p.media_object_id,
          m.content_type,
          m.byte_size,
          p.attached_by_staff_member_id,
          st.display_name AS attached_by_staff_name,
          p.attached_at_station_id,
          s.name AS attached_at_station_name,
          p.attached_at
        FROM checklist_run_item_photos p
        INNER JOIN checklist_run_items ri ON ri.id = p.run_item_id
        INNER JOIN media_objects m ON m.id = p.media_object_id
        INNER JOIN staff_members st ON st.id = p.attached_by_staff_member_id
        LEFT JOIN stations s ON s.id = p.attached_at_station_id
        WHERE ri.run_id = @runId
        ORDER BY p.attached_at ASC, p.id ASC
      '''),
      parameters: <String, Object?>{
        'runId': TypedValue(Type.uuid, runId),
      },
    );

    final byItem = <String, List<ChecklistRunItemPhoto>>{};
    for (final row in rows) {
      final runItemId = row[1]! as String;
      final mediaObjectId = row[2]! as String;
      byItem.putIfAbsent(runItemId, () => <ChecklistRunItemPhoto>[]).add(
            ChecklistRunItemPhoto(
              id: row[0]! as String,
              runItemId: runItemId,
              mediaObjectId: mediaObjectId,
              contentType: MediaContentType.fromWireValue(row[3]! as String),
              byteSize: row[4]! as int,
              downloadUrl: mediaContentPath(mediaObjectId),
              attachedByStaffMemberId: row[5]! as String,
              attachedByStaffMemberName: row[6]! as String,
              attachedAtStationId: row[7] as String?,
              attachedAtStationName: row[8] as String?,
              attachedAtUtc: (row[9]! as DateTime).toUtc(),
            ),
          );
    }
    return byItem.map(
      (key, list) =>
          MapEntry(key, List<ChecklistRunItemPhoto>.unmodifiable(list)),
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

  String _requireItemUuid(String itemId) {
    final trimmed = itemId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw ChecklistException.notFound('Checklist Run item not found.');
    }
    return trimmed;
  }

  String _requirePhotoUuid(String photoId) {
    final trimmed = photoId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw ChecklistException.notFound('Checklist Run item photo not found.');
    }
    return trimmed;
  }
}
