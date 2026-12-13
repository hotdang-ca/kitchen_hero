import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_exceptions.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleChecklistTemplatesCollection(
  RequestContext context,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListTemplates(context),
    HttpMethod.post => _handleCreateTemplate(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleChecklistTemplateById(
  RequestContext context,
  String templateId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleGetTemplate(context, templateId),
    HttpMethod.put => _handleUpdateTemplate(context, templateId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleDeactivateChecklistTemplate(
  RequestContext context,
  String templateId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated =
          await dependencies.checklistTemplateService.deactivateTemplate(
        actorStaffMemberId: principal.staffMember.id,
        templateId: templateId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleReactivateChecklistTemplate(
  RequestContext context,
  String templateId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated =
          await dependencies.checklistTemplateService.reactivateTemplate(
        actorStaffMemberId: principal.staffMember.id,
        templateId: templateId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> _handleListTemplates(RequestContext context) async {
  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final rawIncludeInactive =
          authenticatedContext.request.uri.queryParameters['includeInactive'];
      final includeInactive = _parseOptionalBoolQuery(
        rawIncludeInactive,
        paramName: 'includeInactive',
      );
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final templates =
          await dependencies.checklistTemplateService.listTemplates(
        principal: principal,
        includeInactive: includeInactive,
      );
      return Response.json(
        body: ChecklistTemplateListResponse(templates: templates).toJson(),
      );
    },
  );
}

Future<Response> _handleGetTemplate(
  RequestContext context,
  String templateId,
) async {
  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final template = await dependencies.checklistTemplateService.getTemplate(
        principal: principal,
        templateId: templateId,
      );
      return Response.json(body: template.toJson());
    },
  );
}

Future<Response> _handleCreateTemplate(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final parsed = _parseTemplatePayload(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created =
          await dependencies.checklistTemplateService.createTemplate(
        actorStaffMemberId: principal.staffMember.id,
        request: CreateChecklistTemplateRequest(
          title: parsed.title,
          description: parsed.description,
          assignedRoles: parsed.assignedRoles,
          defaultStationId: parsed.defaultStationId,
          scheduleType: parsed.scheduleType,
          openTime: parsed.openTime,
          dueTime: parsed.dueTime,
          weeklyDays: parsed.weeklyDays,
          items: parsed.items,
        ),
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: created.toJson(),
      );
    },
  );
}

Future<Response> _handleUpdateTemplate(
  RequestContext context,
  String templateId,
) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final parsed = _parseTemplatePayload(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated =
          await dependencies.checklistTemplateService.updateTemplate(
        actorStaffMemberId: principal.staffMember.id,
        templateId: templateId,
        request: UpdateChecklistTemplateRequest(
          title: parsed.title,
          description: parsed.description,
          assignedRoles: parsed.assignedRoles,
          defaultStationId: parsed.defaultStationId,
          scheduleType: parsed.scheduleType,
          openTime: parsed.openTime,
          dueTime: parsed.dueTime,
          weeklyDays: parsed.weeklyDays,
          items: parsed.items,
        ),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

bool _parseOptionalBoolQuery(String? raw, {required String paramName}) {
  if (raw == null || raw.trim().isEmpty) return false;
  return switch (raw.trim().toLowerCase()) {
    'true' => true,
    'false' => false,
    _ => throw ChecklistException.validation(
        'Query parameter "$paramName" must be "true" or "false".',
      ),
  };
}

_ParsedTemplateBody _parseTemplatePayload(Map<String, Object?> json) {
  final rawTitle = json['title'];
  if (rawTitle is! String) {
    throw ChecklistException.validation('Field "title" must be a string.');
  }

  final rawDescription = json['description'];
  if (rawDescription != null && rawDescription is! String) {
    throw ChecklistException.validation(
      'Field "description" must be a string or null.',
    );
  }

  final rawRoles = json['assignedRoles'];
  if (rawRoles is! List) {
    throw ChecklistException.validation(
      'Field "assignedRoles" must be a list of Role names.',
    );
  }
  final assignedRoles = <StaffRole>[];
  for (final entry in rawRoles) {
    if (entry is! String) {
      throw ChecklistException.validation(
        'Each entry in "assignedRoles" must be a Role string.',
      );
    }
    final parsedRole = StaffRole.tryFromWireValue(entry);
    if (parsedRole == null) {
      throw ChecklistException.validation(
        'Unknown Role "$entry" in "assignedRoles".',
      );
    }
    assignedRoles.add(parsedRole);
  }

  final rawDefaultStationId = json['defaultStationId'];
  if (rawDefaultStationId != null && rawDefaultStationId is! String) {
    throw ChecklistException.validation(
      'Field "defaultStationId" must be a string or null.',
    );
  }

  final rawScheduleType = json['scheduleType'];
  if (rawScheduleType is! String) {
    throw ChecklistException.validation(
      'Field "scheduleType" must be a string.',
    );
  }
  final scheduleType = ChecklistScheduleType.tryFromWireValue(rawScheduleType);
  if (scheduleType == null) {
    throw ChecklistException.validation(
      'Field "scheduleType" must be one of "ad_hoc", "daily", "weekdays", or '
      '"weekly".',
    );
  }

  final rawOpenTime = json['openTime'];
  if (rawOpenTime != null && rawOpenTime is! String) {
    throw ChecklistException.validation(
      'Field "openTime" must be a string or null.',
    );
  }

  final rawDueTime = json['dueTime'];
  if (rawDueTime != null && rawDueTime is! String) {
    throw ChecklistException.validation(
      'Field "dueTime" must be a string or null.',
    );
  }

  final rawWeeklyDays = json['weeklyDays'];
  List<int>? weeklyDays;
  if (rawWeeklyDays != null) {
    if (rawWeeklyDays is! List) {
      throw ChecklistException.validation(
        'Field "weeklyDays" must be a list of weekday integers (1..7) or null.',
      );
    }
    weeklyDays = <int>[];
    for (final entry in rawWeeklyDays) {
      if (entry is! int) {
        throw ChecklistException.validation(
          'Each entry in "weeklyDays" must be an integer between 1 and 7.',
        );
      }
      weeklyDays.add(entry);
    }
  }

  final rawItems = json['items'];
  if (rawItems is! List) {
    throw ChecklistException.validation(
      'Field "items" must be a list of Checklist Template items.',
    );
  }

  final items = <ChecklistTemplateItemInput>[];
  for (var i = 0; i < rawItems.length; i++) {
    final rawItem = rawItems[i];
    if (rawItem is! Map) {
      throw ChecklistException.validation(
        'Item #${i + 1} must be a JSON object.',
      );
    }
    final itemMap = Map<String, Object?>.from(rawItem);
    items.add(_parseTemplateItem(itemMap, index: i + 1));
  }

  return _ParsedTemplateBody(
    title: rawTitle,
    description: rawDescription as String?,
    assignedRoles: assignedRoles,
    defaultStationId: rawDefaultStationId as String?,
    scheduleType: scheduleType,
    openTime: rawOpenTime as String?,
    dueTime: rawDueTime as String?,
    weeklyDays: weeklyDays,
    items: items,
  );
}

ChecklistTemplateItemInput _parseTemplateItem(
  Map<String, Object?> json, {
  required int index,
}) {
  final rawLabel = json['label'];
  if (rawLabel is! String) {
    throw ChecklistException.validation(
      'Item #$index field "label" must be a string.',
    );
  }

  final rawItemType = json['itemType'];
  if (rawItemType is! String) {
    throw ChecklistException.validation(
      'Item #$index field "itemType" must be a string.',
    );
  }
  final itemType = ChecklistItemType.tryFromWireValue(rawItemType);
  if (itemType == null) {
    throw ChecklistException.validation(
      'Item #$index field "itemType" must be "checkbox" or "measurement".',
    );
  }

  final rawUnit = json['measurementUnit'];
  if (rawUnit != null && rawUnit is! String) {
    throw ChecklistException.validation(
      'Item #$index field "measurementUnit" must be a string or null.',
    );
  }

  final rawMin = json['minValue'];
  if (rawMin != null && rawMin is! num) {
    throw ChecklistException.validation(
      'Item #$index field "minValue" must be a number or null.',
    );
  }

  final rawMax = json['maxValue'];
  if (rawMax != null && rawMax is! num) {
    throw ChecklistException.validation(
      'Item #$index field "maxValue" must be a number or null.',
    );
  }

  final rawPhotoRequirement = json['photoRequirement'];
  var photoRequirement = ChecklistPhotoRequirement.none;
  if (rawPhotoRequirement != null) {
    if (rawPhotoRequirement is! String) {
      throw ChecklistException.validation(
        'Item #$index field "photoRequirement" must be a string.',
      );
    }
    final parsedReq =
        ChecklistPhotoRequirement.tryFromWireValue(rawPhotoRequirement);
    if (parsedReq == null) {
      throw ChecklistException.validation(
        'Item #$index field "photoRequirement" must be "none", "optional", '
        'or "required".',
      );
    }
    photoRequirement = parsedReq;
  }

  final rawIsRequired = json['isRequired'];
  if (rawIsRequired != null && rawIsRequired is! bool) {
    throw ChecklistException.validation(
      'Item #$index field "isRequired" must be a boolean.',
    );
  }

  return ChecklistTemplateItemInput(
    label: rawLabel,
    itemType: itemType,
    measurementUnit: rawUnit as String?,
    minValue: (rawMin as num?)?.toDouble(),
    maxValue: (rawMax as num?)?.toDouble(),
    photoRequirement: photoRequirement,
    isRequired: (rawIsRequired as bool?) ?? true,
  );
}

class _ParsedTemplateBody {
  const _ParsedTemplateBody({
    required this.title,
    required this.description,
    required this.assignedRoles,
    required this.defaultStationId,
    required this.scheduleType,
    required this.openTime,
    required this.dueTime,
    required this.weeklyDays,
    required this.items,
  });

  final String title;
  final String? description;
  final List<StaffRole> assignedRoles;
  final String? defaultStationId;
  final ChecklistScheduleType scheduleType;
  final String? openTime;
  final String? dueTime;
  final List<int>? weeklyDays;
  final List<ChecklistTemplateItemInput> items;
}
