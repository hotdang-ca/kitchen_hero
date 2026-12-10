import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:meta/meta.dart';

/// Base REST path for Checklist Template collection endpoints.
const String checklistTemplatesPath = '/api/v1/checklists/templates';

/// REST path for fetching or updating a single Checklist Template.
String checklistTemplatePath(String templateId) =>
    '$checklistTemplatesPath/${Uri.encodeComponent(templateId)}';

/// REST path for deactivating (archiving) a Checklist Template.
String checklistTemplateDeactivatePath(String templateId) =>
    '${checklistTemplatePath(templateId)}/deactivate';

/// REST path for reactivating a previously archived Checklist Template.
String checklistTemplateReactivatePath(String templateId) =>
    '${checklistTemplatePath(templateId)}/reactivate';

/// Minimum ISO-8601 weekday number (Monday = 1).
const int minChecklistWeekday = 1;

/// Maximum ISO-8601 weekday number (Sunday = 7).
const int maxChecklistWeekday = 7;

/// Canonical ISO-8601 weekday list (Monday = 1 .. Sunday = 7).
const List<int> allChecklistWeekdays = <int>[1, 2, 3, 4, 5, 6, 7];

/// Short display label for an ISO-8601 weekday number (`1`..`7`).
String checklistWeekdayShortLabel(int weekday) {
  return switch (weekday) {
    1 => 'Mon',
    2 => 'Tue',
    3 => 'Wed',
    4 => 'Thu',
    5 => 'Fri',
    6 => 'Sat',
    7 => 'Sun',
    _ => throw RangeError.range(
        weekday,
        minChecklistWeekday,
        maxChecklistWeekday,
        'weekday',
      ),
  };
}

final RegExp _localTimePattern = RegExp(r'^(\d{2}):(\d{2})$');

/// Parses a strict 24-hour `HH:MM` local time string (`00:00`..`23:59`).
/// Returns `null` if the format or numeric bounds are invalid.
({int hour, int minute})? tryParseChecklistLocalTime(String raw) {
  final match = _localTimePattern.firstMatch(raw.trim());
  if (match == null) return null;
  final hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return null;
  }
  return (hour: hour, minute: minute);
}

/// Returns true iff [raw] is a valid strict 24-hour `HH:MM` local time string.
bool isValidChecklistLocalTime(String raw) =>
    tryParseChecklistLocalTime(raw) != null;

/// Compares two valid `HH:MM` local time strings chronologically within a day.
int compareChecklistLocalTimes(String a, String b) {
  final parsedA = tryParseChecklistLocalTime(a);
  final parsedB = tryParseChecklistLocalTime(b);
  if (parsedA == null) {
    throw FormatException('Invalid local time: $a');
  }
  if (parsedB == null) {
    throw FormatException('Invalid local time: $b');
  }
  final minutesA = parsedA.hour * 60 + parsedA.minute;
  final minutesB = parsedB.hour * 60 + parsedB.minute;
  return minutesA.compareTo(minutesB);
}

/// Recurrence rule for generating scheduled Checklist Runs from a template.
enum ChecklistScheduleType {
  adHoc(wireValue: 'ad_hoc', displayName: 'Ad-hoc'),
  daily(wireValue: 'daily', displayName: 'Daily'),
  weekdays(wireValue: 'weekdays', displayName: 'Weekdays (Mon–Fri)'),
  weekly(wireValue: 'weekly', displayName: 'Weekly');

  const ChecklistScheduleType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get requiresTimeWindow => this != ChecklistScheduleType.adHoc;

  static ChecklistScheduleType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in ChecklistScheduleType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    return null;
  }

  static ChecklistScheduleType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown ChecklistScheduleType wire value: $value');
    }
    return parsed;
  }
}

/// Kind of task item inside a Checklist Template or Checklist Run.
enum ChecklistItemType {
  checkbox(wireValue: 'checkbox', displayName: 'Checkbox'),
  measurement(wireValue: 'measurement', displayName: 'Measurement');

  const ChecklistItemType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ChecklistItemType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in ChecklistItemType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    return null;
  }

  static ChecklistItemType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown ChecklistItemType wire value: $value');
    }
    return parsed;
  }
}

/// Photo evidence policy attached to a Checklist Template item.
enum ChecklistPhotoRequirement {
  none(wireValue: 'none', displayName: 'None'),
  optional(wireValue: 'optional', displayName: 'Optional'),
  required(wireValue: 'required', displayName: 'Required');

  const ChecklistPhotoRequirement({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ChecklistPhotoRequirement? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final req in ChecklistPhotoRequirement.values) {
      if (req.wireValue == normalized) {
        return req;
      }
    }
    return null;
  }

  static ChecklistPhotoRequirement fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException(
        'Unknown ChecklistPhotoRequirement wire value: $value',
      );
    }
    return parsed;
  }
}

/// Validates a Checklist Template payload identically on API and Flutter
/// clients. Returns a human-readable validation message or `null` when valid.
String? validateChecklistTemplateInput({
  required String title,
  required List<StaffRole> assignedRoles,
  required ChecklistScheduleType scheduleType,
  required List<ChecklistTemplateItemInput> items,
  String? openTime,
  String? dueTime,
  List<int>? weeklyDays,
}) {
  if (title.trim().isEmpty) {
    return 'Checklist Template title is required.';
  }
  if (assignedRoles.isEmpty) {
    return 'At least one assigned Role is required.';
  }

  final hasOpenTime = openTime != null && openTime.trim().isNotEmpty;
  final hasDueTime = dueTime != null && dueTime.trim().isNotEmpty;
  final hasWeeklyDays = weeklyDays != null && weeklyDays.isNotEmpty;

  switch (scheduleType) {
    case ChecklistScheduleType.adHoc:
      if (hasOpenTime || hasDueTime) {
        return 'Ad-hoc Checklist Templates must not specify open or due times.';
      }
      if (hasWeeklyDays) {
        return 'Ad-hoc Checklist Templates must not specify weekdays.';
      }
    case ChecklistScheduleType.daily:
    case ChecklistScheduleType.weekdays:
      if (!hasOpenTime || !hasDueTime) {
        return 'Scheduled Checklist Templates require both openTime and '
            'dueTime in HH:MM format.';
      }
      if (!isValidChecklistLocalTime(openTime) ||
          !isValidChecklistLocalTime(dueTime)) {
        return 'Fields "openTime" and "dueTime" must be valid 24-hour HH:MM '
            'times (00:00–23:59).';
      }
      if (compareChecklistLocalTimes(openTime, dueTime) >= 0) {
        return 'Field "openTime" must be earlier than "dueTime" on the same '
            'day.';
      }
      if (hasWeeklyDays) {
        return 'Only weekly Checklist Templates may specify weekdays.';
      }
    case ChecklistScheduleType.weekly:
      if (!hasOpenTime || !hasDueTime) {
        return 'Weekly Checklist Templates require both openTime and dueTime '
            'in HH:MM format.';
      }
      if (!isValidChecklistLocalTime(openTime) ||
          !isValidChecklistLocalTime(dueTime)) {
        return 'Fields "openTime" and "dueTime" must be valid 24-hour HH:MM '
            'times (00:00–23:59).';
      }
      if (compareChecklistLocalTimes(openTime, dueTime) >= 0) {
        return 'Field "openTime" must be earlier than "dueTime" on the same '
            'day.';
      }
      if (!hasWeeklyDays) {
        return 'Weekly Checklist Templates require at least one weekday '
            '(1=Mon..7=Sun).';
      }
      for (final day in weeklyDays) {
        if (day < minChecklistWeekday || day > maxChecklistWeekday) {
          return 'Weekly weekdays must be integers between '
              '$minChecklistWeekday and $maxChecklistWeekday.';
        }
      }
  }

  if (items.isEmpty) {
    return 'Checklist Template requires at least one item.';
  }

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final position = i + 1;
    if (item.label.trim().isEmpty) {
      return 'Item #$position requires a label.';
    }
    switch (item.itemType) {
      case ChecklistItemType.checkbox:
        if (item.measurementUnit != null ||
            item.minValue != null ||
            item.maxValue != null) {
          return 'Item #$position is a checkbox item and cannot specify a '
              'measurement unit or numeric bounds.';
        }
      case ChecklistItemType.measurement:
        final unit = item.measurementUnit?.trim() ?? '';
        if (unit.isEmpty) {
          return 'Item #$position is a measurement item and requires a '
              'measurement unit.';
        }
        final minValue = item.minValue;
        final maxValue = item.maxValue;
        if (minValue != null && !minValue.isFinite) {
          return 'Item #$position minimum bound must be a finite number.';
        }
        if (maxValue != null && !maxValue.isFinite) {
          return 'Item #$position maximum bound must be a finite number.';
        }
        if (minValue != null && maxValue != null && minValue > maxValue) {
          return 'Item #$position minimum bound cannot exceed its maximum '
              'bound.';
        }
    }
  }

  return null;
}

/// Ordered item definition supplied when creating or editing a Checklist
/// Template.
@immutable
class ChecklistTemplateItemInput {
  const ChecklistTemplateItemInput({
    required this.label,
    required this.itemType,
    this.measurementUnit,
    this.minValue,
    this.maxValue,
    this.photoRequirement = ChecklistPhotoRequirement.none,
    this.isRequired = true,
  });

  factory ChecklistTemplateItemInput.fromJson(Map<String, Object?> json) {
    return ChecklistTemplateItemInput(
      label: json['label']! as String,
      itemType: ChecklistItemType.fromWireValue(json['itemType']! as String),
      measurementUnit: json['measurementUnit'] as String?,
      minValue: (json['minValue'] as num?)?.toDouble(),
      maxValue: (json['maxValue'] as num?)?.toDouble(),
      photoRequirement: json['photoRequirement'] == null
          ? ChecklistPhotoRequirement.none
          : ChecklistPhotoRequirement.fromWireValue(
              json['photoRequirement']! as String,
            ),
      isRequired: (json['isRequired'] as bool?) ?? true,
    );
  }

  final String label;
  final ChecklistItemType itemType;
  final String? measurementUnit;
  final double? minValue;
  final double? maxValue;
  final ChecklistPhotoRequirement photoRequirement;
  final bool isRequired;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'label': label,
      'itemType': itemType.wireValue,
      if (measurementUnit != null) 'measurementUnit': measurementUnit,
      if (minValue != null) 'minValue': minValue,
      if (maxValue != null) 'maxValue': maxValue,
      'photoRequirement': photoRequirement.wireValue,
      'isRequired': isRequired,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistTemplateItemInput &&
        other.label == label &&
        other.itemType == itemType &&
        other.measurementUnit == measurementUnit &&
        other.minValue == minValue &&
        other.maxValue == maxValue &&
        other.photoRequirement == photoRequirement &&
        other.isRequired == isRequired;
  }

  @override
  int get hashCode => Object.hash(
        label,
        itemType,
        measurementUnit,
        minValue,
        maxValue,
        photoRequirement,
        isRequired,
      );
}

/// Persisted ordered item inside a Checklist Template.
@immutable
class ChecklistTemplateItem {
  const ChecklistTemplateItem({
    required this.id,
    required this.sortOrder,
    required this.label,
    required this.itemType,
    required this.photoRequirement,
    required this.isRequired,
    this.measurementUnit,
    this.minValue,
    this.maxValue,
  });

  factory ChecklistTemplateItem.fromJson(Map<String, Object?> json) {
    return ChecklistTemplateItem(
      id: json['id']! as String,
      sortOrder: json['sortOrder']! as int,
      label: json['label']! as String,
      itemType: ChecklistItemType.fromWireValue(json['itemType']! as String),
      measurementUnit: json['measurementUnit'] as String?,
      minValue: (json['minValue'] as num?)?.toDouble(),
      maxValue: (json['maxValue'] as num?)?.toDouble(),
      photoRequirement: ChecklistPhotoRequirement.fromWireValue(
        json['photoRequirement']! as String,
      ),
      isRequired: json['isRequired']! as bool,
    );
  }

  final String id;
  final int sortOrder;
  final String label;
  final ChecklistItemType itemType;
  final String? measurementUnit;
  final double? minValue;
  final double? maxValue;
  final ChecklistPhotoRequirement photoRequirement;
  final bool isRequired;

  ChecklistTemplateItemInput toInput() {
    return ChecklistTemplateItemInput(
      label: label,
      itemType: itemType,
      measurementUnit: measurementUnit,
      minValue: minValue,
      maxValue: maxValue,
      photoRequirement: photoRequirement,
      isRequired: isRequired,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'sortOrder': sortOrder,
      'label': label,
      'itemType': itemType.wireValue,
      if (measurementUnit != null) 'measurementUnit': measurementUnit,
      if (minValue != null) 'minValue': minValue,
      if (maxValue != null) 'maxValue': maxValue,
      'photoRequirement': photoRequirement.wireValue,
      'isRequired': isRequired,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistTemplateItem &&
        other.id == id &&
        other.sortOrder == sortOrder &&
        other.label == label &&
        other.itemType == itemType &&
        other.measurementUnit == measurementUnit &&
        other.minValue == minValue &&
        other.maxValue == maxValue &&
        other.photoRequirement == photoRequirement &&
        other.isRequired == isRequired;
  }

  @override
  int get hashCode => Object.hash(
        id,
        sortOrder,
        label,
        itemType,
        measurementUnit,
        minValue,
        maxValue,
        photoRequirement,
        isRequired,
      );
}

/// Reusable, versioned Checklist Template maintained by Admins.
@immutable
class ChecklistTemplate {
  const ChecklistTemplate({
    required this.id,
    required this.title,
    required this.assignedRoles,
    required this.scheduleType,
    required this.version,
    required this.isActive,
    required this.items,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.description,
    this.defaultStationId,
    this.defaultStationName,
    this.openTime,
    this.dueTime,
    this.weeklyDays,
  });

  factory ChecklistTemplate.fromJson(Map<String, Object?> json) {
    final rawRoles = json['assignedRoles']! as List<Object?>;
    final rawWeeklyDays = json['weeklyDays'] as List<Object?>?;
    final rawItems = json['items']! as List<Object?>;
    return ChecklistTemplate(
      id: json['id']! as String,
      title: json['title']! as String,
      description: json['description'] as String?,
      assignedRoles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      defaultStationId: json['defaultStationId'] as String?,
      defaultStationName: json['defaultStationName'] as String?,
      scheduleType: ChecklistScheduleType.fromWireValue(
        json['scheduleType']! as String,
      ),
      openTime: json['openTime'] as String?,
      dueTime: json['dueTime'] as String?,
      weeklyDays:
          rawWeeklyDays?.map((value) => value! as int).toList(growable: false),
      version: json['version']! as int,
      isActive: json['isActive']! as bool,
      items: rawItems
          .map(
            (item) => ChecklistTemplateItem.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String title;
  final String? description;
  final List<StaffRole> assignedRoles;
  final String? defaultStationId;
  final String? defaultStationName;
  final ChecklistScheduleType scheduleType;
  final String? openTime;
  final String? dueTime;
  final List<int>? weeklyDays;
  final int version;
  final bool isActive;
  final List<ChecklistTemplateItem> items;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'title': title,
      if (description != null) 'description': description,
      'assignedRoles':
          assignedRoles.map((role) => role.wireValue).toList(growable: false),
      if (defaultStationId != null) 'defaultStationId': defaultStationId,
      if (defaultStationName != null) 'defaultStationName': defaultStationName,
      'scheduleType': scheduleType.wireValue,
      if (openTime != null) 'openTime': openTime,
      if (dueTime != null) 'dueTime': dueTime,
      if (weeklyDays != null) 'weeklyDays': weeklyDays,
      'version': version,
      'isActive': isActive,
      'items': items.map((item) => item.toJson()).toList(growable: false),
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistTemplate &&
        other.id == id &&
        other.title == title &&
        other.description == description &&
        _listEquals(other.assignedRoles, assignedRoles) &&
        other.defaultStationId == defaultStationId &&
        other.defaultStationName == defaultStationName &&
        other.scheduleType == scheduleType &&
        other.openTime == openTime &&
        other.dueTime == dueTime &&
        _nullableListEquals(other.weeklyDays, weeklyDays) &&
        other.version == version &&
        other.isActive == isActive &&
        _listEquals(other.items, items) &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hash(
        id,
        title,
        description,
        Object.hashAll(assignedRoles),
        defaultStationId,
        defaultStationName,
        scheduleType,
        openTime,
        dueTime,
        weeklyDays == null ? null : Object.hashAll(weeklyDays!),
        version,
        isActive,
        Object.hashAll(items),
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      );
}

@immutable
class ChecklistTemplateListResponse {
  const ChecklistTemplateListResponse({required this.templates});

  factory ChecklistTemplateListResponse.fromJson(Map<String, Object?> json) {
    final rawTemplates = json['templates']! as List<Object?>;
    return ChecklistTemplateListResponse(
      templates: rawTemplates
          .map(
            (item) => ChecklistTemplate.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final List<ChecklistTemplate> templates;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'templates': templates.map((t) => t.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistTemplateListResponse &&
        _listEquals(other.templates, templates);
  }

  @override
  int get hashCode => Object.hashAll(templates);
}

@immutable
class CreateChecklistTemplateRequest {
  const CreateChecklistTemplateRequest({
    required this.title,
    required this.assignedRoles,
    required this.scheduleType,
    required this.items,
    this.description,
    this.defaultStationId,
    this.openTime,
    this.dueTime,
    this.weeklyDays,
  });

  factory CreateChecklistTemplateRequest.fromJson(Map<String, Object?> json) {
    final rawRoles = json['assignedRoles']! as List<Object?>;
    final rawWeeklyDays = json['weeklyDays'] as List<Object?>?;
    final rawItems = json['items']! as List<Object?>;
    return CreateChecklistTemplateRequest(
      title: json['title']! as String,
      description: json['description'] as String?,
      assignedRoles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      defaultStationId: json['defaultStationId'] as String?,
      scheduleType: ChecklistScheduleType.fromWireValue(
        json['scheduleType']! as String,
      ),
      openTime: json['openTime'] as String?,
      dueTime: json['dueTime'] as String?,
      weeklyDays:
          rawWeeklyDays?.map((value) => value! as int).toList(growable: false),
      items: rawItems
          .map(
            (item) => ChecklistTemplateItemInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String title;
  final String? description;
  final List<StaffRole> assignedRoles;
  final String? defaultStationId;
  final ChecklistScheduleType scheduleType;
  final String? openTime;
  final String? dueTime;
  final List<int>? weeklyDays;
  final List<ChecklistTemplateItemInput> items;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'title': title,
      if (description != null) 'description': description,
      'assignedRoles':
          assignedRoles.map((role) => role.wireValue).toList(growable: false),
      if (defaultStationId != null) 'defaultStationId': defaultStationId,
      'scheduleType': scheduleType.wireValue,
      if (openTime != null) 'openTime': openTime,
      if (dueTime != null) 'dueTime': dueTime,
      if (weeklyDays != null) 'weeklyDays': weeklyDays,
      'items': items.map((item) => item.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CreateChecklistTemplateRequest &&
        other.title == title &&
        other.description == description &&
        _listEquals(other.assignedRoles, assignedRoles) &&
        other.defaultStationId == defaultStationId &&
        other.scheduleType == scheduleType &&
        other.openTime == openTime &&
        other.dueTime == dueTime &&
        _nullableListEquals(other.weeklyDays, weeklyDays) &&
        _listEquals(other.items, items);
  }

  @override
  int get hashCode => Object.hash(
        title,
        description,
        Object.hashAll(assignedRoles),
        defaultStationId,
        scheduleType,
        openTime,
        dueTime,
        weeklyDays == null ? null : Object.hashAll(weeklyDays!),
        Object.hashAll(items),
      );
}

@immutable
class UpdateChecklistTemplateRequest {
  const UpdateChecklistTemplateRequest({
    required this.title,
    required this.assignedRoles,
    required this.scheduleType,
    required this.items,
    this.description,
    this.defaultStationId,
    this.openTime,
    this.dueTime,
    this.weeklyDays,
  });

  factory UpdateChecklistTemplateRequest.fromJson(Map<String, Object?> json) {
    final rawRoles = json['assignedRoles']! as List<Object?>;
    final rawWeeklyDays = json['weeklyDays'] as List<Object?>?;
    final rawItems = json['items']! as List<Object?>;
    return UpdateChecklistTemplateRequest(
      title: json['title']! as String,
      description: json['description'] as String?,
      assignedRoles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      defaultStationId: json['defaultStationId'] as String?,
      scheduleType: ChecklistScheduleType.fromWireValue(
        json['scheduleType']! as String,
      ),
      openTime: json['openTime'] as String?,
      dueTime: json['dueTime'] as String?,
      weeklyDays:
          rawWeeklyDays?.map((value) => value! as int).toList(growable: false),
      items: rawItems
          .map(
            (item) => ChecklistTemplateItemInput.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String title;
  final String? description;
  final List<StaffRole> assignedRoles;
  final String? defaultStationId;
  final ChecklistScheduleType scheduleType;
  final String? openTime;
  final String? dueTime;
  final List<int>? weeklyDays;
  final List<ChecklistTemplateItemInput> items;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'title': title,
      if (description != null) 'description': description,
      'assignedRoles':
          assignedRoles.map((role) => role.wireValue).toList(growable: false),
      if (defaultStationId != null) 'defaultStationId': defaultStationId,
      'scheduleType': scheduleType.wireValue,
      if (openTime != null) 'openTime': openTime,
      if (dueTime != null) 'dueTime': dueTime,
      if (weeklyDays != null) 'weeklyDays': weeklyDays,
      'items': items.map((item) => item.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is UpdateChecklistTemplateRequest &&
        other.title == title &&
        other.description == description &&
        _listEquals(other.assignedRoles, assignedRoles) &&
        other.defaultStationId == defaultStationId &&
        other.scheduleType == scheduleType &&
        other.openTime == openTime &&
        other.dueTime == dueTime &&
        _nullableListEquals(other.weeklyDays, weeklyDays) &&
        _listEquals(other.items, items);
  }

  @override
  int get hashCode => Object.hash(
        title,
        description,
        Object.hashAll(assignedRoles),
        defaultStationId,
        scheduleType,
        openTime,
        dueTime,
        weeklyDays == null ? null : Object.hashAll(weeklyDays!),
        Object.hashAll(items),
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (a == null && b == null) return true;
  if (a == null || b == null) return false;
  return _listEquals(a, b);
}
