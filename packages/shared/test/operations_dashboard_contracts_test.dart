import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Operations Dashboard contracts', () {
    test('defines canonical REST path', () {
      expect(operationsDashboardPath, '/api/v1/operations/dashboard');
    });

    test('OperationsDashboardSnapshot round-trips cleanly through JSON', () {
      final checklistRun = ChecklistRunSummary(
        id: '11111111-1111-4111-8111-111111111111',
        templateId: '22222222-2222-4222-8222-222222222222',
        templateVersion: 1,
        title: 'Opening Kitchen Checklist',
        assignedRoles: const <StaffRole>[StaffRole.cook],
        runType: ChecklistRunType.scheduled,
        scheduledDate: '2026-12-22',
        status: ChecklistRunStatus.overdue,
        openedAtUtc: DateTime.utc(2026, 12, 22, 13),
        dueAtUtc: DateTime.utc(2026, 12, 22, 15),
        totalItemsCount: 5,
        requiredItemsCount: 5,
        resolvedRequiredItemsCount: 2,
        outOfRangeItemsCount: 1,
        createdAtUtc: DateTime.utc(2026, 12, 22, 13),
        updatedAtUtc: DateTime.utc(2026, 12, 22, 14),
      );

      final variance = CateringVariance(
        id: '33333333-3333-4333-8333-333333333333',
        cateringOrderId: '44444444-4444-4444-8444-444444444444',
        packItemId: '55555555-5555-4555-8555-555555555555',
        packItemComponentName: 'Serving Tongs',
        varianceType: VarianceType.shorted,
        reason: 'Ran out of metal tongs',
        status: VarianceStatus.open,
        createdAtUtc: DateTime.utc(2026, 12, 23, 14, 15),
        updatedAtUtc: DateTime.utc(2026, 12, 23, 14, 15),
      );

      final conditionReport = ConditionReport(
        id: '66666666-6666-4666-8666-666666666666',
        assetType: ConditionReportAssetType.vehicle,
        assetId: '77777777-7777-4777-8777-777777777777',
        assetLabel: 'Catering Sprinter (MB-404)',
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: '88888888-8888-4888-8888-888888888888',
        reportedByStaffName: 'Alex Driver',
        severity: ConditionReportSeverity.unsafeDoNotUse,
        description: 'Brake warning light illuminated',
        status: ConditionReportStatus.open,
        createdAtUtc: DateTime.utc(2026, 12, 23, 13, 30),
        updatedAtUtc: DateTime.utc(2026, 12, 23, 13, 30),
      );

      final snapshot = OperationsDashboardSnapshot(
        bistroTimezone: 'America/Winnipeg',
        todayDate: '2026-12-23',
        tomorrowDate: '2026-12-24',
        generatedAtUtc: DateTime.utc(2026, 12, 23, 16),
        checklists: DashboardChecklistsSection(
          openCount: 2,
          overdueCount: 1,
          completedCount: 3,
          completedLateCount: 1,
          carryoverOverdueCount: 1,
          runs: <ChecklistRunSummary>[checklistRun],
        ),
        cateringPipeline: const DashboardCateringPipelineSection(
          preppingCount: 4,
          packedCount: 2,
          loadedCount: 1,
          completedCount: 3,
          cancelledCount: 1,
          tomorrowAdvancePrepCount: 5,
        ),
        fleet: <DashboardVehicleStatus>[
          const DashboardVehicleStatus(
            vehicleId: '77777777-7777-4777-8777-777777777777',
            name: 'Catering Sprinter',
            licensePlate: 'MB-404',
            status: VehicleStatus.outOfService,
            currentOdometer: 45120,
            openUnsafeReportCount: 1,
          ),
          DashboardVehicleStatus(
            vehicleId: '99999999-9999-4999-8999-999999999999',
            name: 'Backup Cargo',
            licensePlate: 'MB-202',
            status: VehicleStatus.inTransit,
            currentOdometer: 12340,
            activeTrip: DashboardActiveTripSummary(
              tripId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
              stage: TripStage.enRoute,
              purpose: TripPurpose.cateringDelivery,
              driverStaffId: '88888888-8888-4888-8888-888888888888',
              driverName: 'Alex Driver',
              completedStopCount: 1,
              totalStopCount: 2,
              lastCheckInAtUtc: DateTime.utc(2026, 12, 23, 15, 45),
            ),
          ),
        ],
        attentionQueue: <DashboardAttentionItem>[
          DashboardConditionReportAttentionItem(
            conditionReport: conditionReport,
            vehicleStatus: VehicleStatus.outOfService,
            vehicleOpenUnsafeReportCount: 1,
          ),
          DashboardVarianceAttentionItem(
            cateringOrderId: variance.cateringOrderId,
            orderNumber: 'CO-1042',
            clientName: 'Acme Corp',
            variance: variance,
          ),
        ],
      );

      final roundTripped = OperationsDashboardSnapshot.fromJson(
        snapshot.toJson(),
      );
      expect(roundTripped, snapshot);
      expect(
        (roundTripped.attentionQueue.first
                as DashboardConditionReportAttentionItem)
            .offerReturnVehicleToParked,
        isTrue,
      );
    });

    test('compareAttentionItems sorts by severity/urgency first, oldest first',
        () {
      final unsafeOld = DashboardConditionReportAttentionItem(
        conditionReport: ConditionReport(
          id: '00000001-0000-4000-8000-000000000001',
          assetType: ConditionReportAssetType.vehicle,
          assetId: 'v1',
          checkPhase: ConditionReportCheckPhase.preTrip,
          reportedByStaffId: 's1',
          severity: ConditionReportSeverity.unsafeDoNotUse,
          description: 'Brakes',
          status: ConditionReportStatus.acknowledged,
          createdAtUtc: DateTime.utc(2026, 12, 22, 10),
          updatedAtUtc: DateTime.utc(2026, 12, 22, 10),
        ),
        vehicleStatus: VehicleStatus.outOfService,
        vehicleOpenUnsafeReportCount: 1,
      );
      final shortedNewer = DashboardVarianceAttentionItem(
        cateringOrderId: 'o1',
        orderNumber: 'CO-1001',
        clientName: 'Client A',
        variance: CateringVariance(
          id: '00000002-0000-4000-8000-000000000002',
          cateringOrderId: 'o1',
          packItemId: 'p1',
          varianceType: VarianceType.shorted,
          reason: 'Missing napkins',
          status: VarianceStatus.open,
          createdAtUtc: DateTime.utc(2026, 12, 23, 12),
          updatedAtUtc: DateTime.utc(2026, 12, 23, 12),
        ),
      );
      final needsAttentionOlder = DashboardConditionReportAttentionItem(
        conditionReport: ConditionReport(
          id: '00000003-0000-4000-8000-000000000003',
          assetType: ConditionReportAssetType.vehicle,
          assetId: 'v1',
          checkPhase: ConditionReportCheckPhase.postTrip,
          reportedByStaffId: 's1',
          severity: ConditionReportSeverity.needsAttention,
          description: 'Wiper blade worn',
          status: ConditionReportStatus.open,
          createdAtUtc: DateTime.utc(2026, 12, 21, 9),
          updatedAtUtc: DateTime.utc(2026, 12, 21, 9),
        ),
        vehicleStatus: VehicleStatus.parked,
      );
      final substituted = DashboardVarianceAttentionItem(
        cateringOrderId: 'o2',
        orderNumber: 'CO-1002',
        clientName: 'Client B',
        variance: CateringVariance(
          id: '00000004-0000-4000-8000-000000000004',
          cateringOrderId: 'o2',
          packItemId: 'p2',
          varianceType: VarianceType.substituted,
          reason: 'Swapped bowls',
          status: VarianceStatus.open,
          createdAtUtc: DateTime.utc(2026, 12, 20, 8),
          updatedAtUtc: DateTime.utc(2026, 12, 20, 8),
        ),
      );
      final minorOldest = DashboardConditionReportAttentionItem(
        conditionReport: ConditionReport(
          id: '00000005-0000-4000-8000-000000000005',
          assetType: ConditionReportAssetType.vehicle,
          assetId: 'v1',
          checkPhase: ConditionReportCheckPhase.standalone,
          reportedByStaffId: 's1',
          severity: ConditionReportSeverity.minor,
          description: 'Small scuff',
          status: ConditionReportStatus.open,
          createdAtUtc: DateTime.utc(2026, 12, 19, 8),
          updatedAtUtc: DateTime.utc(2026, 12, 19, 8),
        ),
        vehicleStatus: VehicleStatus.parked,
      );

      final items = <DashboardAttentionItem>[
        minorOldest,
        substituted,
        shortedNewer,
        needsAttentionOlder,
        unsafeOld,
      ]..sort(compareDashboardAttentionItems);

      expect(
        items.map((item) => item.id).toList(),
        <String>[
          unsafeOld.id,
          needsAttentionOlder.id,
          shortedNewer.id,
          substituted.id,
          minorOldest.id,
        ],
      );
    });
  });
}
