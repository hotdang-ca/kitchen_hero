import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_exceptions.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/http/idempotency_service.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleChecklistRunsCollection(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListRuns(context),
    HttpMethod.post => _handleStartAdHocRun(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleChecklistRunById(
  RequestContext context,
  String runId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final detail = await dependencies.checklistRunService.getRunDetail(
        principal: principal,
        runId: runId,
      );
      return Response.json(body: detail.toJson());
    },
  );
}

Future<Response> _handleListRuns(RequestContext context) async {
  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final dateParam =
          authenticatedContext.request.uri.queryParameters['date'];
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final response = await dependencies.checklistRunService.listRuns(
        principal: principal,
        date: dateParam,
      );
      return Response.json(body: response.toJson());
    },
  );
}

Future<Response> _handleStartAdHocRun(RequestContext context) async {
  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseStartAdHocRunPayload(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final detail = await dependencies.checklistRunService.startAdHocRun(
        attribution: attribution,
        request: request,
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: detail.toJson(),
      );
    },
  );
}

StartAdHocChecklistRunRequest _parseStartAdHocRunPayload(
  Map<String, Object?> json,
) {
  final rawTemplateId = json['templateId'];
  if (rawTemplateId is! String || rawTemplateId.trim().isEmpty) {
    throw ChecklistException.validation(
      'Field "templateId" must be a non-empty string.',
    );
  }

  final rawDueAt = json['dueAtUtc'];
  DateTime? dueAtUtc;
  if (rawDueAt != null) {
    if (rawDueAt is! String) {
      throw ChecklistException.validation(
        'Field "dueAtUtc" must be an ISO-8601 timestamp string or null.',
      );
    }
    final parsed = DateTime.tryParse(rawDueAt.trim());
    if (parsed == null) {
      throw ChecklistException.validation(
        'Field "dueAtUtc" must be a valid ISO-8601 timestamp.',
      );
    }
    dueAtUtc = parsed.toUtc();
  }

  return StartAdHocChecklistRunRequest(
    templateId: rawTemplateId.trim(),
    dueAtUtc: dueAtUtc,
  );
}

Future<Response> handleChecklistRunItemById(
  RequestContext context,
  String runId,
  String itemId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.patch);
  if (rejected != null) return rejected;

  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForAttribution(attribution),
        payload: body.json,
        action: () async {
          final request = _parseUpdateRunItemPayload(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final detail = await dependencies.checklistRunService.updateRunItem(
            attribution: attribution,
            runId: runId,
            itemId: itemId,
            request: request,
          );
          return Response.json(body: detail.toJson());
        },
      );
    },
  );
}

Future<Response> handleChecklistRunEvents(
  RequestContext context,
  String runId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final itemIdParam =
          authenticatedContext.request.uri.queryParameters['itemId'];
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final response = await dependencies.checklistRunService.listRunEvents(
        principal: principal,
        runId: runId,
        itemId: itemIdParam,
      );
      return Response.json(body: response.toJson());
    },
  );
}

UpdateChecklistRunItemRequest _parseUpdateRunItemPayload(
  Map<String, Object?> json,
) {
  final rawState = json['state'];
  if (rawState is! String || rawState.trim().isEmpty) {
    throw ChecklistException.validation(
      'Field "state" must be one of pending, checked, measured, or '
      'not_applicable.',
    );
  }
  final parsedState = ChecklistRunItemState.tryFromWireValue(rawState);
  if (parsedState == null) {
    throw ChecklistException.validation(
      'Field "state" must be one of pending, checked, measured, or '
      'not_applicable.',
    );
  }

  final rawMeasurement = json['measurementValue'];
  double? measurementValue;
  if (rawMeasurement != null) {
    if (rawMeasurement is! num || !rawMeasurement.isFinite) {
      throw ChecklistException.validation(
        'Field "measurementValue" must be a finite number or null.',
      );
    }
    measurementValue = rawMeasurement.toDouble();
  }

  final rawReason = json['reason'];
  if (rawReason != null && rawReason is! String) {
    throw ChecklistException.validation(
      'Field "reason" must be a string or null.',
    );
  }

  final rawNote = json['note'];
  if (rawNote != null && rawNote is! String) {
    throw ChecklistException.validation(
      'Field "note" must be a string or null.',
    );
  }

  return UpdateChecklistRunItemRequest(
    state: parsedState,
    measurementValue: measurementValue,
    reason: rawReason as String?,
    note: rawNote as String?,
  );
}

Future<Response> handleChecklistRunItemPhotos(
  RequestContext context,
  String runId,
  String itemId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListItemPhotos(context, runId, itemId),
    HttpMethod.post => _handleAttachItemPhoto(context, runId, itemId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> _handleListItemPhotos(
  RequestContext context,
  String runId,
  String itemId,
) async {
  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final response = await dependencies.checklistRunService.listItemPhotos(
        principal: principal,
        runId: runId,
        itemId: itemId,
      );
      return Response.json(body: response.toJson());
    },
  );
}

Future<Response> _handleAttachItemPhoto(
  RequestContext context,
  String runId,
  String itemId,
) async {
  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawMediaId = body.json!['mediaObjectId'];
      if (rawMediaId is! String || rawMediaId.trim().isEmpty) {
        throw ChecklistException.validation(
          'Field "mediaObjectId" must be a non-empty string.',
        );
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final detail = await dependencies.checklistRunService.attachItemPhoto(
        attribution: attribution,
        runId: runId,
        itemId: itemId,
        request: AttachChecklistRunItemPhotoRequest(
          mediaObjectId: rawMediaId.trim(),
        ),
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: detail.toJson(),
      );
    },
  );
}

Future<Response> handleChecklistRunItemPhotoById(
  RequestContext context,
  String runId,
  String itemId,
  String photoId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.delete);
  if (rejected != null) return rejected;

  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final detail = await dependencies.checklistRunService.removeItemPhoto(
        attribution: attribution,
        runId: runId,
        itemId: itemId,
        photoId: photoId,
      );
      return Response.json(body: detail.toJson());
    },
  );
}
