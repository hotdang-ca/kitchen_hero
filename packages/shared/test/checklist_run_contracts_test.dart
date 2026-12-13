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
      expect(
        checklistRunItemPath('run-123', 'item-456'),
        equals('/api/v1/checklists/runs/run-123/items/item-456'),
      );
      expect(
        checklistRunItemPath('run/1', 'item/2'),
        equals('/api/v1/checklists/runs/run%2F1/items/item%2F2'),
      );
      expect(
        checklistRunEventsPath('run-123'),
        equals('/api/v1/checklists/runs/run-123/events'),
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

    test('ChecklistItemEventType parses canonical wire values', () {
      expect(
        ChecklistItemEventType.fromWireValue('state_changed'),
        ChecklistItemEventType.stateChanged,
      );
      expect(
        ChecklistItemEventType.fromWireValue('PHOTO_ADDED'),
        ChecklistItemEventType.photoAdded,
      );
      expect(
        ChecklistItemEventType.fromWireValue('photo_removed'),
        ChecklistItemEventType.photoRemoved,
      );
      expect(ChecklistItemEventType.tryFromWireValue('unknown'), isNull);
      expect(
        () => ChecklistItemEventType.fromWireValue('deleted'),
        throwsFormatException,
      );
    });

    test(
        'isChecklistMeasurementOutOfRange evaluates one- and two-sided '
        'closed bounds', () {
      // Two-sided [0, 4]
      expect(
        isChecklistMeasurementOutOfRange(value: 0, minValue: 0, maxValue: 4),
        isFalse,
      );
      expect(
        isChecklistMeasurementOutOfRange(value: 4, minValue: 0, maxValue: 4),
        isFalse,
      );
      expect(
        isChecklistMeasurementOutOfRange(value: -0.1, minValue: 0, maxValue: 4),
        isTrue,
      );
      expect(
        isChecklistMeasurementOutOfRange(value: 9, minValue: 0, maxValue: 4),
        isTrue,
      );

      // One-sided min (>= 60)
      expect(
        isChecklistMeasurementOutOfRange(value: 60, minValue: 60),
        isFalse,
      );
      expect(
        isChecklistMeasurementOutOfRange(value: 59.9, minValue: 60),
        isTrue,
      );

      // One-sided max (<= 4)
      expect(
        isChecklistMeasurementOutOfRange(value: 4, maxValue: 4),
        isFalse,
      );
      expect(
        isChecklistMeasurementOutOfRange(value: 4.1, maxValue: 4),
        isTrue,
      );

      // Unbounded
      expect(isChecklistMeasurementOutOfRange(value: 999), isFalse);
    });

    test(
        'validateChecklistRunItemUpdate enforces checkbox vs measurement '
        'states and required N/A reason', () {
      // Valid checkbox transitions
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.checkbox,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.checked,
            note: 'Sanitized well',
          ),
        ),
        isNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.checkbox,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.pending,
          ),
        ),
        isNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.checkbox,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.notApplicable,
            reason: 'Equipment under maintenance',
          ),
        ),
        isNull,
      );

      // Invalid checkbox transitions
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.checkbox,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.measured,
            measurementValue: 3.5,
          ),
        ),
        isNotNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.checkbox,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.checked,
            measurementValue: 1,
          ),
        ),
        isNotNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.checkbox,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.notApplicable,
            reason: '   ',
          ),
        ),
        isNotNull,
      );

      // Valid measurement transitions
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.measurement,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.measured,
            measurementValue: 3.2,
            note: 'Door closed tightly',
          ),
        ),
        isNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.measurement,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.pending,
            reason: 'Retaking reading',
          ),
        ),
        isNull,
      );

      // Invalid measurement transitions
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.measurement,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.checked,
          ),
        ),
        isNotNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.measurement,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.measured,
          ),
        ),
        isNotNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.measurement,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.measured,
            measurementValue: double.nan,
          ),
        ),
        isNotNull,
      );
      expect(
        validateChecklistRunItemUpdate(
          itemType: ChecklistItemType.measurement,
          request: const UpdateChecklistRunItemRequest(
            state: ChecklistRunItemState.pending,
            measurementValue: 2,
          ),
        ),
        isNotNull,
      );
    });

    test(
        'UpdateChecklistRunItemRequest, ChecklistItemEvent, and '
        'ChecklistItemEventListResponse round-trip JSON in UTC', () {
      const updateRequest = UpdateChecklistRunItemRequest(
        state: ChecklistRunItemState.measured,
        measurementValue: 9.5,
        note: 'Cooler door seal loose',
      );
      final updateRoundTrip = UpdateChecklistRunItemRequest.fromJson(
        updateRequest.toJson(),
      );
      expect(updateRoundTrip, equals(updateRequest));
      expect(updateRoundTrip.hashCode, equals(updateRequest.hashCode));

      final event = ChecklistItemEvent(
        id: 'evt-1',
        runId: 'run-1',
        runItemId: 'item-2',
        itemLabel: 'Walk-in cooler temp',
        eventType: ChecklistItemEventType.stateChanged,
        previousState: ChecklistRunItemState.pending,
        newState: ChecklistRunItemState.measured,
        newMeasurementValue: 9.5,
        measurementUnit: '°C',
        note: 'Cooler door seal loose',
        staffMemberId: 'staff-1',
        staffMemberName: 'Sam Cook',
        stationId: 'station-1',
        stationName: 'Main Kitchen',
        occurredAtUtc: DateTime(2026, 12, 9, 14, 15),
      );
      final eventJson = event.toJson();
      expect((eventJson['occurredAtUtc']! as String).endsWith('Z'), isTrue);
      final eventRoundTrip = ChecklistItemEvent.fromJson(eventJson);
      expect(eventRoundTrip, equals(event));
      expect(eventRoundTrip.hashCode, equals(event.hashCode));

      final listResp = ChecklistItemEventListResponse(
        runId: 'run-1',
        events: <ChecklistItemEvent>[event],
      );
      final listRoundTrip =
          ChecklistItemEventListResponse.fromJson(listResp.toJson());
      expect(listRoundTrip, equals(listResp));
      expect(listRoundTrip.hashCode, equals(listResp.hashCode));
    });

    test(
        'photo path helpers, maxChecklistRunItemPhotos, ChecklistRunItemPhoto, '
        'AttachChecklistRunItemPhotoRequest, and ChecklistRunItem.photos '
        'round-trip JSON in UTC', () {
      expect(maxChecklistRunItemPhotos, equals(10));
      expect(
        checklistRunItemPhotosPath('run-1', 'item-2'),
        equals('/api/v1/checklists/runs/run-1/items/item-2/photos'),
      );
      expect(
        checklistRunItemPhotoPath('run/1', 'item/2', 'photo/3'),
        equals(
          '/api/v1/checklists/runs/run%2F1/items/item%2F2/photos/photo%2F3',
        ),
      );

      const attachRequest = AttachChecklistRunItemPhotoRequest(
        mediaObjectId: 'media-1',
      );
      final attachRoundTrip = AttachChecklistRunItemPhotoRequest.fromJson(
        attachRequest.toJson(),
      );
      expect(attachRoundTrip, equals(attachRequest));
      expect(attachRoundTrip.hashCode, equals(attachRequest.hashCode));

      final photo = ChecklistRunItemPhoto(
        id: 'photo-1',
        runItemId: 'item-2',
        mediaObjectId: 'media-1',
        contentType: MediaContentType.png,
        byteSize: 4096,
        downloadUrl: mediaContentPath('media-1'),
        attachedByStaffMemberId: 'staff-1',
        attachedByStaffMemberName: 'Sam Cook',
        attachedAtStationId: 'station-1',
        attachedAtStationName: 'Main Kitchen',
        attachedAtUtc: DateTime(2026, 12, 9, 14, 20),
      );
      final photoJson = photo.toJson();
      expect((photoJson['attachedAtUtc']! as String).endsWith('Z'), isTrue);
      final photoRoundTrip = ChecklistRunItemPhoto.fromJson(photoJson);
      expect(photoRoundTrip, equals(photo));
      expect(photoRoundTrip.hashCode, equals(photo.hashCode));

      final photoList = ChecklistRunItemPhotoListResponse(
        runId: 'run-1',
        itemId: 'item-2',
        photos: <ChecklistRunItemPhoto>[photo],
      );
      final photoListRoundTrip = ChecklistRunItemPhotoListResponse.fromJson(
        photoList.toJson(),
      );
      expect(photoListRoundTrip, equals(photoList));
      expect(photoListRoundTrip.hashCode, equals(photoList.hashCode));

      final itemWithPhotos = ChecklistRunItem(
        id: 'item-2',
        runId: 'run-1',
        sortOrder: 1,
        label: 'Walk-in cooler temp',
        itemType: ChecklistItemType.measurement,
        measurementUnit: '°C',
        minValue: 0,
        maxValue: 4,
        photoRequirement: ChecklistPhotoRequirement.required,
        isRequired: true,
        state: ChecklistRunItemState.measured,
        measurementValue: 3.2,
        isOutOfRange: false,
        photos: <ChecklistRunItemPhoto>[photo],
      );
      final itemRoundTrip = ChecklistRunItem.fromJson(itemWithPhotos.toJson());
      expect(itemRoundTrip, equals(itemWithPhotos));
      expect(itemRoundTrip.hashCode, equals(itemWithPhotos.hashCode));
      expect(itemRoundTrip.photos, hasLength(1));
    });
  });
}
