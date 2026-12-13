import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_exceptions.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages reusable, versioned **Checklist Templates** including transactional
/// definition replacement, in-place version incrementing, soft deactivation /
/// reactivation, and Role / Station visibility scoping.
class ChecklistTemplateService {
  ChecklistTemplateService({
    required Pool<void> pool,
    Future<void> Function(String templateId)? onTemplateActivated,
    Clock? clock,
  })  : _pool = pool,
        _onTemplateActivated = onTemplateActivated,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final Future<void> Function(String templateId)? _onTemplateActivated;
  final Clock _clock;

  /// Lists Checklist Templates visible to [principal]:
  /// - Individual `Admin` or `Manager`: all active templates by default, or all
  ///   active and archived templates when [includeInactive] is `true`.
  /// - Individual operational Staff Member (`Cook`, `Packager`, `Driver`):
  ///   only active templates assigned to at least one of their Roles.
  /// - Paired `Station`: only active templates whose `defaultStationId` matches
  ///   the Station or whose assigned Roles include the Station's view Role
  ///   (`kitchen` -> `Cook`, `packaging` -> `Packager`).
  Future<List<ChecklistTemplate>> listTemplates({
    required RequestPrincipal principal,
    bool includeInactive = false,
  }) async {
    return _pool.run((session) async {
      final List<String> templateIds;

      switch (principal) {
        case IndividualPrincipal(:final staffMember):
          final isPrivileged = staffMember.hasAnyRole(
            const <StaffRole>[StaffRole.admin, StaffRole.manager],
          );
          if (isPrivileged) {
            final rows = await session.execute(
              Sql.named('''
                SELECT id
                FROM checklist_templates
                WHERE (@includeInactive::BOOLEAN OR is_active = TRUE)
                ORDER BY is_active DESC, LOWER(title) ASC, created_at ASC, id ASC
              '''),
              parameters: <String, Object?>{
                'includeInactive': includeInactive,
              },
            );
            templateIds =
                rows.map((row) => row[0]! as String).toList(growable: false);
          } else {
            final roleWireValues = staffMember.roles
                .map((role) => role.wireValue)
                .toList(growable: false);
            if (roleWireValues.isEmpty) {
              return const <ChecklistTemplate>[];
            }
            final rows = await session.execute(
              Sql.named('''
                SELECT t.id
                FROM checklist_templates t
                WHERE t.is_active = TRUE
                  AND EXISTS (
                    SELECT 1
                    FROM checklist_template_roles r
                    WHERE r.template_id = t.id
                      AND r.role_name = ANY(@roles)
                  )
                ORDER BY LOWER(t.title) ASC, t.created_at ASC, t.id ASC
              '''),
              parameters: <String, Object?>{
                'roles': TypedValue(Type.textArray, roleWireValues),
              },
            );
            templateIds =
                rows.map((row) => row[0]! as String).toList(growable: false);
          }
        case StationPrincipal(:final stationId, :final station):
          final viewRole = _stationViewRole(station?.defaultView);
          final rows = await session.execute(
            Sql.named('''
              SELECT t.id
              FROM checklist_templates t
              WHERE t.is_active = TRUE
                AND (
                  t.default_station_id = @stationId
                  OR (
                    @viewRole::TEXT IS NOT NULL
                    AND EXISTS (
                      SELECT 1
                      FROM checklist_template_roles r
                      WHERE r.template_id = t.id
                        AND r.role_name = @viewRole
                    )
                  )
                )
              ORDER BY LOWER(t.title) ASC, t.created_at ASC, t.id ASC
            '''),
            parameters: <String, Object?>{
              'stationId': TypedValue(Type.uuid, stationId),
              'viewRole': TypedValue(Type.text, viewRole?.wireValue),
            },
          );
          templateIds =
              rows.map((row) => row[0]! as String).toList(growable: false);
      }

      return _loadTemplatesByIds(session, templateIds);
    });
  }

  /// Fetches a single Checklist Template by [templateId], enforcing the same
  /// visibility boundaries as [listTemplates].
  Future<ChecklistTemplate> getTemplate({
    required RequestPrincipal principal,
    required String templateId,
  }) async {
    final normalizedId = _requireTemplateUuid(templateId);

    final template = await _pool.run((session) async {
      final loaded = await _loadTemplatesByIds(
        session,
        <String>[normalizedId],
      );
      return loaded.isEmpty ? null : loaded.first;
    });

    if (template == null) {
      throw ChecklistException.notFound();
    }

    if (!_canReadTemplate(principal, template)) {
      throw ChecklistException.forbidden();
    }

    return template;
  }

  /// Creates a new active Checklist Template at `version = 1`.
  Future<ChecklistTemplate> createTemplate({
    required String actorStaffMemberId,
    required CreateChecklistTemplateRequest request,
  }) async {
    final normalized = _validateAndNormalize(
      title: request.title,
      description: request.description,
      assignedRoles: request.assignedRoles,
      defaultStationId: request.defaultStationId,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
    );

    final nowUtc = _clock().toUtc();

    final created = await _pool.runTx((session) async {
      if (normalized.defaultStationId != null) {
        await _ensureStationExists(session, normalized.defaultStationId!);
      }

      final inserted = await session.execute(
        Sql.named('''
          INSERT INTO checklist_templates (
            title,
            description,
            default_station_id,
            schedule_type,
            open_time,
            due_time,
            weekly_days,
            version,
            is_active,
            created_by_staff_member_id,
            updated_by_staff_member_id,
            created_at,
            updated_at
          )
          VALUES (
            @title,
            @description,
            @defaultStationId,
            @scheduleType,
            @openTime,
            @dueTime,
            @weeklyDays,
            1,
            TRUE,
            @actorId,
            @actorId,
            @nowUtc,
            @nowUtc
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'title': normalized.title,
          'description': TypedValue(Type.text, normalized.description),
          'defaultStationId':
              TypedValue(Type.uuid, normalized.defaultStationId),
          'scheduleType': normalized.scheduleType.wireValue,
          'openTime': TypedValue(Type.time, normalized.openTime),
          'dueTime': TypedValue(Type.time, normalized.dueTime),
          'weeklyDays':
              TypedValue(Type.smallIntegerArray, normalized.weeklyDays),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      final templateId = inserted.first[0]! as String;
      await _replaceTemplateRoles(session, templateId, normalized.roles);
      await _replaceTemplateItems(session, templateId, normalized.items);

      final loaded = await _loadTemplatesByIds(session, <String>[templateId]);
      return loaded.first;
    });

    final onTemplateActivated = _onTemplateActivated;
    if (onTemplateActivated != null &&
        created.scheduleType.requiresTimeWindow) {
      await onTemplateActivated(created.id);
    }

    return created;
  }

  /// Replaces a Checklist Template's definition transactionally and increments
  /// its `version` in place without mutating any existing Checklist Runs.
  Future<ChecklistTemplate> updateTemplate({
    required String actorStaffMemberId,
    required String templateId,
    required UpdateChecklistTemplateRequest request,
  }) async {
    final normalizedId = _requireTemplateUuid(templateId);
    final normalized = _validateAndNormalize(
      title: request.title,
      description: request.description,
      assignedRoles: request.assignedRoles,
      defaultStationId: request.defaultStationId,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
    );

    final nowUtc = _clock().toUtc();

    return _pool.runTx((session) async {
      final existing = await session.execute(
        Sql.named('''
          SELECT id
          FROM checklist_templates
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      if (existing.isEmpty) {
        throw ChecklistException.notFound();
      }

      if (normalized.defaultStationId != null) {
        await _ensureStationExists(session, normalized.defaultStationId!);
      }

      await session.execute(
        Sql.named('''
          UPDATE checklist_templates
          SET title = @title,
              description = @description,
              default_station_id = @defaultStationId,
              schedule_type = @scheduleType,
              open_time = @openTime,
              due_time = @dueTime,
              weekly_days = @weeklyDays,
              version = version + 1,
              updated_by_staff_member_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
          'title': normalized.title,
          'description': TypedValue(Type.text, normalized.description),
          'defaultStationId':
              TypedValue(Type.uuid, normalized.defaultStationId),
          'scheduleType': normalized.scheduleType.wireValue,
          'openTime': TypedValue(Type.time, normalized.openTime),
          'dueTime': TypedValue(Type.time, normalized.dueTime),
          'weeklyDays':
              TypedValue(Type.smallIntegerArray, normalized.weeklyDays),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await _replaceTemplateRoles(session, normalizedId, normalized.roles);
      await _replaceTemplateItems(session, normalizedId, normalized.items);

      final loaded = await _loadTemplatesByIds(session, <String>[normalizedId]);
      return loaded.first;
    });
  }

  /// Marks a Checklist Template inactive (archived) while preserving all
  /// historical Checklist Runs and version numbers.
  Future<ChecklistTemplate> deactivateTemplate({
    required String actorStaffMemberId,
    required String templateId,
  }) {
    return _setActiveState(
      actorStaffMemberId: actorStaffMemberId,
      templateId: templateId,
      isActive: false,
    );
  }

  /// Restores a previously deactivated Checklist Template to active status.
  Future<ChecklistTemplate> reactivateTemplate({
    required String actorStaffMemberId,
    required String templateId,
  }) async {
    final reactivated = await _setActiveState(
      actorStaffMemberId: actorStaffMemberId,
      templateId: templateId,
      isActive: true,
    );

    final onTemplateActivated = _onTemplateActivated;
    if (onTemplateActivated != null &&
        reactivated.scheduleType.requiresTimeWindow) {
      await onTemplateActivated(reactivated.id);
    }

    return reactivated;
  }

  Future<ChecklistTemplate> _setActiveState({
    required String actorStaffMemberId,
    required String templateId,
    required bool isActive,
  }) async {
    final normalizedId = _requireTemplateUuid(templateId);
    final nowUtc = _clock().toUtc();

    return _pool.runTx((session) async {
      final updated = await session.execute(
        Sql.named('''
          UPDATE checklist_templates
          SET is_active = @isActive,
              updated_by_staff_member_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @id
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
          'isActive': isActive,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );
      if (updated.isEmpty) {
        throw ChecklistException.notFound();
      }

      final loaded = await _loadTemplatesByIds(session, <String>[normalizedId]);
      return loaded.first;
    });
  }

  Future<void> _ensureStationExists(Session session, String stationId) async {
    final rows = await session.execute(
      Sql.named('SELECT 1 FROM stations WHERE id = @id LIMIT 1'),
      parameters: <String, Object?>{'id': TypedValue(Type.uuid, stationId)},
    );
    if (rows.isEmpty) {
      throw ChecklistException.validation('Default Station was not found.');
    }
  }

  Future<void> _replaceTemplateRoles(
    Session session,
    String templateId,
    List<StaffRole> roles,
  ) async {
    await session.execute(
      Sql.named(
        'DELETE FROM checklist_template_roles WHERE template_id = @id',
      ),
      parameters: <String, Object?>{'id': TypedValue(Type.uuid, templateId)},
    );
    for (final role in roles) {
      await session.execute(
        Sql.named('''
          INSERT INTO checklist_template_roles (template_id, role_name)
          VALUES (@templateId, @roleName)
        '''),
        parameters: <String, Object?>{
          'templateId': TypedValue(Type.uuid, templateId),
          'roleName': role.wireValue,
        },
      );
    }
  }

  Future<void> _replaceTemplateItems(
    Session session,
    String templateId,
    List<_NormalizedTemplateItem> items,
  ) async {
    await session.execute(
      Sql.named(
        'DELETE FROM checklist_template_items WHERE template_id = @id',
      ),
      parameters: <String, Object?>{'id': TypedValue(Type.uuid, templateId)},
    );
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      await session.execute(
        Sql.named('''
          INSERT INTO checklist_template_items (
            template_id,
            sort_order,
            label,
            item_type,
            measurement_unit,
            min_value,
            max_value,
            photo_requirement,
            is_required
          )
          VALUES (
            @templateId,
            @sortOrder,
            @label,
            @itemType,
            @measurementUnit,
            @minValue,
            @maxValue,
            @photoRequirement,
            @isRequired
          )
        '''),
        parameters: <String, Object?>{
          'templateId': TypedValue(Type.uuid, templateId),
          'sortOrder': i,
          'label': item.label,
          'itemType': item.itemType.wireValue,
          'measurementUnit': TypedValue(Type.text, item.measurementUnit),
          'minValue': TypedValue(Type.double, item.minValue),
          'maxValue': TypedValue(Type.double, item.maxValue),
          'photoRequirement': item.photoRequirement.wireValue,
          'isRequired': item.isRequired,
        },
      );
    }
  }

  Future<List<ChecklistTemplate>> _loadTemplatesByIds(
    Session session,
    List<String> templateIds,
  ) async {
    if (templateIds.isEmpty) {
      return const <ChecklistTemplate>[];
    }

    final idsParam = TypedValue(Type.uuidArray, templateIds);

    final templateRows = await session.execute(
      Sql.named('''
        SELECT
          t.id,
          t.title,
          t.description,
          t.default_station_id,
          s.name,
          t.schedule_type,
          TO_CHAR(t.open_time, 'HH24:MI'),
          TO_CHAR(t.due_time, 'HH24:MI'),
          t.weekly_days,
          t.version,
          t.is_active,
          t.created_at,
          t.updated_at
        FROM checklist_templates t
        LEFT JOIN stations s ON s.id = t.default_station_id
        WHERE t.id = ANY(@ids)
      '''),
      parameters: <String, Object?>{'ids': idsParam},
    );

    if (templateRows.isEmpty) {
      return const <ChecklistTemplate>[];
    }

    final roleRows = await session.execute(
      Sql.named('''
        SELECT template_id, role_name
        FROM checklist_template_roles
        WHERE template_id = ANY(@ids)
      '''),
      parameters: <String, Object?>{'ids': idsParam},
    );

    final rolesByTemplateId = <String, Set<StaffRole>>{};
    for (final row in roleRows) {
      final tid = row[0]! as String;
      final role = StaffRole.tryFromWireValue(row[1]! as String);
      if (role != null) {
        rolesByTemplateId.putIfAbsent(tid, () => <StaffRole>{}).add(role);
      }
    }

    final itemRows = await session.execute(
      Sql.named('''
        SELECT
          id,
          template_id,
          sort_order,
          label,
          item_type,
          measurement_unit,
          min_value,
          max_value,
          photo_requirement,
          is_required
        FROM checklist_template_items
        WHERE template_id = ANY(@ids)
        ORDER BY template_id ASC, sort_order ASC
      '''),
      parameters: <String, Object?>{'ids': idsParam},
    );

    final itemsByTemplateId = <String, List<ChecklistTemplateItem>>{};
    for (final row in itemRows) {
      final tid = row[1]! as String;
      itemsByTemplateId.putIfAbsent(tid, () => <ChecklistTemplateItem>[]).add(
            ChecklistTemplateItem(
              id: row[0]! as String,
              sortOrder: row[2]! as int,
              label: row[3]! as String,
              itemType: ChecklistItemType.fromWireValue(row[4]! as String),
              measurementUnit: row[5] as String?,
              minValue: (row[6] as num?)?.toDouble(),
              maxValue: (row[7] as num?)?.toDouble(),
              photoRequirement: ChecklistPhotoRequirement.fromWireValue(
                row[8]! as String,
              ),
              isRequired: row[9]! as bool,
            ),
          );
    }

    final templatesById = <String, ChecklistTemplate>{};
    for (final row in templateRows) {
      final id = row[0]! as String;
      final roleSet = rolesByTemplateId[id] ?? const <StaffRole>{};
      final orderedRoles =
          StaffRole.values.where(roleSet.contains).toList(growable: false);
      final rawWeeklyDays = row[8] as List<Object?>?;
      final weeklyDays = rawWeeklyDays
          ?.map((value) => (value! as num).toInt())
          .toList(growable: false);

      templatesById[id] = ChecklistTemplate(
        id: id,
        title: row[1]! as String,
        description: row[2] as String?,
        defaultStationId: row[3] as String?,
        defaultStationName: row[4] as String?,
        scheduleType: ChecklistScheduleType.fromWireValue(row[5]! as String),
        openTime: row[6] as String?,
        dueTime: row[7] as String?,
        weeklyDays: weeklyDays,
        version: row[9]! as int,
        isActive: row[10]! as bool,
        assignedRoles: orderedRoles,
        items: List<ChecklistTemplateItem>.unmodifiable(
          itemsByTemplateId[id] ?? const <ChecklistTemplateItem>[],
        ),
        createdAtUtc: (row[11]! as DateTime).toUtc(),
        updatedAtUtc: (row[12]! as DateTime).toUtc(),
      );
    }

    return <ChecklistTemplate>[
      for (final id in templateIds)
        if (templatesById.containsKey(id)) templatesById[id]!,
    ];
  }

  bool _canReadTemplate(
    RequestPrincipal principal,
    ChecklistTemplate template,
  ) {
    switch (principal) {
      case IndividualPrincipal(:final staffMember):
        if (staffMember.hasAnyRole(
          const <StaffRole>[StaffRole.admin, StaffRole.manager],
        )) {
          return true;
        }
        return template.isActive &&
            staffMember.hasAnyRole(template.assignedRoles);
      case StationPrincipal(:final stationId, :final station):
        if (!template.isActive) return false;
        if (template.defaultStationId == stationId) return true;
        final viewRole = _stationViewRole(station?.defaultView);
        return viewRole != null && template.assignedRoles.contains(viewRole);
    }
  }

  StaffRole? _stationViewRole(StationDefaultView? defaultView) {
    return switch (defaultView) {
      StationDefaultView.kitchen => StaffRole.cook,
      StationDefaultView.packaging => StaffRole.packager,
      null => null,
    };
  }

  String _requireTemplateUuid(String templateId) {
    final trimmed = templateId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw ChecklistException.notFound();
    }
    return trimmed;
  }

  _NormalizedTemplatePayload _validateAndNormalize({
    required String title,
    required List<StaffRole> assignedRoles,
    required ChecklistScheduleType scheduleType,
    required List<ChecklistTemplateItemInput> items,
    String? description,
    String? defaultStationId,
    String? openTime,
    String? dueTime,
    List<int>? weeklyDays,
  }) {
    final validationError = validateChecklistTemplateInput(
      title: title,
      assignedRoles: assignedRoles,
      scheduleType: scheduleType,
      openTime: openTime,
      dueTime: dueTime,
      weeklyDays: weeklyDays,
      items: items,
    );
    if (validationError != null) {
      throw ChecklistException.validation(validationError);
    }

    final trimmedStationId = defaultStationId?.trim();
    final String? normalizedStationId;
    if (trimmedStationId == null || trimmedStationId.isEmpty) {
      normalizedStationId = null;
    } else if (!_uuidPattern.hasMatch(trimmedStationId)) {
      throw ChecklistException.validation(
        'Field "defaultStationId" must be a valid Station ID.',
      );
    } else {
      normalizedStationId = trimmedStationId;
    }

    final trimmedDescription = description?.trim();
    final normalizedDescription =
        (trimmedDescription == null || trimmedDescription.isEmpty)
            ? null
            : trimmedDescription;

    final roleSet = assignedRoles.toSet();
    final orderedRoles =
        StaffRole.values.where(roleSet.contains).toList(growable: false);

    Time? parsedOpenTime;
    Time? parsedDueTime;
    if (scheduleType.requiresTimeWindow) {
      final open = tryParseChecklistLocalTime(openTime!)!;
      final due = tryParseChecklistLocalTime(dueTime!)!;
      parsedOpenTime = Time(open.hour, open.minute);
      parsedDueTime = Time(due.hour, due.minute);
    }

    List<int>? normalizedWeeklyDays;
    if (scheduleType == ChecklistScheduleType.weekly) {
      final sortedDays = weeklyDays!.toSet().toList()..sort();
      normalizedWeeklyDays = List<int>.unmodifiable(sortedDays);
    }

    final normalizedItems = items.map((item) {
      final isMeasurement = item.itemType == ChecklistItemType.measurement;
      return _NormalizedTemplateItem(
        label: item.label.trim(),
        itemType: item.itemType,
        measurementUnit: isMeasurement ? item.measurementUnit!.trim() : null,
        minValue: isMeasurement ? item.minValue : null,
        maxValue: isMeasurement ? item.maxValue : null,
        photoRequirement: item.photoRequirement,
        isRequired: item.isRequired,
      );
    }).toList(growable: false);

    return _NormalizedTemplatePayload(
      title: title.trim(),
      description: normalizedDescription,
      roles: orderedRoles,
      defaultStationId: normalizedStationId,
      scheduleType: scheduleType,
      openTime: parsedOpenTime,
      dueTime: parsedDueTime,
      weeklyDays: normalizedWeeklyDays,
      items: normalizedItems,
    );
  }
}

class _NormalizedTemplatePayload {
  const _NormalizedTemplatePayload({
    required this.title,
    required this.description,
    required this.roles,
    required this.defaultStationId,
    required this.scheduleType,
    required this.openTime,
    required this.dueTime,
    required this.weeklyDays,
    required this.items,
  });

  final String title;
  final String? description;
  final List<StaffRole> roles;
  final String? defaultStationId;
  final ChecklistScheduleType scheduleType;
  final Time? openTime;
  final Time? dueTime;
  final List<int>? weeklyDays;
  final List<_NormalizedTemplateItem> items;
}

class _NormalizedTemplateItem {
  const _NormalizedTemplateItem({
    required this.label,
    required this.itemType,
    required this.measurementUnit,
    required this.minValue,
    required this.maxValue,
    required this.photoRequirement,
    required this.isRequired,
  });

  final String label;
  final ChecklistItemType itemType;
  final String? measurementUnit;
  final double? minValue;
  final double? maxValue;
  final ChecklistPhotoRequirement photoRequirement;
  final bool isRequired;
}
