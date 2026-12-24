import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/operations/history_service.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

const Set<StaffRole> _historyManagerRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
};

/// Handles `GET /api/v1/history/checklists`.
Future<Response> handleChecklistHistory(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _historyManagerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final filter = _parseChecklistFilter(params);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final page =
          await dependencies.historyService.getChecklistHistory(filter);
      return Response.json(body: page.toJson((item) => item.toJson()));
    },
  );
}

/// Handles `GET /api/v1/history/checklists/export`.
Future<Response> handleChecklistHistoryExport(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _historyManagerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final filter = _parseChecklistFilter(params);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final export =
          await dependencies.historyService.exportChecklistHistoryCsv(filter);
      return _csvResponse(export);
    },
  );
}

/// Handles `GET /api/v1/history/trips`.
Future<Response> handleTripHistory(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _historyManagerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final filter = _parseTripFilter(params);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final page = await dependencies.historyService.getTripHistory(filter);
      return Response.json(body: page.toJson((item) => item.toJson()));
    },
  );
}

/// Handles `GET /api/v1/history/trips/export`.
Future<Response> handleTripHistoryExport(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _historyManagerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final filter = _parseTripFilter(params);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final export =
          await dependencies.historyService.exportTripHistoryCsv(filter);
      return _csvResponse(export);
    },
  );
}

/// Handles `GET /api/v1/history/fulfillment`.
Future<Response> handleFulfillmentHistory(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _historyManagerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final filter = _parseFulfillmentFilter(params);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final page =
          await dependencies.historyService.getFulfillmentHistory(filter);
      return Response.json(body: page.toJson((item) => item.toJson()));
    },
  );
}

/// Handles `GET /api/v1/history/fulfillment/export`.
Future<Response> handleFulfillmentHistoryExport(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _historyManagerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final filter = _parseFulfillmentFilter(params);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final export =
          await dependencies.historyService.exportFulfillmentHistoryCsv(filter);
      return _csvResponse(export);
    },
  );
}

Response _csvResponse(CsvExportResult export) {
  return Response.bytes(
    body: utf8.encode(export.csvContent),
    headers: <String, Object>{
      'content-type': export.contentType,
      'content-disposition': 'attachment; filename="${export.filename}"',
    },
  );
}

ChecklistHistoryFilter _parseChecklistFilter(Map<String, String> params) {
  ChecklistRunStatus? status;
  final rawStatus = params['status']?.trim();
  if (rawStatus != null && rawStatus.isNotEmpty) {
    status = ChecklistRunStatus.tryFromWireValue(rawStatus);
    if (status == null) {
      throw HistoryException.validation(
        'Invalid checklist status "$rawStatus".',
      );
    }
  }
  return ChecklistHistoryFilter(
    fromDate: params['from'],
    toDate: params['to'],
    templateId: params['templateId'],
    status: status,
    page: _parseIntParam(params['page'], 'page', defaultValue: 1),
    pageSize: _parseIntParam(
      params['pageSize'],
      'pageSize',
      defaultValue: defaultHistoryPageSize,
    ),
  );
}

TripHistoryFilter _parseTripFilter(Map<String, String> params) {
  TripPurpose? purpose;
  final rawPurpose = params['purpose']?.trim();
  if (rawPurpose != null && rawPurpose.isNotEmpty) {
    purpose = TripPurpose.tryFromWireValue(rawPurpose);
    if (purpose == null) {
      throw HistoryException.validation('Invalid Trip Purpose "$rawPurpose".');
    }
  }

  TripStage? stage;
  final rawStage = params['stage']?.trim();
  if (rawStage != null && rawStage.isNotEmpty) {
    stage = TripStage.tryFromWireValue(rawStage);
    if (stage == null) {
      throw HistoryException.validation('Invalid Trip stage "$rawStage".');
    }
  }

  return TripHistoryFilter(
    fromDate: params['from'],
    toDate: params['to'],
    vehicleId: params['vehicleId'],
    driverStaffId: params['driverStaffId'],
    purpose: purpose,
    stage: stage,
    page: _parseIntParam(params['page'], 'page', defaultValue: 1),
    pageSize: _parseIntParam(
      params['pageSize'],
      'pageSize',
      defaultValue: defaultHistoryPageSize,
    ),
  );
}

FulfillmentHistoryFilter _parseFulfillmentFilter(Map<String, String> params) {
  CateringOrderStatus? status;
  final rawStatus = params['status']?.trim();
  if (rawStatus != null && rawStatus.isNotEmpty) {
    status = CateringOrderStatus.tryFromWireValue(rawStatus);
    if (status == null) {
      throw HistoryException.validation(
        'Invalid Catering Order status "$rawStatus".',
      );
    }
  }

  final rawHasVariances = params['hasVariancesOnly']?.trim().toLowerCase();
  final hasVariancesOnly = rawHasVariances == 'true' || rawHasVariances == '1';

  return FulfillmentHistoryFilter(
    fromDate: params['from'],
    toDate: params['to'],
    search: params['search'],
    status: status,
    hasVariancesOnly: hasVariancesOnly,
    page: _parseIntParam(params['page'], 'page', defaultValue: 1),
    pageSize: _parseIntParam(
      params['pageSize'],
      'pageSize',
      defaultValue: defaultHistoryPageSize,
    ),
  );
}

int _parseIntParam(
  String? raw,
  String fieldName, {
  required int defaultValue,
}) {
  if (raw == null || raw.trim().isEmpty) return defaultValue;
  final parsed = int.tryParse(raw.trim());
  if (parsed == null) {
    throw HistoryException.validation(
      'Query parameter "$fieldName" must be an integer.',
    );
  }
  return parsed;
}
