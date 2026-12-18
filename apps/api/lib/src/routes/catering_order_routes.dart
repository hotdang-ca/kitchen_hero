import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/catering/catering_order_exceptions.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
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
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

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
