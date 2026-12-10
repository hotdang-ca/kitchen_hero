import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Checklist template enums', () {
    test('ChecklistScheduleType maps wire values and time-window requirements',
        () {
      expect(ChecklistScheduleType.adHoc.wireValue, 'ad_hoc');
      expect(ChecklistScheduleType.adHoc.requiresTimeWindow, isFalse);
      expect(ChecklistScheduleType.daily.wireValue, 'daily');
      expect(ChecklistScheduleType.daily.requiresTimeWindow, isTrue);
      expect(ChecklistScheduleType.weekdays.wireValue, 'weekdays');
      expect(ChecklistScheduleType.weekdays.requiresTimeWindow, isTrue);
      expect(ChecklistScheduleType.weekly.wireValue, 'weekly');
      expect(ChecklistScheduleType.weekly.requiresTimeWindow, isTrue);

      for (final type in ChecklistScheduleType.values) {
        expect(
          ChecklistScheduleType.fromWireValue(type.wireValue),
          equals(type),
        );
        expect(
          ChecklistScheduleType.tryFromWireValue(type.wireValue.toUpperCase()),
          equals(type),
        );
      }

      expect(ChecklistScheduleType.tryFromWireValue('monthly'), isNull);
      expect(
        () => ChecklistScheduleType.fromWireValue('monthly'),
        throwsFormatException,
      );
    });

    test('ChecklistItemType and ChecklistPhotoRequirement map wire values', () {
      for (final type in ChecklistItemType.values) {
        expect(ChecklistItemType.fromWireValue(type.wireValue), equals(type));
      }
      expect(ChecklistItemType.tryFromWireValue('text'), isNull);
      expect(
        () => ChecklistItemType.fromWireValue('text'),
        throwsFormatException,
      );

      for (final req in ChecklistPhotoRequirement.values) {
        expect(
          ChecklistPhotoRequirement.fromWireValue(req.wireValue),
          equals(req),
        );
      }
      expect(ChecklistPhotoRequirement.tryFromWireValue('always'), isNull);
      expect(
        () => ChecklistPhotoRequirement.fromWireValue('always'),
        throwsFormatException,
      );
    });
  });

  group('Checklist local time and weekday helpers', () {
    test('parses and compares HH:MM local times strictly', () {
      expect(tryParseChecklistLocalTime('00:00'), equals((hour: 0, minute: 0)));
      expect(
        tryParseChecklistLocalTime('07:30'),
        equals((hour: 7, minute: 30)),
      );
      expect(
        tryParseChecklistLocalTime('23:59'),
        equals((hour: 23, minute: 59)),
      );
      expect(tryParseChecklistLocalTime('24:00'), isNull);
      expect(tryParseChecklistLocalTime('7:30'), isNull);
      expect(tryParseChecklistLocalTime('12:60'), isNull);
      expect(tryParseChecklistLocalTime('not-a-time'), isNull);

      expect(compareChecklistLocalTimes('07:00', '10:30'), isNegative);
      expect(compareChecklistLocalTimes('10:30', '10:30'), isZero);
      expect(compareChecklistLocalTimes('14:00', '09:00'), isPositive);
    });

    test('maps ISO weekday numbers 1..7 to short labels', () {
      expect(checklistWeekdayShortLabel(1), 'Mon');
      expect(checklistWeekdayShortLabel(5), 'Fri');
      expect(checklistWeekdayShortLabel(7), 'Sun');
    });
  });

  group('validateChecklistTemplateInput', () {
    const validCheckbox = ChecklistTemplateItemInput(
      label: 'Sanitize prep counters',
      itemType: ChecklistItemType.checkbox,
      photoRequirement: ChecklistPhotoRequirement.optional,
    );

    const validTwoSidedMeasurement = ChecklistTemplateItemInput(
      label: 'Walk-in cooler temperature',
      itemType: ChecklistItemType.measurement,
      measurementUnit: '°C',
      minValue: 0,
      maxValue: 4,
      photoRequirement: ChecklistPhotoRequirement.required,
    );

    const validMinOnlyMeasurement = ChecklistTemplateItemInput(
      label: 'Hot holding soup temperature',
      itemType: ChecklistItemType.measurement,
      measurementUnit: '°C',
      minValue: 60,
    );

    const validMaxOnlyMeasurement = ChecklistTemplateItemInput(
      label: 'Freezer temperature',
      itemType: ChecklistItemType.measurement,
      measurementUnit: '°C',
      maxValue: -18,
    );

    const validUnboundedMeasurement = ChecklistTemplateItemInput(
      label: 'Batch weight',
      itemType: ChecklistItemType.measurement,
      measurementUnit: 'kg',
      isRequired: false,
    );

    test('accepts valid ad_hoc, daily, weekdays, and weekly configurations',
        () {
      expect(
        validateChecklistTemplateInput(
          title: 'Sanitation Spot Check',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            validCheckbox,
            validTwoSidedMeasurement,
            validMinOnlyMeasurement,
            validMaxOnlyMeasurement,
            validUnboundedMeasurement,
          ],
        ),
        isNull,
      );

      expect(
        validateChecklistTemplateInput(
          title: 'Opening Kitchen',
          assignedRoles: const <StaffRole>[StaffRole.cook, StaffRole.manager],
          scheduleType: ChecklistScheduleType.daily,
          openTime: '06:30',
          dueTime: '09:00',
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNull,
      );

      expect(
        validateChecklistTemplateInput(
          title: 'Weekday Line Prep',
          assignedRoles: const <StaffRole>[StaffRole.packager],
          scheduleType: ChecklistScheduleType.weekdays,
          openTime: '08:00',
          dueTime: '11:30',
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNull,
      );

      expect(
        validateChecklistTemplateInput(
          title: 'Deep Clean Hood',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.weekly,
          openTime: '14:00',
          dueTime: '18:00',
          weeklyDays: const <int>[1, 3, 5, 7],
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNull,
      );
    });

    test('rejects missing title, missing roles, and empty items', () {
      expect(
        validateChecklistTemplateInput(
          title: '   ',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );

      expect(
        validateChecklistTemplateInput(
          title: 'Opening',
          assignedRoles: const <StaffRole>[],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );

      expect(
        validateChecklistTemplateInput(
          title: 'Opening',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[],
        ),
        isNotNull,
      );
    });

    test('enforces schedule time and weekday invariants', () {
      // ad_hoc disallows times and weeklyDays.
      expect(
        validateChecklistTemplateInput(
          title: 'Ad Hoc With Time',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          openTime: '07:00',
          dueTime: '09:00',
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Ad Hoc With Days',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          weeklyDays: const <int>[1],
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );

      // daily requires openTime < dueTime and disallows weeklyDays.
      expect(
        validateChecklistTemplateInput(
          title: 'Daily Missing Times',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.daily,
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Daily Equal Times',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.daily,
          openTime: '09:00',
          dueTime: '09:00',
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Daily Reversed Times',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.daily,
          openTime: '18:00',
          dueTime: '08:00',
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Weekdays With WeeklyDays',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.weekdays,
          openTime: '08:00',
          dueTime: '10:00',
          weeklyDays: const <int>[1, 2],
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );

      // weekly requires non-empty days in 1..7.
      expect(
        validateChecklistTemplateInput(
          title: 'Weekly Missing Days',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.weekly,
          openTime: '08:00',
          dueTime: '10:00',
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Weekly Invalid Day 0',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.weekly,
          openTime: '08:00',
          dueTime: '10:00',
          weeklyDays: const <int>[0, 1],
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Weekly Invalid Day 8',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.weekly,
          openTime: '08:00',
          dueTime: '10:00',
          weeklyDays: const <int>[8],
          items: const <ChecklistTemplateItemInput>[validCheckbox],
        ),
        isNotNull,
      );
    });

    test('enforces checkbox vs measurement item validation rules', () {
      // Blank item label.
      expect(
        validateChecklistTemplateInput(
          title: 'Blank Label',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: '   ',
              itemType: ChecklistItemType.checkbox,
            ),
          ],
        ),
        isNotNull,
      );

      // Checkbox disallows unit and bounds.
      expect(
        validateChecklistTemplateInput(
          title: 'Checkbox With Unit',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Check sink',
              itemType: ChecklistItemType.checkbox,
              measurementUnit: '°C',
            ),
          ],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Checkbox With Bounds',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Check sink',
              itemType: ChecklistItemType.checkbox,
              minValue: 1,
            ),
          ],
        ),
        isNotNull,
      );

      // Measurement requires non-empty unit and minValue <= maxValue.
      expect(
        validateChecklistTemplateInput(
          title: 'Measurement Without Unit',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Cooler temp',
              itemType: ChecklistItemType.measurement,
              minValue: 0,
              maxValue: 4,
            ),
          ],
        ),
        isNotNull,
      );
      expect(
        validateChecklistTemplateInput(
          title: 'Measurement Min Greater Than Max',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Cooler temp',
              itemType: ChecklistItemType.measurement,
              measurementUnit: '°C',
              minValue: 5,
              maxValue: 4,
            ),
          ],
        ),
        isNotNull,
      );
      // Equal minValue == maxValue is allowed.
      expect(
        validateChecklistTemplateInput(
          title: 'Measurement Exact Target',
          assignedRoles: const <StaffRole>[StaffRole.cook],
          scheduleType: ChecklistScheduleType.adHoc,
          items: const <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Exact check',
              itemType: ChecklistItemType.measurement,
              measurementUnit: '°C',
              minValue: 4,
              maxValue: 4,
            ),
          ],
        ),
        isNull,
      );
    });
  });

  group('Checklist template DTO JSON round-trips', () {
    test('ChecklistTemplate and ChecklistTemplateListResponse round-trip JSON',
        () {
      final createdAt = DateTime.utc(2026, 12, 9, 14);
      final updatedAt = DateTime.utc(2026, 12, 9, 15, 30);
      final template = ChecklistTemplate(
        id: 'tpl-1',
        title: 'Opening Kitchen',
        description: 'Daily opening checks before service.',
        assignedRoles: const <StaffRole>[StaffRole.cook, StaffRole.manager],
        defaultStationId: 'station-1',
        defaultStationName: 'Main Kitchen',
        scheduleType: ChecklistScheduleType.weekly,
        openTime: '06:30',
        dueTime: '09:00',
        weeklyDays: const <int>[1, 3, 5],
        version: 2,
        isActive: true,
        items: const <ChecklistTemplateItem>[
          ChecklistTemplateItem(
            id: 'item-1',
            sortOrder: 0,
            label: 'Sanitize prep tables',
            itemType: ChecklistItemType.checkbox,
            photoRequirement: ChecklistPhotoRequirement.none,
            isRequired: true,
          ),
          ChecklistTemplateItem(
            id: 'item-2',
            sortOrder: 1,
            label: 'Walk-in cooler temp',
            itemType: ChecklistItemType.measurement,
            measurementUnit: '°C',
            minValue: 0,
            maxValue: 4.5,
            photoRequirement: ChecklistPhotoRequirement.required,
            isRequired: true,
          ),
        ],
        createdAtUtc: createdAt,
        updatedAtUtc: updatedAt,
      );

      final roundTripped = ChecklistTemplate.fromJson(template.toJson());
      expect(roundTripped, equals(template));
      expect(roundTripped.hashCode, equals(template.hashCode));
      expect(roundTripped.createdAtUtc.isUtc, isTrue);

      final listResponse = ChecklistTemplateListResponse(
        templates: <ChecklistTemplate>[template],
      );
      expect(
        ChecklistTemplateListResponse.fromJson(listResponse.toJson()),
        equals(listResponse),
      );
    });

    test(
        'CreateChecklistTemplateRequest and UpdateChecklistTemplateRequest '
        'round-trip JSON including numeric int-to-double bounds', () {
      const createRequest = CreateChecklistTemplateRequest(
        title: 'Closing Line',
        description: 'End of night sanitation',
        assignedRoles: <StaffRole>[StaffRole.cook],
        defaultStationId: 'station-1',
        scheduleType: ChecklistScheduleType.daily,
        openTime: '20:00',
        dueTime: '22:30',
        items: <ChecklistTemplateItemInput>[
          ChecklistTemplateItemInput(
            label: 'Freezer temp',
            itemType: ChecklistItemType.measurement,
            measurementUnit: '°C',
            maxValue: -18,
            photoRequirement: ChecklistPhotoRequirement.optional,
          ),
        ],
      );

      final createJson = createRequest.toJson();
      expect(
        CreateChecklistTemplateRequest.fromJson(createJson),
        equals(createRequest),
      );

      const updateRequest = UpdateChecklistTemplateRequest(
        title: 'Closing Line v2',
        assignedRoles: <StaffRole>[StaffRole.cook, StaffRole.packager],
        scheduleType: ChecklistScheduleType.adHoc,
        items: <ChecklistTemplateItemInput>[
          ChecklistTemplateItemInput(
            label: 'Lock dry storage',
            itemType: ChecklistItemType.checkbox,
            isRequired: false,
          ),
        ],
      );

      expect(
        UpdateChecklistTemplateRequest.fromJson(updateRequest.toJson()),
        equals(updateRequest),
      );
    });

    test('checklist template route path helpers build canonical paths', () {
      expect(checklistTemplatesPath, '/api/v1/checklists/templates');
      expect(
        checklistTemplatePath('tpl-1'),
        '/api/v1/checklists/templates/tpl-1',
      );
      expect(
        checklistTemplateDeactivatePath('tpl-1'),
        '/api/v1/checklists/templates/tpl-1/deactivate',
      );
      expect(
        checklistTemplateReactivatePath('tpl-1'),
        '/api/v1/checklists/templates/tpl-1/reactivate',
      );
    });
  });
}
