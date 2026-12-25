import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/catering/catering_order_exceptions.dart';
import 'package:kitchen_hero_api/src/catering/catering_order_service.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/http/idempotency_service.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleCateringOrdersCollection(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListCateringOrders(context),
    HttpMethod.post => _handleCreateCateringOrder(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleCateringOrderById(
  RequestContext context,
  String orderId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleGetCateringOrder(context, orderId),
    HttpMethod.put => _handleUpdateCateringOrder(context, orderId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> _handleGetCateringOrder(
  RequestContext context,
  String orderId,
) async {
  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final detail = await dependencies.cateringOrderService.getOrder(
        principal: principal,
        orderId: orderId,
      );
      return Response.json(body: detail.toJson());
    },
  );
}

Future<Response> _handleUpdateCateringOrder(
  RequestContext context,
  String orderId,
) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseUpdateOrderRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.cateringOrderService.updateOrder(
        actorStaffMemberId: principal.staffMember.id,
        orderId: orderId,
        request: request,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleCateringOrderPackItemsCollection(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseCreateAdHocPackItemRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.cateringOrderService.addAdHocPackItem(
        attribution: attribution,
        orderId: orderId,
        request: request,
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: updated.toJson(),
      );
    },
  );
}

Future<Response> handleCateringOrderPackItemById(
  RequestContext context,
  String orderId,
  String packItemId,
) async {
  return switch (context.request.method) {
    HttpMethod.patch => _handleResolvePackItem(context, orderId, packItemId),
    HttpMethod.delete =>
      _handleRemoveAdHocPackItem(context, orderId, packItemId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> _handleResolvePackItem(
  RequestContext context,
  String orderId,
  String packItemId,
) async {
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
          final request = _parseResolvePackItemRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final updated =
              await dependencies.cateringOrderService.resolvePackItem(
            attribution: attribution,
            orderId: orderId,
            packItemId: packItemId,
            request: request,
          );
          return Response.json(body: updated.toJson());
        },
      );
    },
  );
}

Future<Response> _handleRemoveAdHocPackItem(
  RequestContext context,
  String orderId,
  String packItemId,
) async {
  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated =
          await dependencies.cateringOrderService.removeAdHocPackItem(
        attribution: attribution,
        orderId: orderId,
        packItemId: packItemId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleCateringOrderVariancesCollection(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final variances =
          await dependencies.cateringOrderService.listOrderVariances(
        orderId: orderId,
      );
      return Response.json(
        body: <String, Object?>{
          'variances': variances.map((v) => v.toJson()).toList(growable: false),
        },
      );
    },
  );
}

Future<Response> handleCateringOrderVarianceById(
  RequestContext context,
  String orderId,
  String varianceId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.patch);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseUpdateVarianceRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated =
          await dependencies.cateringOrderService.updateOrderVariance(
        actorStaffMemberId: principal.staffMember.id,
        orderId: orderId,
        varianceId: varianceId,
        request: request,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleMarkCateringOrderPacked(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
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
          final request = _parseMarkOrderPackedRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final updated =
              await dependencies.cateringOrderService.markOrderPacked(
            attribution: attribution,
            orderId: orderId,
            request: request,
          );
          return Response.json(body: updated.toJson());
        },
      );
    },
  );
}

Future<Response> handleRecordClientPickup(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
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
          final request = _parseRecordClientPickupRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final updated =
              await dependencies.cateringOrderService.recordClientPickup(
            attribution: attribution,
            orderId: orderId,
            request: request,
          );
          return Response.json(body: updated.toJson());
        },
      );
    },
  );
}

Future<Response> handleAcknowledgeRemovedPackItem(
  RequestContext context,
  String orderId,
  String packItemId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withActingStaff(
    context,
    (authenticatedContext, attribution) async {
      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForAttribution(attribution),
        payload: null,
        action: () async {
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final updated = await dependencies.cateringOrderService
              .acknowledgeRemovedPackItem(
            attribution: attribution,
            orderId: orderId,
            packItemId: packItemId,
          );
          return Response.json(body: updated.toJson());
        },
      );
    },
  );
}

Future<Response> handleUpdateKitchenReadiness(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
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
          final request = _parseUpdateKitchenReadinessRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final updated =
              await dependencies.cateringOrderService.updateKitchenReadiness(
            attribution: attribution,
            orderId: orderId,
            request: request,
          );
          return Response.json(body: updated.toJson());
        },
      );
    },
  );
}

Future<Response> handlePublishCateringOrder(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final published = await dependencies.cateringOrderService.publishOrder(
        actorStaffMemberId: principal.staffMember.id,
        orderId: orderId,
      );
      return Response.json(body: published.toJson());
    },
  );
}

Future<Response> handleCancelCateringOrder(
  RequestContext context,
  String orderId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawReason = body.json!['reason'];
      if (rawReason is! String) {
        throw CateringOrderException.validation(
          'Field "reason" must be a string.',
        );
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final cancelled = await dependencies.cateringOrderService.cancelOrder(
        actorStaffMemberId: principal.staffMember.id,
        orderId: orderId,
        request: CancelCateringOrderRequest(reason: rawReason),
      );
      return Response.json(body: cancelled.toJson());
    },
  );
}

Future<Response> _handleListCateringOrders(RequestContext context) async {
  return withAuthenticatedPrincipal(
    context,
    (authenticatedContext, principal) async {
      final queryParams = authenticatedContext.request.uri.queryParameters;

      CateringOrderDateWindow? window;
      final rawWindow = queryParams['window'];
      if (rawWindow != null && rawWindow.trim().isNotEmpty) {
        window = CateringOrderDateWindow.tryFromWireValue(rawWindow);
        if (window == null) {
          final allowed = CateringOrderDateWindow.values
              .map((w) => '"${w.wireValue}"')
              .join(', ');
          throw CateringOrderException.validation(
            'Query parameter "window" must be one of: $allowed.',
          );
        }
      }

      CateringOrderStatus? status;
      final rawStatus = queryParams['status'];
      if (rawStatus != null && rawStatus.trim().isNotEmpty) {
        status = CateringOrderStatus.tryFromWireValue(rawStatus);
        if (status == null) {
          final allowed = CateringOrderStatus.values
              .map((s) => '"${s.wireValue}"')
              .join(', ');
          throw CateringOrderException.validation(
            'Query parameter "status" must be one of: $allowed.',
          );
        }
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final response = await dependencies.cateringOrderService.listOrders(
        principal: principal,
        window: window,
        date: queryParams['date'],
        status: status,
      );
      return Response.json(body: response.toJson());
    },
  );
}

Future<Response> _handleCreateCateringOrder(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseCreateOrderRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.cateringOrderService.createOrder(
        actorStaffMemberId: principal.staffMember.id,
        request: request,
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: created.toJson(),
      );
    },
  );
}

CreateCateringOrderRequest _parseCreateOrderRequest(Map<String, Object?> json) {
  final rawClientName = json['clientName'];
  if (rawClientName is! String) {
    throw CateringOrderException.validation(
      'Field "clientName" must be a string.',
    );
  }

  final rawContactName = json['clientContactName'];
  if (rawContactName != null && rawContactName is! String) {
    throw CateringOrderException.validation(
      'Field "clientContactName" must be a string or null.',
    );
  }

  final rawPhone = json['clientPhone'];
  if (rawPhone != null && rawPhone is! String) {
    throw CateringOrderException.validation(
      'Field "clientPhone" must be a string or null.',
    );
  }

  final rawFulfillment = json['fulfillmentType'];
  if (rawFulfillment is! String) {
    throw CateringOrderException.validation(
      'Field "fulfillmentType" must be a string.',
    );
  }
  final fulfillmentType = FulfillmentType.tryFromWireValue(rawFulfillment);
  if (fulfillmentType == null) {
    final allowed =
        FulfillmentType.values.map((t) => '"${t.wireValue}"').join(', ');
    throw CateringOrderException.validation(
      'Field "fulfillmentType" must be one of: $allowed.',
    );
  }

  final rawDeliveryAddress = json['deliveryAddress'];
  if (rawDeliveryAddress != null && rawDeliveryAddress is! String) {
    throw CateringOrderException.validation(
      'Field "deliveryAddress" must be a string or null.',
    );
  }

  final handoffAtUtc = _parseRequiredIsoTimestamp(
    json['handoffAtUtc'],
    fieldName: 'handoffAtUtc',
  );
  final coldReadyTargetAtUtc = _parseOptionalIsoTimestamp(
    json['coldReadyTargetAtUtc'],
    fieldName: 'coldReadyTargetAtUtc',
  );
  final hotReadyTargetAtUtc = _parseOptionalIsoTimestamp(
    json['hotReadyTargetAtUtc'],
    fieldName: 'hotReadyTargetAtUtc',
  );

  final rawInvoiceRef = json['externalInvoiceRef'];
  if (rawInvoiceRef != null && rawInvoiceRef is! String) {
    throw CateringOrderException.validation(
      'Field "externalInvoiceRef" must be a string or null.',
    );
  }

  final rawInvoicePdfId = json['invoicePdfMediaId'];
  if (rawInvoicePdfId != null && rawInvoicePdfId is! String) {
    throw CateringOrderException.validation(
      'Field "invoicePdfMediaId" must be a string or null.',
    );
  }

  final dietaryTags = _parseOptionalStringList(
    json['dietaryTags'],
    fieldName: 'dietaryTags',
  );

  final rawSpecialInstructions = json['specialInstructions'];
  if (rawSpecialInstructions != null && rawSpecialInstructions is! String) {
    throw CateringOrderException.validation(
      'Field "specialInstructions" must be a string or null.',
    );
  }

  var initialStatus = CateringOrderStatus.scheduled;
  final rawStatus = json['status'];
  if (rawStatus != null) {
    if (rawStatus is! String) {
      throw CateringOrderException.validation(
        'Field "status" must be a string.',
      );
    }
    final parsedStatus = CateringOrderStatus.tryFromWireValue(rawStatus);
    if (parsedStatus == null) {
      throw CateringOrderException.validation(
        'Field "status" must be "draft" or "scheduled".',
      );
    }
    initialStatus = parsedStatus;
  }

  final rawLines = json['lines'];
  if (rawLines is! List) {
    throw CateringOrderException.validation(
      'Field "lines" must be a list of order lines.',
    );
  }

  final lines = <CateringOrderLineInput>[];
  for (var i = 0; i < rawLines.length; i++) {
    final rawLine = rawLines[i];
    if (rawLine is! Map) {
      throw CateringOrderException.validation(
        'Order line #${i + 1} must be a JSON object.',
      );
    }
    lines.add(
      _parseOrderLine(Map<String, Object?>.from(rawLine), index: i + 1),
    );
  }

  return CreateCateringOrderRequest(
    clientName: rawClientName,
    clientContactName: rawContactName as String?,
    clientPhone: rawPhone as String?,
    fulfillmentType: fulfillmentType,
    deliveryAddress: rawDeliveryAddress as String?,
    handoffAtUtc: handoffAtUtc,
    coldReadyTargetAtUtc: coldReadyTargetAtUtc,
    hotReadyTargetAtUtc: hotReadyTargetAtUtc,
    externalInvoiceRef: rawInvoiceRef as String?,
    invoicePdfMediaId: rawInvoicePdfId as String?,
    dietaryTags: dietaryTags,
    specialInstructions: rawSpecialInstructions as String?,
    status: initialStatus,
    lines: lines,
  );
}

UpdateCateringOrderRequest _parseUpdateOrderRequest(Map<String, Object?> json) {
  final base = _parseCreateOrderRequest(json);
  final rawConfirm =
      json['confirmReopenPacked'] ?? json['confirm_reopen_packed'];
  if (rawConfirm != null && rawConfirm is! bool) {
    throw CateringOrderException.validation(
      'Field "confirmReopenPacked" must be a boolean.',
    );
  }
  return UpdateCateringOrderRequest(
    clientName: base.clientName,
    clientContactName: base.clientContactName,
    clientPhone: base.clientPhone,
    fulfillmentType: base.fulfillmentType,
    deliveryAddress: base.deliveryAddress,
    handoffAtUtc: base.handoffAtUtc,
    coldReadyTargetAtUtc: base.coldReadyTargetAtUtc,
    hotReadyTargetAtUtc: base.hotReadyTargetAtUtc,
    externalInvoiceRef: base.externalInvoiceRef,
    invoicePdfMediaId: base.invoicePdfMediaId,
    dietaryTags: base.dietaryTags,
    specialInstructions: base.specialInstructions,
    confirmReopenPacked: (rawConfirm as bool?) ?? false,
    lines: base.lines,
  );
}

CreateAdHocPackItemRequest _parseCreateAdHocPackItemRequest(
  Map<String, Object?> json,
) {
  final rawComponentName = json['componentName'];
  if (rawComponentName is! String) {
    throw CateringOrderException.validation(
      'Field "componentName" must be a string.',
    );
  }

  final rawQuantity = json['quantity'];
  if (rawQuantity is! num) {
    throw CateringOrderException.validation(
      'Field "quantity" must be a number.',
    );
  }

  final rawUnitLabel = json['unitLabel'];
  if (rawUnitLabel is! String) {
    throw CateringOrderException.validation(
      'Field "unitLabel" must be a string.',
    );
  }

  final rawZone = json['zone'];
  if (rawZone is! String) {
    throw CateringOrderException.validation('Field "zone" must be a string.');
  }
  final zone = PackZone.tryFromWireValue(rawZone);
  if (zone == null) {
    final allowed = PackZone.values.map((z) => '"${z.wireValue}"').join(', ');
    throw CateringOrderException.validation(
      'Field "zone" must be one of: $allowed.',
    );
  }

  final rawHorizon = json['prepHorizon'];
  if (rawHorizon is! String) {
    throw CateringOrderException.validation(
      'Field "prepHorizon" must be a string.',
    );
  }
  final prepHorizon = PackPrepHorizon.tryFromWireValue(rawHorizon);
  if (prepHorizon == null) {
    final allowed =
        PackPrepHorizon.values.map((h) => '"${h.wireValue}"').join(', ');
    throw CateringOrderException.validation(
      'Field "prepHorizon" must be one of: $allowed.',
    );
  }

  final dietaryTags = _parseOptionalStringList(
    json['dietaryTags'],
    fieldName: 'dietaryTags',
  );

  final rawLabelTemplate = json['labelTemplate'];
  if (rawLabelTemplate != null && rawLabelTemplate is! String) {
    throw CateringOrderException.validation(
      'Field "labelTemplate" must be a string or null.',
    );
  }

  final rawPackNotes = json['packNotes'];
  if (rawPackNotes != null && rawPackNotes is! String) {
    throw CateringOrderException.validation(
      'Field "packNotes" must be a string or null.',
    );
  }

  return CreateAdHocPackItemRequest(
    componentName: rawComponentName,
    quantity: rawQuantity.toDouble(),
    unitLabel: rawUnitLabel,
    zone: zone,
    prepHorizon: prepHorizon,
    dietaryTags: dietaryTags,
    labelTemplate: rawLabelTemplate as String?,
    packNotes: rawPackNotes as String?,
  );
}

UpdateKitchenReadinessRequest _parseUpdateKitchenReadinessRequest(
  Map<String, Object?> json,
) {
  final rawZone = json['zone'];
  if (rawZone is! String) {
    throw CateringOrderException.validation('Field "zone" must be a string.');
  }
  final zone = KitchenReadinessZone.tryFromWireValue(rawZone);
  if (zone == null) {
    final allowed =
        KitchenReadinessZone.values.map((z) => '"${z.wireValue}"').join(', ');
    throw CateringOrderException.validation(
      'Field "zone" must be one of: $allowed.',
    );
  }

  final rawAction = json['action'];
  if (rawAction is! String) {
    throw CateringOrderException.validation(
      'Field "action" must be a string.',
    );
  }
  final action = KitchenReadinessAction.tryFromWireValue(rawAction);
  if (action == null) {
    final allowed =
        KitchenReadinessAction.values.map((a) => '"${a.wireValue}"').join(', ');
    throw CateringOrderException.validation(
      'Field "action" must be one of: $allowed.',
    );
  }

  final etaAtUtc = _parseOptionalIsoTimestamp(
    json['etaAtUtc'],
    fieldName: 'etaAtUtc',
  );

  final rawDelayReason = json['delayReason'];
  if (rawDelayReason != null && rawDelayReason is! String) {
    throw CateringOrderException.validation(
      'Field "delayReason" must be a string or null.',
    );
  }

  return UpdateKitchenReadinessRequest(
    zone: zone,
    action: action,
    etaAtUtc: etaAtUtc,
    delayReason: rawDelayReason as String?,
  );
}

ResolvePackItemRequest _parseResolvePackItemRequest(Map<String, Object?> json) {
  final rawStatus = json['status'];
  if (rawStatus is! String) {
    throw CateringOrderException.validation('Field "status" must be a string.');
  }
  final status = PackItemStatus.tryFromWireValue(rawStatus);
  if (status == null) {
    throw CateringOrderException.validation(
      'Field "status" must be one of: "packed", "shorted", "substituted", '
      '"waived".',
    );
  }

  final rawReason = json['reason'];
  if (rawReason != null && rawReason is! String) {
    throw CateringOrderException.validation(
      'Field "reason" must be a string or null.',
    );
  }

  final rawSubNote = json['substitutionNote'];
  if (rawSubNote != null && rawSubNote is! String) {
    throw CateringOrderException.validation(
      'Field "substitutionNote" must be a string or null.',
    );
  }

  return ResolvePackItemRequest(
    status: status,
    reason: rawReason as String?,
    substitutionNote: rawSubNote as String?,
  );
}

UpdateVarianceRequest _parseUpdateVarianceRequest(Map<String, Object?> json) {
  final rawStatus = json['status'];
  if (rawStatus is! String) {
    throw CateringOrderException.validation('Field "status" must be a string.');
  }
  final status = VarianceStatus.tryFromWireValue(rawStatus);
  if (status == null) {
    throw CateringOrderException.validation(
      'Field "status" must be "acknowledged" or "resolved".',
    );
  }

  final rawNote = json['resolutionNote'];
  if (rawNote != null && rawNote is! String) {
    throw CateringOrderException.validation(
      'Field "resolutionNote" must be a string or null.',
    );
  }

  return UpdateVarianceRequest(
    status: status,
    resolutionNote: rawNote as String?,
  );
}

MarkOrderPackedRequest _parseMarkOrderPackedRequest(Map<String, Object?> json) {
  final rawCount = json['containerCount'];
  if (rawCount is! int) {
    throw CateringOrderException.validation(
      'Field "containerCount" must be an integer.',
      code: ApiErrorCodes.invalidContainerCount,
    );
  }

  int? parseOptionalInt(String field) {
    final raw = json[field];
    if (raw == null) return null;
    if (raw is! int) {
      throw CateringOrderException.validation(
        'Field "$field" must be an integer or null.',
        code: ApiErrorCodes.invalidContainerCount,
      );
    }
    return raw;
  }

  return MarkOrderPackedRequest(
    containerCount: rawCount,
    hotContainers: parseOptionalInt('hotContainers'),
    coldContainers: parseOptionalInt('coldContainers'),
    dryContainers: parseOptionalInt('dryContainers'),
  );
}

RecordClientPickupRequest _parseRecordClientPickupRequest(
  Map<String, Object?> json,
) {
  final rawRecipient = json['recipientName'];
  if (rawRecipient != null && rawRecipient is! String) {
    throw CateringOrderException.validation(
      'Field "recipientName" must be a string or null.',
    );
  }
  final rawNote = json['note'];
  if (rawNote != null && rawNote is! String) {
    throw CateringOrderException.validation(
      'Field "note" must be a string or null.',
    );
  }
  return RecordClientPickupRequest(
    recipientName: rawRecipient as String?,
    note: rawNote as String?,
  );
}

CateringOrderLineInput _parseOrderLine(
  Map<String, Object?> json, {
  required int index,
}) {
  final rawMenuItemId = json['menuItemId'];
  if (rawMenuItemId is! String) {
    throw CateringOrderException.validation(
      'Order line #$index field "menuItemId" must be a string.',
    );
  }

  final rawQuantity = json['quantity'];
  if (rawQuantity is! int) {
    throw CateringOrderException.validation(
      'Order line #$index field "quantity" must be an integer.',
    );
  }

  final dietaryTags = _parseOptionalStringList(
    json['dietaryTags'],
    fieldName: 'lines[$index].dietaryTags',
  );

  final rawInstructions = json['specialInstructions'];
  if (rawInstructions != null && rawInstructions is! String) {
    throw CateringOrderException.validation(
      'Order line #$index field "specialInstructions" must be a string or '
      'null.',
    );
  }

  return CateringOrderLineInput(
    menuItemId: rawMenuItemId,
    quantity: rawQuantity,
    dietaryTags: dietaryTags,
    specialInstructions: rawInstructions as String?,
  );
}

DateTime _parseRequiredIsoTimestamp(
  Object? raw, {
  required String fieldName,
}) {
  if (raw is! String) {
    throw CateringOrderException.validation(
      'Field "$fieldName" must be an ISO-8601 timestamp string.',
    );
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    throw CateringOrderException.validation(
      'Field "$fieldName" must be a valid ISO-8601 timestamp.',
    );
  }
  return parsed.toUtc();
}

DateTime? _parseOptionalIsoTimestamp(
  Object? raw, {
  required String fieldName,
}) {
  if (raw == null) return null;
  return _parseRequiredIsoTimestamp(raw, fieldName: fieldName);
}

List<String> _parseOptionalStringList(
  Object? raw, {
  required String fieldName,
}) {
  if (raw == null) return const <String>[];
  if (raw is! List) {
    throw CateringOrderException.validation(
      'Field "$fieldName" must be a list of strings.',
    );
  }
  final result = <String>[];
  for (final item in raw) {
    if (item is! String) {
      throw CateringOrderException.validation(
        'Every entry in "$fieldName" must be a string.',
      );
    }
    result.add(item);
  }
  return result;
}
