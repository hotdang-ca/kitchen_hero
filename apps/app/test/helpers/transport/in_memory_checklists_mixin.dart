part of '../app_test_harness.dart';

mixin _InMemoryChecklistsMixin on _InMemoryTransportBase {
  @override
  Future<List<ChecklistTemplate>> listChecklistTemplates({
    required String token,
    bool includeInactive = false,
  }) async {
    final List<ChecklistTemplate> visible;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      visible = _templatesById.values
          .where(
            (t) =>
                t.isActive &&
                (t.defaultStationId == station.id ||
                    t.assignedRoles.contains(viewRole)),
          )
          .toList();
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      final staff = identity.staffMember;
      final isPrivileged = staff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      if (isPrivileged) {
        visible = _templatesById.values
            .where((t) => includeInactive || t.isActive)
            .toList();
      } else {
        visible = _templatesById.values
            .where((t) => t.isActive && staff.hasAnyRole(t.assignedRoles))
            .toList();
      }
    }

    visible.sort((a, b) {
      if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
      final titleCompare =
          a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return titleCompare != 0 ? titleCompare : a.id.compareTo(b.id);
    });
    return List<ChecklistTemplate>.unmodifiable(visible);
  }

  @override
  Future<ChecklistTemplate> fetchChecklistTemplate({
    required String token,
    required String templateId,
  }) async {
    final existing = _templatesById[templateId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      final allowed = existing.isActive &&
          (existing.defaultStationId == station.id ||
              existing.assignedRoles.contains(viewRole));
      if (!allowed) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.forbidden,
            message:
                'You do not have permission to access this Checklist Template.',
          ),
        );
      }
      return existing;
    }

    final identity = await fetchCurrentIdentity(accessToken: token);
    final staff = identity.staffMember;
    final isPrivileged = staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged &&
        (!existing.isActive || !staff.hasAnyRole(existing.assignedRoles))) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message:
              'You do not have permission to access this Checklist Template.',
        ),
      );
    }
    return existing;
  }

  @override
  Future<ChecklistTemplate> createChecklistTemplate({
    required String accessToken,
    required CreateChecklistTemplateRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final validationError = validateChecklistTemplateInput(
      title: request.title,
      assignedRoles: request.assignedRoles,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
    );
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: validationError,
        ),
      );
    }

    final station = _resolveOptionalStation(request.defaultStationId);
    final id = 'template-${++_templateSequence}';
    final nowUtc = DateTime.utc(2026, 12, 9, 14, _templateSequence);
    final template = _buildFakeTemplate(
      id: id,
      title: request.title,
      description: request.description,
      assignedRoles: request.assignedRoles,
      station: station,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
      version: 1,
      isActive: true,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _templatesById[id] = template;
    return template;
  }

  @override
  Future<ChecklistTemplate> updateChecklistTemplate({
    required String accessToken,
    required String templateId,
    required UpdateChecklistTemplateRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final existing = _templatesById[templateId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }
    final validationError = validateChecklistTemplateInput(
      title: request.title,
      assignedRoles: request.assignedRoles,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
    );
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: validationError,
        ),
      );
    }

    final station = _resolveOptionalStation(request.defaultStationId);
    final updated = _buildFakeTemplate(
      id: existing.id,
      title: request.title,
      description: request.description,
      assignedRoles: request.assignedRoles,
      station: station,
      scheduleType: request.scheduleType,
      openTime: request.openTime,
      dueTime: request.dueTime,
      weeklyDays: request.weeklyDays,
      items: request.items,
      version: existing.version + 1,
      isActive: existing.isActive,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: existing.updatedAtUtc.add(const Duration(minutes: 1)),
    );
    _templatesById[existing.id] = updated;
    return updated;
  }

  @override
  Future<ChecklistTemplate> deactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  }) async {
    _requireAdminAccessToken(accessToken);
    return _setFakeTemplateActive(templateId, isActive: false);
  }

  @override
  Future<ChecklistTemplate> reactivateChecklistTemplate({
    required String accessToken,
    required String templateId,
  }) async {
    _requireAdminAccessToken(accessToken);
    return _setFakeTemplateActive(templateId, isActive: true);
  }

  ChecklistTemplate _setFakeTemplateActive(
    String templateId, {
    required bool isActive,
  }) {
    final existing = _templatesById[templateId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }
    final updated = ChecklistTemplate(
      id: existing.id,
      title: existing.title,
      description: existing.description,
      assignedRoles: existing.assignedRoles,
      defaultStationId: existing.defaultStationId,
      defaultStationName: existing.defaultStationName,
      scheduleType: existing.scheduleType,
      openTime: existing.openTime,
      dueTime: existing.dueTime,
      weeklyDays: existing.weeklyDays,
      version: existing.version,
      isActive: isActive,
      items: existing.items,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: existing.updatedAtUtc.add(const Duration(minutes: 1)),
    );
    _templatesById[existing.id] = updated;
    return updated;
  }

  _FakeStationRecord? _resolveOptionalStation(String? stationId) {
    final trimmed = stationId?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final station = _stationsById[trimmed];
    if (station == null) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Default Station was not found.',
        ),
      );
    }
    return station;
  }

  ChecklistTemplate _buildFakeTemplate({
    required String id,
    required String title,
    required String? description,
    required List<StaffRole> assignedRoles,
    required _FakeStationRecord? station,
    required ChecklistScheduleType scheduleType,
    required String? openTime,
    required String? dueTime,
    required List<int>? weeklyDays,
    required List<ChecklistTemplateItemInput> items,
    required int version,
    required bool isActive,
    required DateTime createdAtUtc,
    required DateTime updatedAtUtc,
  }) {
    final trimmedDesc = description?.trim();
    final roleSet = assignedRoles.toSet();
    final orderedRoles =
        StaffRole.values.where(roleSet.contains).toList(growable: false);
    final sortedDays = scheduleType == ChecklistScheduleType.weekly
        ? (weeklyDays!.toSet().toList()..sort())
        : null;

    final builtItems = <ChecklistTemplateItem>[
      for (var i = 0; i < items.length; i++)
        ChecklistTemplateItem(
          id: 'tpl-item-${++_templateItemSequence}',
          sortOrder: i,
          label: items[i].label.trim(),
          itemType: items[i].itemType,
          measurementUnit: items[i].itemType == ChecklistItemType.measurement
              ? items[i].measurementUnit!.trim()
              : null,
          minValue: items[i].itemType == ChecklistItemType.measurement
              ? items[i].minValue
              : null,
          maxValue: items[i].itemType == ChecklistItemType.measurement
              ? items[i].maxValue
              : null,
          photoRequirement: items[i].photoRequirement,
          isRequired: items[i].isRequired,
        ),
    ];

    return ChecklistTemplate(
      id: id,
      title: title.trim(),
      description:
          (trimmedDesc == null || trimmedDesc.isEmpty) ? null : trimmedDesc,
      assignedRoles: orderedRoles,
      defaultStationId: station?.id,
      defaultStationName: station?.name,
      scheduleType: scheduleType,
      openTime: scheduleType.requiresTimeWindow ? openTime?.trim() : null,
      dueTime: scheduleType.requiresTimeWindow ? dueTime?.trim() : null,
      weeklyDays: sortedDays,
      version: version,
      isActive: isActive,
      items: builtItems,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
  }

  /// Seeds a Checklist Run directly into the in-memory fake (e.g. scheduled
  /// runs or historical prior-day runs) and optionally broadcasts a real-time
  /// `checklist.run_created` event to connected `checklists` subscribers.
  ChecklistRunDetail seedChecklistRun({
    required ChecklistTemplate template,
    ChecklistRunType runType = ChecklistRunType.scheduled,
    String? scheduledDate,
    ChecklistRunStatus status = ChecklistRunStatus.open,
    DateTime? dueAtUtc,
    DateTime? completedAtUtc,
    int resolvedRequiredItemsCount = 0,
    bool broadcast = false,
  }) {
    final runId = 'run-${++_runSequence}';
    final date = scheduledDate ?? fakeTodayBistroDate;
    final openedAt = fakeNowUtc;
    var resolvedSoFar = 0;
    final items = <ChecklistRunItem>[
      for (final tplItem in template.items)
        () {
          final shouldResolve =
              tplItem.isRequired && resolvedSoFar < resolvedRequiredItemsCount;
          if (shouldResolve) {
            resolvedSoFar += 1;
          }
          final state = shouldResolve
              ? (tplItem.itemType == ChecklistItemType.measurement
                  ? ChecklistRunItemState.measured
                  : ChecklistRunItemState.checked)
              : ChecklistRunItemState.pending;
          return ChecklistRunItem(
            id: 'run-item-${++_runItemSequence}',
            runId: runId,
            templateItemId: tplItem.id,
            sortOrder: tplItem.sortOrder,
            label: tplItem.label,
            itemType: tplItem.itemType,
            measurementUnit: tplItem.measurementUnit,
            minValue: tplItem.minValue,
            maxValue: tplItem.maxValue,
            photoRequirement: tplItem.photoRequirement,
            isRequired: tplItem.isRequired,
            state: state,
            measurementValue:
                state == ChecklistRunItemState.measured ? 2.0 : null,
            isOutOfRange: false,
          );
        }(),
    ];

    final requiredCount = items.where((i) => i.isRequired).length;
    final resolvedRequiredCount =
        items.where((i) => i.isRequired && i.state.isResolved).length;

    final summary = ChecklistRunSummary(
      id: runId,
      templateId: template.id,
      templateVersion: template.version,
      title: template.title,
      description: template.description,
      defaultStationId: template.defaultStationId,
      defaultStationName: template.defaultStationName,
      assignedRoles: template.assignedRoles,
      runType: runType,
      scheduledDate: date,
      status: status,
      openedAtUtc: openedAt,
      dueAtUtc: dueAtUtc,
      completedAtUtc: completedAtUtc ??
          (status.isCompleted
              ? openedAt.add(const Duration(minutes: 15))
              : null),
      totalItemsCount: items.length,
      requiredItemsCount: requiredCount,
      resolvedRequiredItemsCount: resolvedRequiredCount,
      createdAtUtc: openedAt,
      updatedAtUtc: openedAt,
    );
    final detail = ChecklistRunDetail(run: summary, items: items);
    _runsById[runId] = detail;

    if (broadcast) {
      broadcastChecklistEvent(
        eventType: RealtimeEventTypes.checklistRunCreated,
        run: summary,
      );
    }
    return detail;
  }

  /// Transitions an existing seeded Checklist Run to `overdue` and broadcasts
  /// `checklist.run_overdue` to connected `checklists` WebSocket subscribers.
  ChecklistRunDetail markChecklistRunOverdue(
    String runId, {
    bool broadcast = true,
  }) {
    final existing = _runsById[runId]!;
    final updatedSummary = ChecklistRunSummary(
      id: existing.run.id,
      templateId: existing.run.templateId,
      templateVersion: existing.run.templateVersion,
      title: existing.run.title,
      description: existing.run.description,
      defaultStationId: existing.run.defaultStationId,
      defaultStationName: existing.run.defaultStationName,
      assignedRoles: existing.run.assignedRoles,
      runType: existing.run.runType,
      scheduledDate: existing.run.scheduledDate,
      status: ChecklistRunStatus.overdue,
      openedAtUtc: existing.run.openedAtUtc,
      dueAtUtc: existing.run.dueAtUtc,
      startedByStaffMemberId: existing.run.startedByStaffMemberId,
      startedByStaffMemberName: existing.run.startedByStaffMemberName,
      startedAtStationId: existing.run.startedAtStationId,
      totalItemsCount: existing.run.totalItemsCount,
      requiredItemsCount: existing.run.requiredItemsCount,
      resolvedRequiredItemsCount: existing.run.resolvedRequiredItemsCount,
      outOfRangeItemsCount: existing.run.outOfRangeItemsCount,
      createdAtUtc: existing.run.createdAtUtc,
      updatedAtUtc: fakeNowUtc,
    );
    final updated = ChecklistRunDetail(
      run: updatedSummary,
      items: existing.items,
    );
    _runsById[runId] = updated;
    if (broadcast) {
      broadcastChecklistEvent(
        eventType: RealtimeEventTypes.checklistRunOverdue,
        run: updatedSummary,
      );
    }
    return updated;
  }

  /// Broadcasts a typed `checklists` topic event to all connected sockets
  /// subscribed to [EventTopic.checklists].
  void broadcastChecklistEvent({
    required String eventType,
    required ChecklistRunSummary run,
  }) {
    final envelope = RealtimeEventEnvelope(
      id: 'evt-${++_eventSequence}',
      topic: EventTopic.checklists,
      eventType: eventType,
      timestampUtc: fakeNowUtc,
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
    for (final socket in List<FakeRealtimeSocket>.of(_activeRealtimeSockets)) {
      if (socket.subscribedTopics.contains(EventTopic.checklists)) {
        socket.emitServerMessage(EventServerMessage(event: envelope));
      }
    }
  }

  @override
  Future<ChecklistRunListResponse> listChecklistRuns({
    required String token,
    String? date,
  }) async {
    final trimmedDate = date?.trim();
    if (trimmedDate != null &&
        trimmedDate.isNotEmpty &&
        !isValidChecklistDate(trimmedDate)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Query parameter "date" must be a valid calendar date in '
              'YYYY-MM-DD format.',
        ),
      );
    }

    final targetDate = (trimmedDate == null || trimmedDate.isEmpty)
        ? fakeTodayBistroDate
        : trimmedDate;

    final List<ChecklistRunSummary> visible;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      visible = _runsById.values
          .map((d) => d.run)
          .where(
            (r) =>
                r.scheduledDate == targetDate &&
                (r.defaultStationId == station.id ||
                    r.assignedRoles.contains(viewRole)),
          )
          .toList();
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      final staff = identity.staffMember;
      final isPrivileged = staff.hasAnyRole(
        const <StaffRole>[StaffRole.admin, StaffRole.manager],
      );
      visible = _runsById.values
          .map((d) => d.run)
          .where(
            (r) =>
                r.scheduledDate == targetDate &&
                (isPrivileged || staff.hasAnyRole(r.assignedRoles)),
          )
          .toList();
    }

    int statusOrder(ChecklistRunStatus status) {
      return switch (status) {
        ChecklistRunStatus.overdue => 0,
        ChecklistRunStatus.open => 1,
        ChecklistRunStatus.completed => 2,
        ChecklistRunStatus.completedLate => 3,
      };
    }

    visible.sort((a, b) {
      final sCmp = statusOrder(a.status).compareTo(statusOrder(b.status));
      if (sCmp != 0) return sCmp;
      if (a.dueAtUtc != null && b.dueAtUtc != null) {
        final dCmp = a.dueAtUtc!.compareTo(b.dueAtUtc!);
        if (dCmp != 0) return dCmp;
      } else if (a.dueAtUtc != null) {
        return -1;
      } else if (b.dueAtUtc != null) {
        return 1;
      }
      final oCmp = a.openedAtUtc.compareTo(b.openedAtUtc);
      if (oCmp != 0) return oCmp;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    return ChecklistRunListResponse(
      date: targetDate,
      todayDate: fakeTodayBistroDate,
      bistroTimezone: fakeBistroTimezone,
      runs: List<ChecklistRunSummary>.unmodifiable(visible),
    );
  }

  @override
  Future<ChecklistRunDetail> fetchChecklistRun({
    required String token,
    required String runId,
  }) async {
    final detail = _runsById[runId];
    if (detail == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final viewRole = station.defaultView == StationDefaultView.kitchen
          ? StaffRole.cook
          : StaffRole.packager;
      final allowed = detail.run.defaultStationId == station.id ||
          detail.run.assignedRoles.contains(viewRole);
      if (!allowed) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.forbidden,
            message: 'You do not have permission to access this Checklist Run.',
          ),
        );
      }
      return detail;
    }

    final identity = await fetchCurrentIdentity(accessToken: token);
    final staff = identity.staffMember;
    final isPrivileged = staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !staff.hasAnyRole(detail.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'You do not have permission to access this Checklist Run.',
        ),
      );
    }
    return detail;
  }

  @override
  Future<ChecklistRunDetail> startAdHocChecklistRun({
    required String token,
    required StartAdHocChecklistRunRequest request,
    String? actingStaffToken,
  }) async {
    late final StaffMemberProfile actingStaff;
    String? stationId;

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'An acting Staff Member PIN verification is required.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      actingStaff = account.profile;
      stationId = station.id;
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      actingStaff = identity.staffMember;
    }

    final template = _templatesById[request.templateId];
    if (template == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Template not found.',
        ),
      );
    }

    final isPrivileged = actingStaff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !actingStaff.hasAnyRole(template.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message:
              'Your assigned Roles do not permit starting a Checklist Run from '
              'this Checklist Template.',
        ),
      );
    }
    if (!template.isActive) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.templateInactive,
          message: 'Cannot start a Checklist Run from an inactive Checklist '
              'Template.',
        ),
      );
    }

    final runId = 'run-${++_runSequence}';
    final items = template.items
        .map(
          (tplItem) => ChecklistRunItem(
            id: 'run-item-${++_runItemSequence}',
            runId: runId,
            templateItemId: tplItem.id,
            sortOrder: tplItem.sortOrder,
            label: tplItem.label,
            itemType: tplItem.itemType,
            measurementUnit: tplItem.measurementUnit,
            minValue: tplItem.minValue,
            maxValue: tplItem.maxValue,
            photoRequirement: tplItem.photoRequirement,
            isRequired: tplItem.isRequired,
            state: ChecklistRunItemState.pending,
            isOutOfRange: false,
          ),
        )
        .toList(growable: false);
    final summary = ChecklistRunSummary(
      id: runId,
      templateId: template.id,
      templateVersion: template.version,
      title: template.title,
      description: template.description,
      defaultStationId: template.defaultStationId,
      defaultStationName: template.defaultStationName,
      assignedRoles: template.assignedRoles,
      runType: ChecklistRunType.adHoc,
      scheduledDate: fakeTodayBistroDate,
      status: ChecklistRunStatus.open,
      openedAtUtc: fakeNowUtc,
      dueAtUtc: request.dueAtUtc?.toUtc(),
      startedByStaffMemberId: actingStaff.id,
      startedByStaffMemberName: actingStaff.displayName,
      startedAtStationId: stationId,
      totalItemsCount: items.length,
      requiredItemsCount: items.where((i) => i.isRequired).length,
      resolvedRequiredItemsCount: 0,
      createdAtUtc: fakeNowUtc,
      updatedAtUtc: fakeNowUtc,
    );
    final detail = ChecklistRunDetail(run: summary, items: items);
    _runsById[runId] = detail;
    broadcastChecklistEvent(
      eventType: RealtimeEventTypes.checklistRunCreated,
      run: summary,
    );
    return detail;
  }

  @override
  Future<ChecklistRunDetail> updateChecklistRunItem({
    required String token,
    required String runId,
    required String itemId,
    required UpdateChecklistRunItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    late final StaffMemberProfile actingStaff;
    String? stationId;
    String? stationName;

    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'An acting Staff Member PIN verification is required.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      actingStaff = account.profile;
      stationId = station.id;
      stationName = station.name;
    } else {
      final identity = await fetchCurrentIdentity(accessToken: token);
      actingStaff = identity.staffMember;
    }

    final existing = _runsById[runId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    final isPrivileged = actingStaff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !actingStaff.hasAnyRole(existing.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Your assigned Roles do not permit updating items on this '
              'Checklist Run.',
        ),
      );
    }

    if (existing.run.status.isCompleted &&
        existing.run.scheduledDate.compareTo(fakeTodayBistroDate) < 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.checklistRunLocked,
          message:
              'Completed Checklist Runs from prior business days are locked '
              'read-only.',
        ),
      );
    }

    final itemIndex = existing.items.indexWhere((i) => i.id == itemId);
    if (itemIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }

    final currentItem = existing.items[itemIndex];
    final validationError = validateChecklistRunItemUpdate(
      itemType: currentItem.itemType,
      request: request,
    );
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: validationError,
        ),
      );
    }

    if (currentItem.photoRequirement == ChecklistPhotoRequirement.required &&
        (request.state == ChecklistRunItemState.checked ||
            request.state == ChecklistRunItemState.measured) &&
        currentItem.photos.isEmpty) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.photoRequired,
          message:
              'At least one photo is required before completing this item.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(seconds: ++_eventSequence));
    final trimmedNote = request.note?.trim();
    final normalizedNote =
        (trimmedNote == null || trimmedNote.isEmpty) ? null : trimmedNote;
    final trimmedReason = request.reason?.trim();
    final normalizedReason =
        (trimmedReason == null || trimmedReason.isEmpty) ? null : trimmedReason;
    final naReason = request.state == ChecklistRunItemState.notApplicable
        ? normalizedReason
        : null;
    final newMeasurementValue = request.state == ChecklistRunItemState.measured
        ? request.measurementValue
        : null;
    final isOutOfRange = newMeasurementValue != null &&
        isChecklistMeasurementOutOfRange(
          value: newMeasurementValue,
          minValue: currentItem.minValue,
          maxValue: currentItem.maxValue,
        );

    final updatedItem = ChecklistRunItem(
      id: currentItem.id,
      runId: currentItem.runId,
      templateItemId: currentItem.templateItemId,
      sortOrder: currentItem.sortOrder,
      label: currentItem.label,
      itemType: currentItem.itemType,
      measurementUnit: currentItem.measurementUnit,
      minValue: currentItem.minValue,
      maxValue: currentItem.maxValue,
      photoRequirement: currentItem.photoRequirement,
      isRequired: currentItem.isRequired,
      state: request.state,
      measurementValue: newMeasurementValue,
      isOutOfRange: isOutOfRange,
      note: normalizedNote,
      naReason: naReason,
      updatedByStaffMemberId: actingStaff.id,
      updatedByStaffMemberName: actingStaff.displayName,
      updatedAtStationId: stationId,
      updatedAtStationName: stationName,
      updatedAtUtc: nowUtc,
      photos: currentItem.photos,
    );

    final updatedItems = List<ChecklistRunItem>.of(existing.items);
    updatedItems[itemIndex] = updatedItem;

    final totalCount = updatedItems.length;
    final resolvedTotal = updatedItems.where((i) => i.state.isResolved).length;
    final requiredCount = updatedItems.where((i) => i.isRequired).length;
    final resolvedRequired =
        updatedItems.where((i) => i.isRequired && i.state.isResolved).length;
    final outOfRangeCount = updatedItems.where((i) => i.isOutOfRange).length;

    final allRequiredResolved = requiredCount > 0
        ? resolvedRequired == requiredCount
        : (totalCount > 0 && resolvedTotal == totalCount);
    final dueAt = existing.run.dueAtUtc;
    final isPastDue = dueAt != null && !nowUtc.isBefore(dueAt);

    final ChecklistRunStatus nextStatus;
    final DateTime? nextCompletedAt;
    if (allRequiredResolved) {
      if (existing.run.status.isCompleted) {
        nextStatus = existing.run.status;
        nextCompletedAt = existing.run.completedAtUtc ?? nowUtc;
      } else {
        final isLate =
            existing.run.status == ChecklistRunStatus.overdue || isPastDue;
        nextStatus = isLate
            ? ChecklistRunStatus.completedLate
            : ChecklistRunStatus.completed;
        nextCompletedAt = nowUtc;
      }
    } else {
      nextCompletedAt = null;
      if (existing.run.status.isCompleted) {
        nextStatus =
            isPastDue ? ChecklistRunStatus.overdue : ChecklistRunStatus.open;
      } else {
        nextStatus =
            (existing.run.status == ChecklistRunStatus.overdue || isPastDue)
                ? ChecklistRunStatus.overdue
                : ChecklistRunStatus.open;
      }
    }

    final updatedSummary = ChecklistRunSummary(
      id: existing.run.id,
      templateId: existing.run.templateId,
      templateVersion: existing.run.templateVersion,
      title: existing.run.title,
      description: existing.run.description,
      defaultStationId: existing.run.defaultStationId,
      defaultStationName: existing.run.defaultStationName,
      assignedRoles: existing.run.assignedRoles,
      runType: existing.run.runType,
      scheduledDate: existing.run.scheduledDate,
      status: nextStatus,
      openedAtUtc: existing.run.openedAtUtc,
      dueAtUtc: existing.run.dueAtUtc,
      completedAtUtc: nextCompletedAt,
      startedByStaffMemberId: existing.run.startedByStaffMemberId,
      startedByStaffMemberName: existing.run.startedByStaffMemberName,
      startedAtStationId: existing.run.startedAtStationId,
      totalItemsCount: totalCount,
      requiredItemsCount: requiredCount,
      resolvedRequiredItemsCount: resolvedRequired,
      outOfRangeItemsCount: outOfRangeCount,
      createdAtUtc: existing.run.createdAtUtc,
      updatedAtUtc: nowUtc,
    );

    final updatedDetail = ChecklistRunDetail(
      run: updatedSummary,
      items: List<ChecklistRunItem>.unmodifiable(updatedItems),
    );
    _runsById[runId] = updatedDetail;

    final auditEvent = ChecklistItemEvent(
      id: 'item-evt-${++_eventSequence}',
      runId: runId,
      runItemId: itemId,
      itemLabel: currentItem.label,
      eventType: ChecklistItemEventType.stateChanged,
      previousState: currentItem.state,
      newState: request.state,
      previousMeasurementValue: currentItem.measurementValue,
      newMeasurementValue: newMeasurementValue,
      measurementUnit: currentItem.measurementUnit,
      reason: normalizedReason,
      note: normalizedNote,
      staffMemberId: actingStaff.id,
      staffMemberName: actingStaff.displayName,
      stationId: stationId,
      stationName: stationName,
      occurredAtUtc: nowUtc,
    );
    _runEventsByRunId
        .putIfAbsent(runId, () => <ChecklistItemEvent>[])
        .add(auditEvent);

    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'ws-evt-${++_eventSequence}',
        topic: EventTopic.checklists,
        eventType: RealtimeEventTypes.checklistItemUpdated,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': runId,
          'itemId': itemId,
          'runTitle': updatedSummary.title,
          'runStatus': updatedSummary.status.wireValue,
          'resolvedRequiredItemsCount':
              updatedSummary.resolvedRequiredItemsCount,
          'requiredItemsCount': updatedSummary.requiredItemsCount,
          'outOfRangeItemsCount': updatedSummary.outOfRangeItemsCount,
          'previousState': currentItem.state.wireValue,
          'newState': request.state.wireValue,
          if (newMeasurementValue != null)
            'measurementValue': newMeasurementValue,
          'isOutOfRange': isOutOfRange,
          'staffMemberId': actingStaff.id,
          'staffMemberName': actingStaff.displayName,
          if (stationId != null) 'stationId': stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      ),
    );

    if (isOutOfRange) {
      broadcastRealtimeEvent(
        RealtimeEventEnvelope(
          id: 'ws-evt-${++_eventSequence}',
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertMeasurementOutOfRange,
          timestampUtc: nowUtc,
          payload: <String, Object?>{
            'runId': runId,
            'runTitle': updatedSummary.title,
            'itemId': itemId,
            'itemLabel': currentItem.label,
            'measurementValue': newMeasurementValue,
            if (currentItem.measurementUnit != null)
              'measurementUnit': currentItem.measurementUnit,
            if (currentItem.minValue != null) 'minValue': currentItem.minValue,
            if (currentItem.maxValue != null) 'maxValue': currentItem.maxValue,
            'staffMemberId': actingStaff.id,
            'staffMemberName': actingStaff.displayName,
            if (stationId != null) 'stationId': stationId,
            'occurredAtUtc': nowUtc.toIso8601String(),
          },
        ),
      );
    }

    return updatedDetail;
  }

  @override
  Future<List<ChecklistItemEvent>> fetchChecklistRunEvents({
    required String token,
    required String runId,
    String? itemId,
  }) async {
    await fetchChecklistRun(token: token, runId: runId);
    final events = _runEventsByRunId[runId] ?? const <ChecklistItemEvent>[];
    final trimmedItemId = itemId?.trim();
    if (trimmedItemId == null || trimmedItemId.isEmpty) {
      return List<ChecklistItemEvent>.unmodifiable(events);
    }
    return List<ChecklistItemEvent>.unmodifiable(
      events.where((e) => e.runItemId == trimmedItemId),
    );
  }

  @override
  Future<List<ChecklistRunItemPhoto>> listChecklistRunItemPhotos({
    required String token,
    required String runId,
    required String itemId,
  }) async {
    final detail = await fetchChecklistRun(token: token, runId: runId);
    final item = detail.items.where((i) => i.id == itemId).firstOrNull;
    if (item == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }
    return item.photos;
  }

  @override
  Future<ChecklistRunDetail> attachChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required AttachChecklistRunItemPhotoRequest request,
    String? actingStaffToken,
  }) async {
    final acting = await _resolveActingStaff(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final existing = _runsById[runId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    final isPrivileged = acting.staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !acting.staff.hasAnyRole(existing.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Your assigned Roles do not permit attaching photos on '
              'this Checklist Run.',
        ),
      );
    }

    if (existing.run.status.isCompleted &&
        existing.run.scheduledDate.compareTo(fakeTodayBistroDate) < 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.checklistRunLocked,
          message:
              'Completed Checklist Runs from prior business days are locked '
              'read-only.',
        ),
      );
    }

    final itemIndex = existing.items.indexWhere((i) => i.id == itemId);
    if (itemIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }

    final currentItem = existing.items[itemIndex];
    if (currentItem.photoRequirement == ChecklistPhotoRequirement.none) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'This Checklist Run item does not accept photo attachments.',
        ),
      );
    }

    final media = _mediaById[request.mediaObjectId];
    if (media == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Media object not found.',
        ),
      );
    }
    if (!media.summary.contentType.isImage) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message:
              'Only image media objects (JPEG, PNG, or WebP) can be attached '
              'as Checklist Run item photos.',
        ),
      );
    }

    if (currentItem.photos
        .any((photo) => photo.mediaObjectId == request.mediaObjectId)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'This photo is already attached to the Checklist Run item.',
        ),
      );
    }
    if (currentItem.photos.length >= maxChecklistRunItemPhotos) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.photoLimitExceeded,
          message:
              'Cannot attach more than $maxChecklistRunItemPhotos photos to a '
              'single Checklist Run item.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(seconds: ++_eventSequence));
    final photo = ChecklistRunItemPhoto(
      id: 'item-photo-${++_eventSequence}',
      runItemId: itemId,
      mediaObjectId: media.summary.id,
      contentType: media.summary.contentType,
      byteSize: media.summary.byteSize,
      downloadUrl: media.summary.downloadUrl,
      attachedByStaffMemberId: acting.staff.id,
      attachedByStaffMemberName: acting.staff.displayName,
      attachedAtStationId: acting.stationId,
      attachedAtStationName: acting.stationName,
      attachedAtUtc: nowUtc,
    );

    final updatedItem = ChecklistRunItem(
      id: currentItem.id,
      runId: currentItem.runId,
      templateItemId: currentItem.templateItemId,
      sortOrder: currentItem.sortOrder,
      label: currentItem.label,
      itemType: currentItem.itemType,
      measurementUnit: currentItem.measurementUnit,
      minValue: currentItem.minValue,
      maxValue: currentItem.maxValue,
      photoRequirement: currentItem.photoRequirement,
      isRequired: currentItem.isRequired,
      state: currentItem.state,
      measurementValue: currentItem.measurementValue,
      isOutOfRange: currentItem.isOutOfRange,
      note: currentItem.note,
      naReason: currentItem.naReason,
      updatedByStaffMemberId: currentItem.updatedByStaffMemberId,
      updatedByStaffMemberName: currentItem.updatedByStaffMemberName,
      updatedAtStationId: currentItem.updatedAtStationId,
      updatedAtStationName: currentItem.updatedAtStationName,
      updatedAtUtc: currentItem.updatedAtUtc,
      photos: List<ChecklistRunItemPhoto>.unmodifiable(
        <ChecklistRunItemPhoto>[...currentItem.photos, photo],
      ),
    );
    final updatedItems = List<ChecklistRunItem>.of(existing.items);
    updatedItems[itemIndex] = updatedItem;

    final updatedDetail = ChecklistRunDetail(
      run: existing.run,
      items: List<ChecklistRunItem>.unmodifiable(updatedItems),
    );
    _runsById[runId] = updatedDetail;

    _runEventsByRunId.putIfAbsent(runId, () => <ChecklistItemEvent>[]).add(
          ChecklistItemEvent(
            id: 'item-evt-${++_eventSequence}',
            runId: runId,
            runItemId: itemId,
            itemLabel: currentItem.label,
            eventType: ChecklistItemEventType.photoAdded,
            mediaObjectId: media.summary.id,
            staffMemberId: acting.staff.id,
            staffMemberName: acting.staff.displayName,
            stationId: acting.stationId,
            stationName: acting.stationName,
            occurredAtUtc: nowUtc,
          ),
        );

    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'ws-evt-${++_eventSequence}',
        topic: EventTopic.checklists,
        eventType: RealtimeEventTypes.checklistItemUpdated,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': runId,
          'itemId': itemId,
          'runTitle': existing.run.title,
          'runStatus': existing.run.status.wireValue,
          'eventType': ChecklistItemEventType.photoAdded.wireValue,
          'mediaObjectId': media.summary.id,
          'photoCount': updatedItem.photos.length,
          'staffMemberId': acting.staff.id,
          'staffMemberName': acting.staff.displayName,
          if (acting.stationId != null) 'stationId': acting.stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      ),
    );

    return updatedDetail;
  }

  @override
  Future<ChecklistRunDetail> removeChecklistRunItemPhoto({
    required String token,
    required String runId,
    required String itemId,
    required String photoId,
    String? actingStaffToken,
  }) async {
    final acting = await _resolveActingStaff(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final existing = _runsById[runId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run not found.',
        ),
      );
    }

    final isPrivileged = acting.staff.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isPrivileged && !acting.staff.hasAnyRole(existing.run.assignedRoles)) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Your assigned Roles do not permit removing photos on '
              'this Checklist Run.',
        ),
      );
    }

    if (existing.run.status.isCompleted &&
        existing.run.scheduledDate.compareTo(fakeTodayBistroDate) < 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.checklistRunLocked,
          message:
              'Completed Checklist Runs from prior business days are locked '
              'read-only.',
        ),
      );
    }

    final itemIndex = existing.items.indexWhere((i) => i.id == itemId);
    if (itemIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item not found.',
        ),
      );
    }

    final currentItem = existing.items[itemIndex];
    final targetPhoto =
        currentItem.photos.where((p) => p.id == photoId).firstOrNull;
    if (targetPhoto == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Checklist Run item photo not found.',
        ),
      );
    }

    if (currentItem.photoRequirement == ChecklistPhotoRequirement.required &&
        (currentItem.state == ChecklistRunItemState.checked ||
            currentItem.state == ChecklistRunItemState.measured) &&
        currentItem.photos.length <= 1) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.photoRequired,
          message: 'Cannot remove the final remaining photo while this '
              'required-photo item is checked or measured.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(seconds: ++_eventSequence));
    final remainingPhotos = currentItem.photos
        .where((p) => p.id != photoId)
        .toList(growable: false);
    final updatedItem = ChecklistRunItem(
      id: currentItem.id,
      runId: currentItem.runId,
      templateItemId: currentItem.templateItemId,
      sortOrder: currentItem.sortOrder,
      label: currentItem.label,
      itemType: currentItem.itemType,
      measurementUnit: currentItem.measurementUnit,
      minValue: currentItem.minValue,
      maxValue: currentItem.maxValue,
      photoRequirement: currentItem.photoRequirement,
      isRequired: currentItem.isRequired,
      state: currentItem.state,
      measurementValue: currentItem.measurementValue,
      isOutOfRange: currentItem.isOutOfRange,
      note: currentItem.note,
      naReason: currentItem.naReason,
      updatedByStaffMemberId: currentItem.updatedByStaffMemberId,
      updatedByStaffMemberName: currentItem.updatedByStaffMemberName,
      updatedAtStationId: currentItem.updatedAtStationId,
      updatedAtStationName: currentItem.updatedAtStationName,
      updatedAtUtc: currentItem.updatedAtUtc,
      photos: remainingPhotos,
    );
    final updatedItems = List<ChecklistRunItem>.of(existing.items);
    updatedItems[itemIndex] = updatedItem;

    final updatedDetail = ChecklistRunDetail(
      run: existing.run,
      items: List<ChecklistRunItem>.unmodifiable(updatedItems),
    );
    _runsById[runId] = updatedDetail;

    _runEventsByRunId.putIfAbsent(runId, () => <ChecklistItemEvent>[]).add(
          ChecklistItemEvent(
            id: 'item-evt-${++_eventSequence}',
            runId: runId,
            runItemId: itemId,
            itemLabel: currentItem.label,
            eventType: ChecklistItemEventType.photoRemoved,
            mediaObjectId: targetPhoto.mediaObjectId,
            staffMemberId: acting.staff.id,
            staffMemberName: acting.staff.displayName,
            stationId: acting.stationId,
            stationName: acting.stationName,
            occurredAtUtc: nowUtc,
          ),
        );

    broadcastRealtimeEvent(
      RealtimeEventEnvelope(
        id: 'ws-evt-${++_eventSequence}',
        topic: EventTopic.checklists,
        eventType: RealtimeEventTypes.checklistItemUpdated,
        timestampUtc: nowUtc,
        payload: <String, Object?>{
          'runId': runId,
          'itemId': itemId,
          'runTitle': existing.run.title,
          'runStatus': existing.run.status.wireValue,
          'eventType': ChecklistItemEventType.photoRemoved.wireValue,
          'mediaObjectId': targetPhoto.mediaObjectId,
          'photoCount': remainingPhotos.length,
          'staffMemberId': acting.staff.id,
          'staffMemberName': acting.staff.displayName,
          if (acting.stationId != null) 'stationId': acting.stationId,
          'occurredAtUtc': nowUtc.toIso8601String(),
        },
      ),
    );

    return updatedDetail;
  }

  Future<
      ({
        StaffMemberProfile staff,
        String? stationId,
        String? stationName,
      })> _resolveActingStaff({
    required String token,
    String? actingStaffToken,
  }) async {
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      final trimmedActing = actingStaffToken?.trim();
      if (trimmedActing == null || trimmedActing.isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'An acting Staff Member PIN verification is required.',
          ),
        );
      }
      final actingRecord = _actingTokens[trimmedActing];
      if (actingRecord == null) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid acting Staff Member token.',
          ),
        );
      }
      if (actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token does not match this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.staffDeactivated,
            message: 'This Staff Member account has been deactivated.',
          ),
        );
      }
      return (
        staff: account.profile,
        stationId: station.id,
        stationName: station.name,
      );
    }
    final identity = await fetchCurrentIdentity(accessToken: token);
    return (
      staff: identity.staffMember,
      stationId: null,
      stationName: null,
    );
  }
}
