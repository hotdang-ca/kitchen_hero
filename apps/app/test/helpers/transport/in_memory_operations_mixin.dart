part of '../app_test_harness.dart';

mixin _InMemoryOperationsMixin on _InMemoryTransportBase {
  static String _addDaysIso(String isoDate, int days) {
    final parts = isoDate.split('-');
    final dt = DateTime.utc(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    ).add(Duration(days: days));
    return _formatUtcIsoDate(dt);
  }

  static String _formatUtcIsoDate(DateTime dt) {
    final utc = dt.toUtc();
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  @override
  Future<OperationsDashboardSnapshot> fetchOperationsDashboard({
    required String accessToken,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );

    final todayDate = fakeTodayBistroDate;
    final tomorrowDate = _addDaysIso(todayDate, 1);

    // 1. Checklists: today's runs + carryover uncompleted overdue runs.
    final dashboardRuns = _runsById.values
        .map((detail) => detail.run)
        .where(
          (run) =>
              run.scheduledDate == todayDate ||
              (run.scheduledDate.compareTo(todayDate) < 0 &&
                  run.status == ChecklistRunStatus.overdue),
        )
        .toList()
      ..sort((a, b) {
        int statusRank(ChecklistRunStatus s) => switch (s) {
              ChecklistRunStatus.overdue => 0,
              ChecklistRunStatus.open => 1,
              ChecklistRunStatus.completed => 2,
              ChecklistRunStatus.completedLate => 3,
            };
        final rankDiff = statusRank(a.status).compareTo(statusRank(b.status));
        if (rankDiff != 0) return rankDiff;
        final dateDiff = a.scheduledDate.compareTo(b.scheduledDate);
        if (dateDiff != 0) return dateDiff;
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });

    var openCount = 0;
    var overdueCount = 0;
    var completedCount = 0;
    var completedLateCount = 0;
    var carryoverOverdueCount = 0;

    for (final run in dashboardRuns) {
      switch (run.status) {
        case ChecklistRunStatus.open:
          openCount += 1;
        case ChecklistRunStatus.overdue:
          overdueCount += 1;
          if (run.scheduledDate.compareTo(todayDate) < 0) {
            carryoverOverdueCount += 1;
          }
        case ChecklistRunStatus.completed:
          completedCount += 1;
        case ChecklistRunStatus.completedLate:
          completedLateCount += 1;
      }
    }

    // 2. Catering pipeline buckets for today + tomorrow advance prep.
    var preppingCount = 0;
    var packedCount = 0;
    var loadedCount = 0;
    var completedOrdersCount = 0;
    var cancelledCount = 0;
    var tomorrowAdvancePrepCount = 0;

    for (final detail in _cateringOrdersById.values) {
      final order = detail.order;
      final orderDate =
          order.handoffLocalDate ?? _formatUtcIsoDate(order.handoffAtUtc);
      if (orderDate == todayDate) {
        switch (order.status) {
          case CateringOrderStatus.scheduled:
          case CateringOrderStatus.inPrep:
            preppingCount += 1;
          case CateringOrderStatus.packed:
            packedCount += 1;
          case CateringOrderStatus.loaded:
            loadedCount += 1;
          case CateringOrderStatus.delivered:
          case CateringOrderStatus.pickedUp:
            completedOrdersCount += 1;
          case CateringOrderStatus.cancelled:
            cancelledCount += 1;
          case CateringOrderStatus.draft:
            break;
        }
      } else if (orderDate == tomorrowDate &&
          order.status != CateringOrderStatus.draft &&
          order.status != CateringOrderStatus.cancelled) {
        tomorrowAdvancePrepCount += 1;
      }
    }

    // 3. Active Vehicles + embedded active Trip summary.
    final activeTripsByVehicleId = <String, Trip>{};
    for (final trip in _tripsById.values) {
      if (trip.stage.isActive) {
        activeTripsByVehicleId[trip.vehicleId] = trip;
      }
    }

    int countOpenUnsafeForVehicle(String vehicleId) {
      return _conditionReportsById.values
          .where(
            (r) =>
                r.assetType == ConditionReportAssetType.vehicle &&
                r.assetId == vehicleId &&
                r.severity == ConditionReportSeverity.unsafeDoNotUse &&
                r.status != ConditionReportStatus.resolved,
          )
          .length;
    }

    final activeVehicles = _vehiclesById.values
        .where((v) => v.isActive)
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final fleet = activeVehicles.map((vehicle) {
      final trip = activeTripsByVehicleId[vehicle.id];
      DashboardActiveTripSummary? tripSummary;
      if (trip != null) {
        var lastCheckIn = trip.updatedAtUtc;
        if (trip.startedAtUtc != null &&
            trip.startedAtUtc!.isAfter(lastCheckIn)) {
          lastCheckIn = trip.startedAtUtc!;
        }
        if (trip.returnedAtUtc != null &&
            trip.returnedAtUtc!.isAfter(lastCheckIn)) {
          lastCheckIn = trip.returnedAtUtc!;
        }
        var completedStops = 0;
        for (final stop in trip.stops) {
          if (stop.stage == TripStopStage.completed) {
            completedStops += 1;
          }
          if (stop.arrivedAtUtc != null &&
              stop.arrivedAtUtc!.isAfter(lastCheckIn)) {
            lastCheckIn = stop.arrivedAtUtc!;
          }
          if (stop.completedAtUtc != null &&
              stop.completedAtUtc!.isAfter(lastCheckIn)) {
            lastCheckIn = stop.completedAtUtc!;
          }
        }
        tripSummary = DashboardActiveTripSummary(
          tripId: trip.id,
          stage: trip.stage,
          purpose: trip.purpose,
          purposeNote: trip.purposeNote,
          driverStaffId: trip.driverStaffId,
          driverName: trip.driverName,
          completedStopCount: completedStops,
          totalStopCount: trip.stops.length,
          lastCheckInAtUtc: lastCheckIn,
        );
      }

      return DashboardVehicleStatus(
        vehicleId: vehicle.id,
        name: vehicle.name,
        licensePlate: vehicle.licensePlate,
        status: vehicle.status,
        currentOdometer: vehicle.currentOdometer,
        openUnsafeReportCount: countOpenUnsafeForVehicle(vehicle.id),
        activeTrip: tripSummary,
      );
    }).toList(growable: false);

    // 4. Unified Attention Queue (open + acknowledged Variances &
    //    Condition Reports).
    final attentionQueue = <DashboardAttentionItem>[];
    for (final detail in _cateringOrdersById.values) {
      for (final variance in detail.variances) {
        if (variance.status == VarianceStatus.open ||
            variance.status == VarianceStatus.acknowledged) {
          attentionQueue.add(
            DashboardVarianceAttentionItem(
              cateringOrderId: detail.order.id,
              orderNumber: detail.order.orderNumber,
              clientName: detail.order.clientName,
              variance: variance,
            ),
          );
        }
      }
    }
    for (final report in _conditionReportsById.values) {
      if (report.status == ConditionReportStatus.open ||
          report.status == ConditionReportStatus.acknowledged) {
        final linkedVehicle =
            report.assetType == ConditionReportAssetType.vehicle
                ? _vehiclesById[report.assetId]
                : null;
        attentionQueue.add(
          DashboardConditionReportAttentionItem(
            conditionReport: report,
            vehicleStatus: linkedVehicle?.status,
            vehicleOpenUnsafeReportCount: linkedVehicle == null
                ? 0
                : countOpenUnsafeForVehicle(linkedVehicle.id),
          ),
        );
      }
    }
    attentionQueue.sort(compareDashboardAttentionItems);

    return OperationsDashboardSnapshot(
      bistroTimezone: fakeBistroTimezone,
      todayDate: todayDate,
      tomorrowDate: tomorrowDate,
      generatedAtUtc: fakeNowUtc,
      checklists: DashboardChecklistsSection(
        openCount: openCount,
        overdueCount: overdueCount,
        completedCount: completedCount,
        completedLateCount: completedLateCount,
        carryoverOverdueCount: carryoverOverdueCount,
        runs: dashboardRuns,
      ),
      cateringPipeline: DashboardCateringPipelineSection(
        preppingCount: preppingCount,
        packedCount: packedCount,
        loadedCount: loadedCount,
        completedCount: completedOrdersCount,
        cancelledCount: cancelledCount,
        tomorrowAdvancePrepCount: tomorrowAdvancePrepCount,
      ),
      fleet: fleet,
      attentionQueue: attentionQueue,
    );
  }

  /// Optional test hook overriding the 5,000-row CSV export cap in Seam 2
  /// Flutter tests so `422` row-limit UI handling can be exercised cleanly.
  int? historyCsvRowLimitOverride;

  ({String fromDate, String toDate}) _resolveHistoryWindow({
    String? fromDate,
    String? toDate,
  }) {
    final resolvedTo = (toDate == null || toDate.trim().isEmpty)
        ? fakeTodayBistroDate
        : toDate.trim();
    final resolvedFrom = (fromDate == null || fromDate.trim().isEmpty)
        ? _addDaysIso(resolvedTo, -(defaultHistoryWindowDays - 1))
        : fromDate.trim();
    if (resolvedFrom.compareTo(resolvedTo) > 0) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Start date must be on or before end date.',
        ),
      );
    }
    return (fromDate: resolvedFrom, toDate: resolvedTo);
  }

  List<ChecklistHistoryRow> _filteredChecklistHistory(
    ChecklistHistoryFilter filter,
    ({String fromDate, String toDate}) window,
  ) {
    final rows = <ChecklistHistoryRow>[];
    for (final detail in _runsById.values) {
      final run = detail.run;
      if (run.scheduledDate.compareTo(window.fromDate) < 0 ||
          run.scheduledDate.compareTo(window.toDate) > 0) {
        continue;
      }
      if (filter.templateId != null &&
          filter.templateId!.isNotEmpty &&
          run.templateId != filter.templateId) {
        continue;
      }
      if (filter.status != null && run.status != filter.status) {
        continue;
      }
      final contributors = <String>{};
      var completedItems = 0;
      var outOfRange = 0;
      for (final item in detail.items) {
        if (item.state != ChecklistRunItemState.pending) {
          completedItems += 1;
        }
        if (item.isOutOfRange) {
          outOfRange += 1;
        }
        if (item.updatedByStaffMemberName != null &&
            item.updatedByStaffMemberName!.isNotEmpty) {
          contributors.add(item.updatedByStaffMemberName!);
        }
      }
      int? lateness;
      if (run.dueAtUtc != null) {
        final ref = run.completedAtUtc ??
            (run.status == ChecklistRunStatus.overdue ? fakeNowUtc : null);
        if (ref != null) {
          final diff = ref.difference(run.dueAtUtc!).inMinutes;
          lateness = diff > 0 ? diff : 0;
        } else {
          lateness = 0;
        }
      }
      rows.add(
        ChecklistHistoryRow(
          runId: run.id,
          scheduledDate: run.scheduledDate,
          templateId: run.templateId,
          templateTitle: run.title,
          status: run.status,
          dueAtUtc: run.dueAtUtc,
          completedAtUtc: run.completedAtUtc,
          latenessMinutes: lateness,
          completedItemCount: completedItems,
          totalItemCount: detail.items.length,
          contributingStaffNames: contributors.toList()..sort(),
          outOfRangeCount: outOfRange,
        ),
      );
    }
    rows.sort((a, b) {
      final d = b.scheduledDate.compareTo(a.scheduledDate);
      if (d != 0) return d;
      return b.runId.compareTo(a.runId);
    });
    return rows;
  }

  @override
  Future<PaginatedHistoryResponse<ChecklistHistoryRow>> fetchChecklistHistory({
    required String accessToken,
    ChecklistHistoryFilter filter = const ChecklistHistoryFilter(),
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final window = _resolveHistoryWindow(
      fromDate: filter.fromDate,
      toDate: filter.toDate,
    );
    final all = _filteredChecklistHistory(filter, window);
    final start = (filter.page - 1) * filter.pageSize;
    final items = start >= all.length
        ? const <ChecklistHistoryRow>[]
        : all.skip(start).take(filter.pageSize).toList(growable: false);
    return PaginatedHistoryResponse<ChecklistHistoryRow>(
      items: items,
      page: filter.page,
      pageSize: filter.pageSize,
      totalCount: all.length,
      hasNextPage: start + items.length < all.length,
      fromDate: window.fromDate,
      toDate: window.toDate,
      bistroTimezone: fakeBistroTimezone,
    );
  }

  @override
  Future<CsvExportResult> exportChecklistHistoryCsv({
    required String accessToken,
    ChecklistHistoryFilter filter = const ChecklistHistoryFilter(),
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final window = _resolveHistoryWindow(
      fromDate: filter.fromDate,
      toDate: filter.toDate,
    );
    final all = _filteredChecklistHistory(filter, window);
    final limit = historyCsvRowLimitOverride ?? maxHistoryCsvRows;
    if (all.length > limit) {
      throw ApiException(
        statusCode: 422,
        error: ApiError(
          code: ApiErrorCodes.exportRowLimitExceeded,
          message: 'CSV export exceeds the $limit-row limit '
              '(${all.length} matching rows). Please narrow your date range '
              'or filters and try again.',
        ),
      );
    }
    final csv = formatCsvDocument(
      headers: <String>[
        'Date',
        'Checklist Template',
        'Status',
        'Lateness (min)',
        'Completion',
        'Contributing Staff Members',
        'Out-of-Range Count',
      ],
      rows: all.map(
        (r) => <String>[
          r.scheduledDate,
          r.templateTitle,
          r.status.displayName,
          r.latenessMinutes?.toString() ?? '',
          '${r.completedItemCount}/${r.totalItemCount}',
          r.contributingStaffNames.join('; '),
          r.outOfRangeCount.toString(),
        ],
      ),
    );
    return CsvExportResult(
      filename: 'checklists-history-${window.fromDate}-to-${window.toDate}.csv',
      csvContent: csv,
    );
  }

  List<TripHistoryRow> _filteredTripHistory(
    TripHistoryFilter filter,
    ({String fromDate, String toDate}) window,
  ) {
    final rows = <TripHistoryRow>[];
    for (final trip in _tripsById.values) {
      if (!historicalTripStages.contains(trip.stage)) continue;
      if (filter.stage != null && trip.stage != filter.stage) continue;
      final date = _formatUtcIsoDate(trip.startedAtUtc ?? trip.createdAtUtc);
      if (date.compareTo(window.fromDate) < 0 ||
          date.compareTo(window.toDate) > 0) {
        continue;
      }
      if (filter.vehicleId != null &&
          filter.vehicleId!.isNotEmpty &&
          trip.vehicleId != filter.vehicleId) {
        continue;
      }
      if (filter.driverStaffId != null &&
          filter.driverStaffId!.isNotEmpty &&
          trip.driverStaffId != filter.driverStaffId) {
        continue;
      }
      if (filter.purpose != null && trip.purpose != filter.purpose) {
        continue;
      }
      final orderNumbers = <String>{};
      for (final stop in trip.stops) {
        for (final stopOrder in stop.orders) {
          final orderNumber =
              _cateringOrdersById[stopOrder.cateringOrderId]?.order.orderNumber;
          if (orderNumber != null) {
            orderNumbers.add(orderNumber);
          }
        }
      }
      final flagCount =
          _conditionReportsById.values.where((r) => r.tripId == trip.id).length;
      final distance = (trip.startOdometer != null &&
              trip.endOdometer != null &&
              trip.endOdometer! >= trip.startOdometer!)
          ? trip.endOdometer! - trip.startOdometer!
          : null;
      rows.add(
        TripHistoryRow(
          tripId: trip.id,
          tripDate: date,
          vehicleId: trip.vehicleId,
          vehicleName: trip.vehicleName,
          vehicleLicensePlate: trip.vehicleLicensePlate,
          driverStaffId: trip.driverStaffId,
          driverName: trip.driverName,
          purpose: trip.purpose,
          purposeNote: trip.purposeNote,
          stage: trip.stage,
          startOdometer: trip.startOdometer,
          endOdometer: trip.endOdometer,
          totalDistanceKm: distance,
          stopCount: trip.stops.length,
          linkedOrderNumbers: orderNumbers.toList()..sort(),
          conditionFlagCount: flagCount,
          forceCloseNote: trip.forceCloseNote,
          startedAtUtc: trip.startedAtUtc,
          endedAtUtc: trip.parkedAtUtc ?? trip.forceClosedAtUtc,
        ),
      );
    }
    rows.sort((a, b) => b.tripDate.compareTo(a.tripDate));
    return rows;
  }

  @override
  Future<PaginatedHistoryResponse<TripHistoryRow>> fetchTripHistory({
    required String accessToken,
    TripHistoryFilter filter = const TripHistoryFilter(),
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final window = _resolveHistoryWindow(
      fromDate: filter.fromDate,
      toDate: filter.toDate,
    );
    final all = _filteredTripHistory(filter, window);
    final start = (filter.page - 1) * filter.pageSize;
    final items = start >= all.length
        ? const <TripHistoryRow>[]
        : all.skip(start).take(filter.pageSize).toList(growable: false);
    return PaginatedHistoryResponse<TripHistoryRow>(
      items: items,
      page: filter.page,
      pageSize: filter.pageSize,
      totalCount: all.length,
      hasNextPage: start + items.length < all.length,
      fromDate: window.fromDate,
      toDate: window.toDate,
      bistroTimezone: fakeBistroTimezone,
    );
  }

  @override
  Future<CsvExportResult> exportTripHistoryCsv({
    required String accessToken,
    TripHistoryFilter filter = const TripHistoryFilter(),
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final window = _resolveHistoryWindow(
      fromDate: filter.fromDate,
      toDate: filter.toDate,
    );
    final all = _filteredTripHistory(filter, window);
    final limit = historyCsvRowLimitOverride ?? maxHistoryCsvRows;
    if (all.length > limit) {
      throw ApiException(
        statusCode: 422,
        error: ApiError(
          code: ApiErrorCodes.exportRowLimitExceeded,
          message: 'CSV export exceeds the $limit-row limit '
              '(${all.length} matching rows). Please narrow your date range '
              'or filters and try again.',
        ),
      );
    }
    final csv = formatCsvDocument(
      headers: const <String>[
        'Date',
        'Vehicle',
        'Driver',
        'Trip Purpose',
        'Stage',
        'Total Distance (km)',
        'Stop Count',
        'Linked Orders',
        'Condition Flags',
        'Force-Close Note',
      ],
      rows: all.map(
        (r) => <String>[
          r.tripDate,
          r.vehicleName,
          r.driverName,
          r.purpose.displayName,
          r.stage.displayName,
          r.totalDistanceKm?.toString() ?? '',
          r.stopCount.toString(),
          r.linkedOrderNumbers.join('; '),
          r.conditionFlagCount.toString(),
          r.forceCloseNote ?? '',
        ],
      ),
    );
    return CsvExportResult(
      filename: 'trips-mileage-${window.fromDate}-to-${window.toDate}.csv',
      csvContent: csv,
    );
  }

  List<FulfillmentHistoryRow> _filteredFulfillmentHistory(
    FulfillmentHistoryFilter filter,
    ({String fromDate, String toDate}) window,
  ) {
    final search = filter.search?.trim().toLowerCase();
    final rows = <FulfillmentHistoryRow>[];
    for (final detail in _cateringOrdersById.values) {
      final order = detail.order;
      if (filter.status != null) {
        if (order.status != filter.status) continue;
      } else if (order.status == CateringOrderStatus.draft) {
        continue;
      }
      final date =
          order.handoffLocalDate ?? _formatUtcIsoDate(order.handoffAtUtc);
      if (date.compareTo(window.fromDate) < 0 ||
          date.compareTo(window.toDate) > 0) {
        continue;
      }
      if (search != null && search.isNotEmpty) {
        final matchNum = order.orderNumber.toLowerCase().contains(search);
        final matchClient = order.clientName.toLowerCase().contains(search);
        if (!matchNum && !matchClient) continue;
      }
      if (filter.hasVariancesOnly && detail.variances.isEmpty) {
        continue;
      }
      DateTime? loadedAt;
      DateTime? pickedUpAt;
      for (final h in detail.handoffs) {
        if (h.handoffType == HandoffType.driverLoad) {
          if (loadedAt == null || h.occurredAtUtc.isBefore(loadedAt)) {
            loadedAt = h.occurredAtUtc;
          }
        } else if (h.handoffType == HandoffType.clientPickup) {
          if (pickedUpAt == null || h.occurredAtUtc.isAfter(pickedUpAt)) {
            pickedUpAt = h.occurredAtUtc;
          }
        }
      }
      DateTime? deliveredAt;
      for (final trip in _tripsById.values) {
        for (final stop in trip.stops) {
          if (stop.completedAtUtc != null &&
              stop.orders.any((o) => o.cateringOrderId == order.id)) {
            if (deliveredAt == null ||
                stop.completedAtUtc!.isAfter(deliveredAt)) {
              deliveredAt = stop.completedAtUtc;
            }
          }
        }
      }
      final actualCompletion = deliveredAt ?? pickedUpAt;
      final delta = actualCompletion?.difference(order.handoffAtUtc).inMinutes;

      final countsByType = <String, int>{};
      var openVariances = 0;
      for (final v in detail.variances) {
        countsByType[v.varianceType.wireValue] =
            (countsByType[v.varianceType.wireValue] ?? 0) + 1;
        if (v.status == VarianceStatus.open ||
            v.status == VarianceStatus.acknowledged) {
          openVariances += 1;
        }
      }
      final summary = countsByType.isEmpty
          ? null
          : (countsByType.entries.toList()
                ..sort((a, b) => a.key.compareTo(b.key)))
              .map((e) => '${e.value} ${e.key}')
              .join(', ');

      rows.add(
        FulfillmentHistoryRow(
          orderId: order.id,
          orderNumber: order.orderNumber,
          clientName: order.clientName,
          fulfillmentType: order.fulfillmentType,
          status: order.status,
          handoffAtUtc: order.handoffAtUtc,
          packedAtUtc: order.packedAtUtc,
          loadedAtUtc: loadedAt,
          deliveredAtUtc: deliveredAt,
          pickedUpAtUtc: pickedUpAt,
          fulfillmentDeltaMinutes: delta,
          varianceCount: detail.variances.length,
          openVarianceCount: openVariances,
          varianceSummary: summary,
        ),
      );
    }
    rows.sort((a, b) => b.handoffAtUtc.compareTo(a.handoffAtUtc));
    return rows;
  }

  @override
  Future<PaginatedHistoryResponse<FulfillmentHistoryRow>>
      fetchFulfillmentHistory({
    required String accessToken,
    FulfillmentHistoryFilter filter = const FulfillmentHistoryFilter(),
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final window = _resolveHistoryWindow(
      fromDate: filter.fromDate,
      toDate: filter.toDate,
    );
    final all = _filteredFulfillmentHistory(filter, window);
    final start = (filter.page - 1) * filter.pageSize;
    final items = start >= all.length
        ? const <FulfillmentHistoryRow>[]
        : all.skip(start).take(filter.pageSize).toList(growable: false);
    return PaginatedHistoryResponse<FulfillmentHistoryRow>(
      items: items,
      page: filter.page,
      pageSize: filter.pageSize,
      totalCount: all.length,
      hasNextPage: start + items.length < all.length,
      fromDate: window.fromDate,
      toDate: window.toDate,
      bistroTimezone: fakeBistroTimezone,
    );
  }

  @override
  Future<CsvExportResult> exportFulfillmentHistoryCsv({
    required String accessToken,
    FulfillmentHistoryFilter filter = const FulfillmentHistoryFilter(),
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final window = _resolveHistoryWindow(
      fromDate: filter.fromDate,
      toDate: filter.toDate,
    );
    final all = _filteredFulfillmentHistory(filter, window);
    final limit = historyCsvRowLimitOverride ?? maxHistoryCsvRows;
    if (all.length > limit) {
      throw ApiException(
        statusCode: 422,
        error: ApiError(
          code: ApiErrorCodes.exportRowLimitExceeded,
          message: 'CSV export exceeds the $limit-row limit '
              '(${all.length} matching rows). Please narrow your date range '
              'or filters and try again.',
        ),
      );
    }
    final csv = formatCsvDocument(
      headers: const <String>[
        'Order #',
        'Client',
        'Fulfillment Type',
        'Status',
        'On-Time / Late Delta (min)',
        'Variance Count',
        'Variance Summary',
      ],
      rows: all.map(
        (r) => <String>[
          r.orderNumber,
          r.clientName,
          r.fulfillmentType.displayName,
          r.status.displayName,
          r.fulfillmentDeltaMinutes?.toString() ?? '',
          r.varianceCount.toString(),
          r.varianceSummary ?? '',
        ],
      ),
    );
    return CsvExportResult(
      filename:
          'fulfillment-variances-${window.fromDate}-to-${window.toDate}.csv',
      csvContent: csv,
    );
  }
}
