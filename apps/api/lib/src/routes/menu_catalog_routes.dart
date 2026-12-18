import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/catering/menu_catalog_exceptions.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleMenuItemsCollection(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListMenuItems(context),
    HttpMethod.post => _handleCreateMenuItem(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleMenuItemById(
  RequestContext context,
  String menuItemId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleGetMenuItem(context, menuItemId),
    HttpMethod.put => _handleUpdateMenuItem(context, menuItemId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleDeactivateMenuItem(
  RequestContext context,
  String menuItemId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.menuCatalogService.deactivateMenuItem(
        actorStaffMemberId: principal.staffMember.id,
        menuItemId: menuItemId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleReactivateMenuItem(
  RequestContext context,
  String menuItemId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.menuCatalogService.reactivateMenuItem(
        actorStaffMemberId: principal.staffMember.id,
        menuItemId: menuItemId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> _handleListMenuItems(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, _) async {
      final rawIncludeInactive =
          authenticatedContext.request.uri.queryParameters['includeInactive'];
      final includeInactive = _parseOptionalBoolQuery(
        rawIncludeInactive,
        paramName: 'includeInactive',
      );
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final menuItems = await dependencies.menuCatalogService.listMenuItems(
        includeInactive: includeInactive,
      );
      return Response.json(
        body: MenuItemListResponse(menuItems: menuItems).toJson(),
      );
    },
  );
}

Future<Response> _handleGetMenuItem(
  RequestContext context,
  String menuItemId,
) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final menuItem = await dependencies.menuCatalogService.getMenuItem(
        menuItemId: menuItemId,
      );
      return Response.json(body: menuItem.toJson());
    },
  );
}

Future<Response> _handleCreateMenuItem(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final parsed = _parseMenuItemPayload(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.menuCatalogService.createMenuItem(
        actorStaffMemberId: principal.staffMember.id,
        request: CreateMenuItemRequest(
          name: parsed.name,
          skuOrInvoiceCode: parsed.skuOrInvoiceCode,
          category: parsed.category,
          defaultColdLeadMinutes: parsed.defaultColdLeadMinutes,
          defaultHotLeadMinutes: parsed.defaultHotLeadMinutes,
          packRules: parsed.packRules,
        ),
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: created.toJson(),
      );
    },
  );
}

Future<Response> _handleUpdateMenuItem(
  RequestContext context,
  String menuItemId,
) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final parsed = _parseMenuItemPayload(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.menuCatalogService.updateMenuItem(
        actorStaffMemberId: principal.staffMember.id,
        menuItemId: menuItemId,
        request: UpdateMenuItemRequest(
          name: parsed.name,
          skuOrInvoiceCode: parsed.skuOrInvoiceCode,
          category: parsed.category,
          defaultColdLeadMinutes: parsed.defaultColdLeadMinutes,
          defaultHotLeadMinutes: parsed.defaultHotLeadMinutes,
          packRules: parsed.packRules,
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
    _ => throw MenuCatalogException.validation(
        'Query parameter "$paramName" must be "true" or "false".',
      ),
  };
}

_ParsedMenuItemBody _parseMenuItemPayload(Map<String, Object?> json) {
  final rawName = json['name'];
  if (rawName is! String) {
    throw MenuCatalogException.validation('Field "name" must be a string.');
  }

  final rawSku = json['skuOrInvoiceCode'];
  if (rawSku != null && rawSku is! String) {
    throw MenuCatalogException.validation(
      'Field "skuOrInvoiceCode" must be a string or null.',
    );
  }

  final rawCategory = json['category'];
  if (rawCategory != null && rawCategory is! String) {
    throw MenuCatalogException.validation(
      'Field "category" must be a string or null.',
    );
  }

  final rawColdLead = json['defaultColdLeadMinutes'];
  if (rawColdLead != null && rawColdLead is! int) {
    throw MenuCatalogException.validation(
      'Field "defaultColdLeadMinutes" must be an integer or null.',
    );
  }

  final rawHotLead = json['defaultHotLeadMinutes'];
  if (rawHotLead != null && rawHotLead is! int) {
    throw MenuCatalogException.validation(
      'Field "defaultHotLeadMinutes" must be an integer or null.',
    );
  }

  final rawPackRules = json['packRules'];
  if (rawPackRules is! List) {
    throw MenuCatalogException.invalidPackRule(
      'Field "packRules" must be a list of Pack Rules.',
    );
  }

  final packRules = <PackRuleInput>[];
  for (var i = 0; i < rawPackRules.length; i++) {
    final rawRule = rawPackRules[i];
    if (rawRule is! Map) {
      throw MenuCatalogException.invalidPackRule(
        'Pack Rule #${i + 1} must be a JSON object.',
      );
    }
    packRules.add(
      _parsePackRule(
        Map<String, Object?>.from(rawRule),
        index: i + 1,
      ),
    );
  }

  return _ParsedMenuItemBody(
    name: rawName,
    skuOrInvoiceCode: rawSku as String?,
    category: rawCategory as String?,
    defaultColdLeadMinutes: rawColdLead as int?,
    defaultHotLeadMinutes: rawHotLead as int?,
    packRules: packRules,
  );
}

PackRuleInput _parsePackRule(
  Map<String, Object?> json, {
  required int index,
}) {
  final rawComponentName = json['componentName'];
  if (rawComponentName is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "componentName" must be a string.',
    );
  }

  final rawZone = json['zone'];
  if (rawZone is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "zone" must be a string.',
    );
  }
  final zone = PackZone.tryFromWireValue(rawZone);
  if (zone == null) {
    final allowed = PackZone.values.map((z) => '"${z.wireValue}"').join(', ');
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "zone" must be one of: $allowed.',
    );
  }

  final rawPrepHorizon = json['prepHorizon'];
  if (rawPrepHorizon is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "prepHorizon" must be a string.',
    );
  }
  final prepHorizon = PackPrepHorizon.tryFromWireValue(rawPrepHorizon);
  if (prepHorizon == null) {
    final allowed =
        PackPrepHorizon.values.map((h) => '"${h.wireValue}"').join(', ');
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "prepHorizon" must be one of: $allowed.',
    );
  }

  final rawQuantityMode = json['quantityMode'];
  if (rawQuantityMode is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "quantityMode" must be a string.',
    );
  }
  final quantityMode = PackQuantityMode.tryFromWireValue(rawQuantityMode);
  if (quantityMode == null) {
    final allowed =
        PackQuantityMode.values.map((m) => '"${m.wireValue}"').join(', ');
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "quantityMode" must be one of: $allowed.',
    );
  }

  final rawQuantity = json['quantity'];
  if (rawQuantity != null && rawQuantity is! num) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "quantity" must be a number or null.',
    );
  }

  final rawRatioDivisor = json['ratioDivisor'];
  if (rawRatioDivisor != null && rawRatioDivisor is! int) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "ratioDivisor" must be an integer or null.',
    );
  }

  final rawWeightPerUnit = json['weightPerUnit'];
  if (rawWeightPerUnit != null && rawWeightPerUnit is! num) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "weightPerUnit" must be a number or null.',
    );
  }

  final rawUnitLabel = json['unitLabel'];
  if (rawUnitLabel is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "unitLabel" must be a string.',
    );
  }

  final rawLabelTemplate = json['labelTemplate'];
  if (rawLabelTemplate != null && rawLabelTemplate is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "labelTemplate" must be a string or null.',
    );
  }

  final rawPackNotes = json['packNotes'];
  if (rawPackNotes != null && rawPackNotes is! String) {
    throw MenuCatalogException.invalidPackRule(
      'Pack Rule #$index field "packNotes" must be a string or null.',
    );
  }

  return PackRuleInput(
    componentName: rawComponentName,
    zone: zone,
    prepHorizon: prepHorizon,
    quantityMode: quantityMode,
    quantity: (rawQuantity as num?)?.toDouble(),
    ratioDivisor: rawRatioDivisor as int?,
    weightPerUnit: (rawWeightPerUnit as num?)?.toDouble(),
    unitLabel: rawUnitLabel,
    labelTemplate: rawLabelTemplate as String?,
    packNotes: rawPackNotes as String?,
  );
}

class _ParsedMenuItemBody {
  const _ParsedMenuItemBody({
    required this.name,
    required this.skuOrInvoiceCode,
    required this.category,
    required this.defaultColdLeadMinutes,
    required this.defaultHotLeadMinutes,
    required this.packRules,
  });

  final String name;
  final String? skuOrInvoiceCode;
  final String? category;
  final int? defaultColdLeadMinutes;
  final int? defaultHotLeadMinutes;
  final List<PackRuleInput> packRules;
}
