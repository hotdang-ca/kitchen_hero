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
}
