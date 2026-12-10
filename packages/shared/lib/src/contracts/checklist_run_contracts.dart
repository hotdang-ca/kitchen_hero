import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/checklist_template_contracts.dart';
import 'package:meta/meta.dart';

/// Base REST path for Checklist Run collection endpoints.
const String checklistRunsPath = '/api/v1/checklists/runs';

/// REST path for fetching a single Checklist Run detail.
String checklistRunPath(String runId) =>
    '$checklistRunsPath/${Uri.encodeComponent(runId)}';

final RegExp _checklistDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Returns true iff [raw] is a valid calendar date formatted as `YYYY-MM-DD`.
bool isValidChecklistDate(String raw) {
  final match = _checklistDatePattern.firstMatch(raw.trim());
  if (match == null) return false;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (month < 1 || month > 12 || day < 1 || day > 31) {
    return false;
  }
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}

/// Formats [date] as an ISO calendar date (`YYYY-MM-DD`).
String formatChecklistDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// How a Checklist Run was originated.
enum ChecklistRunType {
  scheduled(wireValue: 'scheduled', displayName: 'Scheduled'),
  adHoc(wireValue: 'ad_hoc', displayName: 'Ad-hoc');

  const ChecklistRunType({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  static ChecklistRunType? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final type in ChecklistRunType.values) {
      if (type.wireValue == normalized) {
        return type;
      }
    }
    return null;
  }

  static ChecklistRunType fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown ChecklistRunType wire value: $value');
    }
    return parsed;
  }
}

/// Lifecycle state of a Checklist Run.
enum ChecklistRunStatus {
  open(wireValue: 'open', displayName: 'Open'),
  overdue(wireValue: 'overdue', displayName: 'Overdue'),
  completed(wireValue: 'completed', displayName: 'Completed'),
  completedLate(wireValue: 'completed_late', displayName: 'Completed Late');

  const ChecklistRunStatus({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get isCompleted =>
      this == ChecklistRunStatus.completed ||
      this == ChecklistRunStatus.completedLate;

  static ChecklistRunStatus? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final status in ChecklistRunStatus.values) {
      if (status.wireValue == normalized) {
        return status;
      }
    }
    return null;
  }

  static ChecklistRunStatus fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown ChecklistRunStatus wire value: $value');
    }
    return parsed;
  }
}

/// Completion state of a snapshotted item within a Checklist Run.
enum ChecklistRunItemState {
  pending(wireValue: 'pending', displayName: 'Pending'),
  checked(wireValue: 'checked', displayName: 'Checked'),
  measured(wireValue: 'measured', displayName: 'Measured'),
  notApplicable(wireValue: 'not_applicable', displayName: 'N/A');

  const ChecklistRunItemState({
    required this.wireValue,
    required this.displayName,
  });

  final String wireValue;
  final String displayName;

  bool get isResolved => this != ChecklistRunItemState.pending;

  static ChecklistRunItemState? tryFromWireValue(String value) {
    final normalized = value.trim().toLowerCase();
    for (final state in ChecklistRunItemState.values) {
      if (state.wireValue == normalized) {
        return state;
      }
    }
    return null;
  }

  static ChecklistRunItemState fromWireValue(String value) {
    final parsed = tryFromWireValue(value);
    if (parsed == null) {
      throw FormatException('Unknown ChecklistRunItemState wire value: $value');
    }
    return parsed;
  }
}

/// Summary representation of a Checklist Run displayed on live Checklists
/// boards across `Manager/Admin`, `Kitchen`, `Packaging`, and `Stations`.
@immutable
class ChecklistRunSummary {
  const ChecklistRunSummary({
    required this.id,
    required this.templateId,
    required this.templateVersion,
    required this.title,
    required this.assignedRoles,
    required this.runType,
    required this.scheduledDate,
    required this.status,
    required this.openedAtUtc,
    required this.totalItemsCount,
    required this.requiredItemsCount,
    required this.resolvedRequiredItemsCount,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.description,
    this.defaultStationId,
    this.defaultStationName,
    this.dueAtUtc,
    this.completedAtUtc,
    this.startedByStaffMemberId,
    this.startedByStaffMemberName,
    this.startedAtStationId,
    this.outOfRangeItemsCount = 0,
  });

  factory ChecklistRunSummary.fromJson(Map<String, Object?> json) {
    final rawRoles = json['assignedRoles']! as List<Object?>;
    return ChecklistRunSummary(
      id: json['id']! as String,
      templateId: json['templateId']! as String,
      templateVersion: json['templateVersion']! as int,
      title: json['title']! as String,
      description: json['description'] as String?,
      defaultStationId: json['defaultStationId'] as String?,
      defaultStationName: json['defaultStationName'] as String?,
      assignedRoles: rawRoles
          .map((value) => StaffRole.fromWireValue(value! as String))
          .toList(growable: false),
      runType: ChecklistRunType.fromWireValue(json['runType']! as String),
      scheduledDate: json['scheduledDate']! as String,
      status: ChecklistRunStatus.fromWireValue(json['status']! as String),
      openedAtUtc: DateTime.parse(json['openedAtUtc']! as String).toUtc(),
      dueAtUtc: json['dueAtUtc'] == null
          ? null
          : DateTime.parse(json['dueAtUtc']! as String).toUtc(),
      completedAtUtc: json['completedAtUtc'] == null
          ? null
          : DateTime.parse(json['completedAtUtc']! as String).toUtc(),
      startedByStaffMemberId: json['startedByStaffMemberId'] as String?,
      startedByStaffMemberName: json['startedByStaffMemberName'] as String?,
      startedAtStationId: json['startedAtStationId'] as String?,
      totalItemsCount: json['totalItemsCount']! as int,
      requiredItemsCount: json['requiredItemsCount']! as int,
      resolvedRequiredItemsCount: json['resolvedRequiredItemsCount']! as int,
      outOfRangeItemsCount: (json['outOfRangeItemsCount'] as int?) ?? 0,
      createdAtUtc: DateTime.parse(json['createdAtUtc']! as String).toUtc(),
      updatedAtUtc: DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String templateId;
  final int templateVersion;
  final String title;
  final String? description;
  final String? defaultStationId;
  final String? defaultStationName;
  final List<StaffRole> assignedRoles;
  final ChecklistRunType runType;
  final String scheduledDate;
  final ChecklistRunStatus status;
  final DateTime openedAtUtc;
  final DateTime? dueAtUtc;
  final DateTime? completedAtUtc;
  final String? startedByStaffMemberId;
  final String? startedByStaffMemberName;
  final String? startedAtStationId;
  final int totalItemsCount;
  final int requiredItemsCount;
  final int resolvedRequiredItemsCount;
  final int outOfRangeItemsCount;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'templateId': templateId,
      'templateVersion': templateVersion,
      'title': title,
      if (description != null) 'description': description,
      if (defaultStationId != null) 'defaultStationId': defaultStationId,
      if (defaultStationName != null) 'defaultStationName': defaultStationName,
      'assignedRoles':
          assignedRoles.map((role) => role.wireValue).toList(growable: false),
      'runType': runType.wireValue,
      'scheduledDate': scheduledDate,
      'status': status.wireValue,
      'openedAtUtc': openedAtUtc.toUtc().toIso8601String(),
      if (dueAtUtc != null) 'dueAtUtc': dueAtUtc!.toUtc().toIso8601String(),
      if (completedAtUtc != null)
        'completedAtUtc': completedAtUtc!.toUtc().toIso8601String(),
      if (startedByStaffMemberId != null)
        'startedByStaffMemberId': startedByStaffMemberId,
      if (startedByStaffMemberName != null)
        'startedByStaffMemberName': startedByStaffMemberName,
      if (startedAtStationId != null) 'startedAtStationId': startedAtStationId,
      'totalItemsCount': totalItemsCount,
      'requiredItemsCount': requiredItemsCount,
      'resolvedRequiredItemsCount': resolvedRequiredItemsCount,
      'outOfRangeItemsCount': outOfRangeItemsCount,
      'createdAtUtc': createdAtUtc.toUtc().toIso8601String(),
      'updatedAtUtc': updatedAtUtc.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistRunSummary &&
        other.id == id &&
        other.templateId == templateId &&
        other.templateVersion == templateVersion &&
        other.title == title &&
        other.description == description &&
        other.defaultStationId == defaultStationId &&
        other.defaultStationName == defaultStationName &&
        _listEquals(other.assignedRoles, assignedRoles) &&
        other.runType == runType &&
        other.scheduledDate == scheduledDate &&
        other.status == status &&
        other.openedAtUtc.toUtc() == openedAtUtc.toUtc() &&
        other.dueAtUtc?.toUtc() == dueAtUtc?.toUtc() &&
        other.completedAtUtc?.toUtc() == completedAtUtc?.toUtc() &&
        other.startedByStaffMemberId == startedByStaffMemberId &&
        other.startedByStaffMemberName == startedByStaffMemberName &&
        other.startedAtStationId == startedAtStationId &&
        other.totalItemsCount == totalItemsCount &&
        other.requiredItemsCount == requiredItemsCount &&
        other.resolvedRequiredItemsCount == resolvedRequiredItemsCount &&
        other.outOfRangeItemsCount == outOfRangeItemsCount &&
        other.createdAtUtc.toUtc() == createdAtUtc.toUtc() &&
        other.updatedAtUtc.toUtc() == updatedAtUtc.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        templateId,
        templateVersion,
        title,
        description,
        defaultStationId,
        defaultStationName,
        Object.hashAll(assignedRoles),
        runType,
        scheduledDate,
        status,
        openedAtUtc.toUtc(),
        dueAtUtc?.toUtc(),
        completedAtUtc?.toUtc(),
        startedByStaffMemberId,
        startedByStaffMemberName,
        startedAtStationId,
        totalItemsCount,
        requiredItemsCount,
        resolvedRequiredItemsCount,
        outOfRangeItemsCount,
        createdAtUtc.toUtc(),
        updatedAtUtc.toUtc(),
      ]);
}

/// Immutable snapshotted task item inside a Checklist Run.
@immutable
class ChecklistRunItem {
  const ChecklistRunItem({
    required this.id,
    required this.runId,
    required this.sortOrder,
    required this.label,
    required this.itemType,
    required this.photoRequirement,
    required this.isRequired,
    required this.state,
    required this.isOutOfRange,
    this.templateItemId,
    this.measurementUnit,
    this.minValue,
    this.maxValue,
    this.measurementValue,
    this.note,
    this.naReason,
    this.updatedByStaffMemberId,
    this.updatedByStaffMemberName,
    this.updatedAtStationId,
    this.updatedAtUtc,
  });

  factory ChecklistRunItem.fromJson(Map<String, Object?> json) {
    return ChecklistRunItem(
      id: json['id']! as String,
      runId: json['runId']! as String,
      templateItemId: json['templateItemId'] as String?,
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
      state: ChecklistRunItemState.fromWireValue(json['state']! as String),
      measurementValue: (json['measurementValue'] as num?)?.toDouble(),
      isOutOfRange: (json['isOutOfRange'] as bool?) ?? false,
      note: json['note'] as String?,
      naReason: json['naReason'] as String?,
      updatedByStaffMemberId: json['updatedByStaffMemberId'] as String?,
      updatedByStaffMemberName: json['updatedByStaffMemberName'] as String?,
      updatedAtStationId: json['updatedAtStationId'] as String?,
      updatedAtUtc: json['updatedAtUtc'] == null
          ? null
          : DateTime.parse(json['updatedAtUtc']! as String).toUtc(),
    );
  }

  final String id;
  final String runId;
  final String? templateItemId;
  final int sortOrder;
  final String label;
  final ChecklistItemType itemType;
  final String? measurementUnit;
  final double? minValue;
  final double? maxValue;
  final ChecklistPhotoRequirement photoRequirement;
  final bool isRequired;
  final ChecklistRunItemState state;
  final double? measurementValue;
  final bool isOutOfRange;
  final String? note;
  final String? naReason;
  final String? updatedByStaffMemberId;
  final String? updatedByStaffMemberName;
  final String? updatedAtStationId;
  final DateTime? updatedAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'runId': runId,
      if (templateItemId != null) 'templateItemId': templateItemId,
      'sortOrder': sortOrder,
      'label': label,
      'itemType': itemType.wireValue,
      if (measurementUnit != null) 'measurementUnit': measurementUnit,
      if (minValue != null) 'minValue': minValue,
      if (maxValue != null) 'maxValue': maxValue,
      'photoRequirement': photoRequirement.wireValue,
      'isRequired': isRequired,
      'state': state.wireValue,
      if (measurementValue != null) 'measurementValue': measurementValue,
      'isOutOfRange': isOutOfRange,
      if (note != null) 'note': note,
      if (naReason != null) 'naReason': naReason,
      if (updatedByStaffMemberId != null)
        'updatedByStaffMemberId': updatedByStaffMemberId,
      if (updatedByStaffMemberName != null)
        'updatedByStaffMemberName': updatedByStaffMemberName,
      if (updatedAtStationId != null) 'updatedAtStationId': updatedAtStationId,
      if (updatedAtUtc != null)
        'updatedAtUtc': updatedAtUtc!.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistRunItem &&
        other.id == id &&
        other.runId == runId &&
        other.templateItemId == templateItemId &&
        other.sortOrder == sortOrder &&
        other.label == label &&
        other.itemType == itemType &&
        other.measurementUnit == measurementUnit &&
        other.minValue == minValue &&
        other.maxValue == maxValue &&
        other.photoRequirement == photoRequirement &&
        other.isRequired == isRequired &&
        other.state == state &&
        other.measurementValue == measurementValue &&
        other.isOutOfRange == isOutOfRange &&
        other.note == note &&
        other.naReason == naReason &&
        other.updatedByStaffMemberId == updatedByStaffMemberId &&
        other.updatedByStaffMemberName == updatedByStaffMemberName &&
        other.updatedAtStationId == updatedAtStationId &&
        other.updatedAtUtc?.toUtc() == updatedAtUtc?.toUtc();
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        runId,
        templateItemId,
        sortOrder,
        label,
        itemType,
        measurementUnit,
        minValue,
        maxValue,
        photoRequirement,
        isRequired,
        state,
        measurementValue,
        isOutOfRange,
        note,
        naReason,
        updatedByStaffMemberId,
        updatedByStaffMemberName,
        updatedAtStationId,
        updatedAtUtc?.toUtc(),
      ]);
}

/// Full detail payload for a single Checklist Run including ordered snapshotted
/// items.
@immutable
class ChecklistRunDetail {
  const ChecklistRunDetail({
    required this.run,
    required this.items,
  });

  factory ChecklistRunDetail.fromJson(Map<String, Object?> json) {
    final rawItems = json['items']! as List<Object?>;
    return ChecklistRunDetail(
      run: ChecklistRunSummary.fromJson(
        Map<String, Object?>.from(json['run']! as Map<Object?, Object?>),
      ),
      items: rawItems
          .map(
            (item) => ChecklistRunItem.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final ChecklistRunSummary run;
  final List<ChecklistRunItem> items;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'run': run.toJson(),
      'items': items.map((item) => item.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistRunDetail &&
        other.run == run &&
        _listEquals(other.items, items);
  }

  @override
  int get hashCode => Object.hash(run, Object.hashAll(items));
}

/// Collection response for `GET /api/v1/checklists/runs`.
@immutable
class ChecklistRunListResponse {
  const ChecklistRunListResponse({
    required this.date,
    required this.todayDate,
    required this.bistroTimezone,
    required this.runs,
  });

  factory ChecklistRunListResponse.fromJson(Map<String, Object?> json) {
    final rawRuns = json['runs']! as List<Object?>;
    return ChecklistRunListResponse(
      date: json['date']! as String,
      todayDate: json['todayDate']! as String,
      bistroTimezone: json['bistroTimezone']! as String,
      runs: rawRuns
          .map(
            (item) => ChecklistRunSummary.fromJson(
              Map<String, Object?>.from(item! as Map<Object?, Object?>),
            ),
          )
          .toList(growable: false),
    );
  }

  final String date;
  final String todayDate;
  final String bistroTimezone;
  final List<ChecklistRunSummary> runs;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'date': date,
      'todayDate': todayDate,
      'bistroTimezone': bistroTimezone,
      'runs': runs.map((run) => run.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChecklistRunListResponse &&
        other.date == date &&
        other.todayDate == todayDate &&
        other.bistroTimezone == bistroTimezone &&
        _listEquals(other.runs, runs);
  }

  @override
  int get hashCode => Object.hash(
        date,
        todayDate,
        bistroTimezone,
        Object.hashAll(runs),
      );
}

/// Request payload for starting an ad-hoc Checklist Run from an active
/// Checklist Template.
@immutable
class StartAdHocChecklistRunRequest {
  const StartAdHocChecklistRunRequest({
    required this.templateId,
    this.dueAtUtc,
  });

  factory StartAdHocChecklistRunRequest.fromJson(Map<String, Object?> json) {
    return StartAdHocChecklistRunRequest(
      templateId: json['templateId']! as String,
      dueAtUtc: json['dueAtUtc'] == null
          ? null
          : DateTime.parse(json['dueAtUtc']! as String).toUtc(),
    );
  }

  final String templateId;
  final DateTime? dueAtUtc;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'templateId': templateId,
      if (dueAtUtc != null) 'dueAtUtc': dueAtUtc!.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StartAdHocChecklistRunRequest &&
        other.templateId == templateId &&
        other.dueAtUtc?.toUtc() == dueAtUtc?.toUtc();
  }

  @override
  int get hashCode => Object.hash(templateId, dueAtUtc?.toUtc());
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
