import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Checklist Run shared contracts', () {
    test('path helpers build canonical REST paths', () {
      expect(checklistRunsPath, equals('/api/v1/checklists/runs'));
      expect(
        checklistRunPath('run-123'),
        equals('/api/v1/checklists/runs/run-123'),
      );
      expect(
        checklistRunPath('run/special'),
        equals('/api/v1/checklists/runs/run%2Fspecial'),
      );
    });

    test('ChecklistRunType parses canonical wire values', () {
      expect(
        ChecklistRunType.fromWireValue('scheduled'),
        ChecklistRunType.scheduled,
      );
      expect(ChecklistRunType.fromWireValue('AD_HOC'), ChecklistRunType.adHoc);
      expect(ChecklistRunType.tryFromWireValue('unknown'), isNull);
      expect(
        () => ChecklistRunType.fromWireValue('manual'),
        throwsFormatException,
      );
    });

    test('ChecklistRunStatus parses wire values and exposes isCompleted', () {
      expect(ChecklistRunStatus.fromWireValue('open'), ChecklistRunStatus.open);
      expect(
        ChecklistRunStatus.fromWireValue('overdue'),
        ChecklistRunStatus.overdue,
      );
      expect(
        ChecklistRunStatus.fromWireValue('completed'),
        ChecklistRunStatus.completed,
      );
      expect(
        ChecklistRunStatus.fromWireValue('completed_late'),
        ChecklistRunStatus.completedLate,
      );
      expect(ChecklistRunStatus.open.isCompleted, isFalse);
      expect(ChecklistRunStatus.overdue.isCompleted, isFalse);
      expect(ChecklistRunStatus.completed.isCompleted, isTrue);
      expect(ChecklistRunStatus.completedLate.isCompleted, isTrue);
      expect(ChecklistRunStatus.tryFromWireValue('closed'), isNull);
      expect(
        () => ChecklistRunStatus.fromWireValue('closed'),
        throwsFormatException,
      );
    });

    test('ChecklistRunItemState parses wire values and exposes isResolved', () {
      expect(
        ChecklistRunItemState.fromWireValue('pending'),
        ChecklistRunItemState.pending,
      );
      expect(
        ChecklistRunItemState.fromWireValue('checked'),
        ChecklistRunItemState.checked,
      );
      expect(
        ChecklistRunItemState.fromWireValue('measured'),
        ChecklistRunItemState.measured,
      );
      expect(
        ChecklistRunItemState.fromWireValue('not_applicable'),
        ChecklistRunItemState.notApplicable,
      );
      expect(ChecklistRunItemState.pending.isResolved, isFalse);
      expect(ChecklistRunItemState.checked.isResolved, isTrue);
      expect(ChecklistRunItemState.measured.isResolved, isTrue);
      expect(ChecklistRunItemState.notApplicable.isResolved, isTrue);
      expect(ChecklistRunItemState.tryFromWireValue('done'), isNull);
      expect(
        () => ChecklistRunItemState.fromWireValue('done'),
        throwsFormatException,
      );
    });

    test(
        'isValidChecklistDate and formatChecklistDate enforce strict '
        'YYYY-MM-DD', () {
      expect(isValidChecklistDate('2026-12-09'), isTrue);
      expect(isValidChecklistDate('2024-02-29'), isTrue);
      expect(isValidChecklistDate('2026-02-29'), isFalse);
      expect(isValidChecklistDate('2026-02-30'), isFalse);
      expect(isValidChecklistDate('2026-13-01'), isFalse);
      expect(isValidChecklistDate('2026-12-9'), isFalse);
      expect(isValidChecklistDate('12/09/2026'), isFalse);
      expect(isValidChecklistDate(''), isFalse);

      expect(
        formatChecklistDate(DateTime.utc(2026, 1, 5)),
        equals('2026-01-05'),
      );
      expect(
        formatChecklistDate(DateTime.utc(2026, 12, 31)),
        equals('2026-12-31'),
      );
    });

    test(
        'ChecklistRunSummary, ChecklistRunItem, and ChecklistRunDetail '
        'round-trip JSON in UTC', () {
      final openedLocal = DateTime(2026, 12, 9, 8);
      final dueUtc = DateTime.utc(2026, 12, 9, 16);
      final summary = ChecklistRunSummary(
        id: 'run-1',
        templateId: 'tpl-1',
        templateVersion: 2,
        title: 'Opening Kitchen',
        description: 'Line checks before service',
        defaultStationId: 'station-1',
        defaultStationName: 'Main Kitchen',
        assignedRoles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
        runType: ChecklistRunType.scheduled,
        scheduledDate: '2026-12-09',
        status: ChecklistRunStatus.open,
        openedAtUtc: openedLocal,
        dueAtUtc: dueUtc,
        totalItemsCount: 3,
        requiredItemsCount: 2,
        resolvedRequiredItemsCount: 1,
        createdAtUtc: DateTime.utc(2026, 12, 9, 14),
        updatedAtUtc: DateTime.utc(2026, 12, 9, 14, 5),
      );

      final summaryJson = summary.toJson();
      expect(
        (summaryJson['openedAtUtc']! as String).endsWith('Z'),
        isTrue,
      );
      final roundTrippedSummary = ChecklistRunSummary.fromJson(summaryJson);
      expect(roundTrippedSummary, equals(summary));
      expect(roundTrippedSummary.hashCode, equals(summary.hashCode));

      final checkboxItem = ChecklistRunItem(
        id: 'run-item-1',
        runId: 'run-1',
        templateItemId: 'tpl-item-1',
        sortOrder: 0,
        label: 'Sanitize prep tables',
        itemType: ChecklistItemType.checkbox,
        photoRequirement: ChecklistPhotoRequirement.none,
        isRequired: true,
        state: ChecklistRunItemState.checked,
        isOutOfRange: false,
        note: 'Fresh sanitizer batch',
        updatedByStaffMemberId: 'staff-1',
        updatedByStaffMemberName: 'Sam Cook',
        updatedAtStationId: 'station-1',
        updatedAtUtc: DateTime.utc(2026, 12, 9, 14, 5),
      );

      const measurementItem = ChecklistRunItem(
        id: 'run-item-2',
        runId: 'run-1',
        templateItemId: 'tpl-item-2',
        sortOrder: 1,
        label: 'Walk-in cooler temp',
        itemType: ChecklistItemType.measurement,
        measurementUnit: '°C',
        minValue: 0,
        maxValue: 4,
        photoRequirement: ChecklistPhotoRequirement.required,
        isRequired: true,
        state: ChecklistRunItemState.pending,
        isOutOfRange: false,
      );

      final detail = ChecklistRunDetail(
        run: summary,
        items: <ChecklistRunItem>[checkboxItem, measurementItem],
      );
      final detailRoundTrip = ChecklistRunDetail.fromJson(detail.toJson());
      expect(detailRoundTrip, equals(detail));
      expect(detailRoundTrip.hashCode, equals(detail.hashCode));

      final listResponse = ChecklistRunListResponse(
        date: '2026-12-09',
        todayDate: '2026-12-09',
        bistroTimezone: 'America/Winnipeg',
        runs: <ChecklistRunSummary>[summary],
      );
      final listRoundTrip =
          ChecklistRunListResponse.fromJson(listResponse.toJson());
      expect(listRoundTrip, equals(listResponse));
      expect(listRoundTrip.hashCode, equals(listResponse.hashCode));
    });

    test('StartAdHocChecklistRunRequest round-trips with and without dueAtUtc',
        () {
      const noDue = StartAdHocChecklistRunRequest(templateId: 'tpl-1');
      expect(
        StartAdHocChecklistRunRequest.fromJson(noDue.toJson()),
        equals(noDue),
      );
      expect(noDue.toJson().containsKey('dueAtUtc'), isFalse);

      final withDue = StartAdHocChecklistRunRequest(
        templateId: 'tpl-1',
        dueAtUtc: DateTime.utc(2026, 12, 9, 20, 30),
      );
      final roundTrip =
          StartAdHocChecklistRunRequest.fromJson(withDue.toJson());
      expect(roundTrip, equals(withDue));
      expect(roundTrip.hashCode, equals(withDue.hashCode));
    });
  });
}
