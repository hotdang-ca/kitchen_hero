import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/fleet/fleet_exceptions.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

const Set<StaffRole> _fleetViewerRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
  StaffRole.driver,
};

const Set<StaffRole> _conditionReportResolverRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
};

Future<Response> handleVehiclesCollection(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListVehicles(context),
    HttpMethod.post => _handleCreateVehicle(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleVehicleById(
  RequestContext context,
  String vehicleId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleGetVehicle(context, vehicleId),
    HttpMethod.put => _handleUpdateVehicle(context, vehicleId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleDeactivateVehicle(
  RequestContext context,
  String vehicleId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.vehicleService.deactivateVehicle(
        actorStaffMemberId: principal.staffMember.id,
        vehicleId: vehicleId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleReactivateVehicle(
  RequestContext context,
  String vehicleId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.vehicleService.reactivateVehicle(
        actorStaffMemberId: principal.staffMember.id,
        vehicleId: vehicleId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleConditionReportsCollection(
  RequestContext context,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListConditionReports(context),
    HttpMethod.post => _handleCreateConditionReport(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleConditionReportById(
  RequestContext context,
  String reportId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleGetConditionReport(context, reportId),
    HttpMethod.patch => _handleUpdateConditionReport(context, reportId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> _handleListVehicles(RequestContext context) async {
  return withIndividualRole(
    context,
    _fleetViewerRoles,
    (authenticatedContext, _) async {
      final rawIncludeInactive =
          authenticatedContext.request.uri.queryParameters['includeInactive'];
      final includeInactive = _parseOptionalBoolQuery(
        rawIncludeInactive,
        paramName: 'includeInactive',
      );
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final vehicles = await dependencies.vehicleService.listVehicles(
        includeInactive: includeInactive,
      );
      return Response.json(
        body: VehicleListResponse(vehicles: vehicles).toJson(),
      );
    },
  );
}

Future<Response> _handleGetVehicle(
  RequestContext context,
  String vehicleId,
) async {
  return withIndividualRole(
    context,
    _fleetViewerRoles,
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final vehicle = await dependencies.vehicleService.getVehicle(
        vehicleId: vehicleId,
      );
      return Response.json(body: vehicle.toJson());
    },
  );
}

Future<Response> _handleCreateVehicle(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseCreateVehicleRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.vehicleService.createVehicle(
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

Future<Response> _handleUpdateVehicle(
  RequestContext context,
  String vehicleId,
) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseUpdateVehicleRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.vehicleService.updateVehicle(
        actorStaffMemberId: principal.staffMember.id,
        vehicleId: vehicleId,
        request: request,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> _handleListConditionReports(RequestContext context) async {
  return withIndividualRole(
    context,
    _fleetViewerRoles,
    (authenticatedContext, _) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final rawAssetType = params['assetType'];
      final assetType = rawAssetType == null || rawAssetType.trim().isEmpty
          ? null
          : ConditionReportAssetType.tryFromWireValue(rawAssetType);
      if (rawAssetType != null &&
          rawAssetType.trim().isNotEmpty &&
          assetType == null) {
        throw FleetException.validation(
          'Query parameter "assetType" must be a valid asset type.',
        );
      }

      final rawStatus = params['status'];
      final status = rawStatus == null || rawStatus.trim().isEmpty
          ? null
          : ConditionReportStatus.tryFromWireValue(rawStatus);
      if (rawStatus != null && rawStatus.trim().isNotEmpty && status == null) {
        throw FleetException.validation(
          'Query parameter "status" must be "open", "acknowledged", or '
          '"resolved".',
        );
      }

      final rawSeverity = params['severity'];
      final severity = rawSeverity == null || rawSeverity.trim().isEmpty
          ? null
          : ConditionReportSeverity.tryFromWireValue(rawSeverity);
      if (rawSeverity != null &&
          rawSeverity.trim().isNotEmpty &&
          severity == null) {
        throw FleetException.validation(
          'Query parameter "severity" must be "minor", "needs_attention", or '
          '"unsafe_do_not_use".',
        );
      }

      final rawAssetId = params['assetId']?.trim();
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final reports =
          await dependencies.conditionReportService.listConditionReports(
        assetType: assetType,
        assetId: (rawAssetId == null || rawAssetId.isEmpty) ? null : rawAssetId,
        status: status,
        severity: severity,
      );
      return Response.json(
        body: ConditionReportListResponse(conditionReports: reports).toJson(),
      );
    },
  );
}

Future<Response> _handleGetConditionReport(
  RequestContext context,
  String reportId,
) async {
  return withIndividualRole(
    context,
    _fleetViewerRoles,
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final report =
          await dependencies.conditionReportService.getConditionReport(
        reportId: reportId,
      );
      return Response.json(body: report.toJson());
    },
  );
}

Future<Response> _handleCreateConditionReport(RequestContext context) async {
  return withIndividualRole(
    context,
    _fleetViewerRoles,
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseCreateConditionReportRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.conditionReportService
          .createStandaloneConditionReport(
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

Future<Response> _handleUpdateConditionReport(
  RequestContext context,
  String reportId,
) async {
  return withIndividualRole(
    context,
    _conditionReportResolverRoles,
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseUpdateConditionReportRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated =
          await dependencies.conditionReportService.updateConditionReport(
        actorStaffMemberId: principal.staffMember.id,
        reportId: reportId,
        request: request,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

CreateVehicleRequest _parseCreateVehicleRequest(Map<String, Object?> json) {
  final rawName = json['name'];
  if (rawName is! String || rawName.trim().isEmpty) {
    throw FleetException.validation('Field "name" must be a non-empty string.');
  }
  final rawLicensePlate = json['licensePlate'];
  if (rawLicensePlate is! String || rawLicensePlate.trim().isEmpty) {
    throw FleetException.validation(
      'Field "licensePlate" must be a non-empty string.',
    );
  }
  final rawOdometer = json['currentOdometer'];
  if (rawOdometer is! int) {
    throw FleetException.validation(
      'Field "currentOdometer" must be a non-negative integer.',
    );
  }
  return CreateVehicleRequest(
    name: rawName,
    licensePlate: rawLicensePlate,
    currentOdometer: rawOdometer,
  );
}

UpdateVehicleRequest _parseUpdateVehicleRequest(Map<String, Object?> json) {
  final rawName = json['name'];
  if (rawName is! String || rawName.trim().isEmpty) {
    throw FleetException.validation('Field "name" must be a non-empty string.');
  }
  final rawLicensePlate = json['licensePlate'];
  if (rawLicensePlate is! String || rawLicensePlate.trim().isEmpty) {
    throw FleetException.validation(
      'Field "licensePlate" must be a non-empty string.',
    );
  }
  final rawOdometer = json['currentOdometer'];
  int? odometer;
  if (rawOdometer != null) {
    if (rawOdometer is! int) {
      throw FleetException.validation(
        'Field "currentOdometer" must be a non-negative integer.',
      );
    }
    odometer = rawOdometer;
  }
  final rawStatus = json['status'];
  VehicleStatus? status;
  if (rawStatus != null) {
    if (rawStatus is! String) {
      throw FleetException.validation('Field "status" must be a string.');
    }
    status = VehicleStatus.tryFromWireValue(rawStatus);
    if (status == null) {
      throw FleetException.validation(
        'Field "status" must be "parked", "in_transit", or "out_of_service".',
      );
    }
  }
  return UpdateVehicleRequest(
    name: rawName,
    licensePlate: rawLicensePlate,
    currentOdometer: odometer,
    status: status,
  );
}

CreateConditionReportRequest _parseCreateConditionReportRequest(
  Map<String, Object?> json,
) {
  final rawAssetType = json['assetType'];
  var assetType = ConditionReportAssetType.vehicle;
  if (rawAssetType != null) {
    if (rawAssetType is! String) {
      throw FleetException.validation('Field "assetType" must be a string.');
    }
    final parsed = ConditionReportAssetType.tryFromWireValue(rawAssetType);
    if (parsed == null) {
      throw FleetException.validation(
        'Field "assetType" must be "vehicle".',
      );
    }
    assetType = parsed;
  }

  final rawAssetId = json['assetId'];
  if (rawAssetId is! String || rawAssetId.trim().isEmpty) {
    throw FleetException.validation(
      'Field "assetId" must be a non-empty string.',
    );
  }

  final rawSeverity = json['severity'];
  if (rawSeverity is! String) {
    throw FleetException.validation('Field "severity" must be a string.');
  }
  final severity = ConditionReportSeverity.tryFromWireValue(rawSeverity);
  if (severity == null) {
    throw FleetException.validation(
      'Field "severity" must be "minor", "needs_attention", or '
      '"unsafe_do_not_use".',
    );
  }

  final rawDescription = json['description'];
  if (rawDescription is! String || rawDescription.trim().isEmpty) {
    throw FleetException.validation(
      'Field "description" must be a non-empty string.',
    );
  }

  final rawPhotoMediaId = json['photoMediaId'];
  String? photoMediaId;
  if (rawPhotoMediaId != null) {
    if (rawPhotoMediaId is! String) {
      throw FleetException.validation(
        'Field "photoMediaId" must be a string.',
      );
    }
    photoMediaId = rawPhotoMediaId;
  }

  return CreateConditionReportRequest(
    assetType: assetType,
    assetId: rawAssetId,
    severity: severity,
    description: rawDescription,
    photoMediaId: photoMediaId,
  );
}

UpdateConditionReportRequest _parseUpdateConditionReportRequest(
  Map<String, Object?> json,
) {
  final rawStatus = json['status'];
  if (rawStatus is! String) {
    throw FleetException.validation('Field "status" must be a string.');
  }
  final status = ConditionReportStatus.tryFromWireValue(rawStatus);
  if (status == null) {
    throw FleetException.validation(
      'Field "status" must be "acknowledged" or "resolved".',
    );
  }

  final rawResolutionNote = json['resolutionNote'];
  String? resolutionNote;
  if (rawResolutionNote != null) {
    if (rawResolutionNote is! String) {
      throw FleetException.validation(
        'Field "resolutionNote" must be a string.',
      );
    }
    resolutionNote = rawResolutionNote;
  }

  final rawReturnToParked = json['returnVehicleToParked'];
  var returnVehicleToParked = false;
  if (rawReturnToParked != null) {
    if (rawReturnToParked is! bool) {
      throw FleetException.validation(
        'Field "returnVehicleToParked" must be a boolean.',
      );
    }
    returnVehicleToParked = rawReturnToParked;
  }

  return UpdateConditionReportRequest(
    status: status,
    resolutionNote: resolutionNote,
    returnVehicleToParked: returnVehicleToParked,
  );
}

bool _parseOptionalBoolQuery(String? raw, {required String paramName}) {
  if (raw == null || raw.trim().isEmpty) return false;
  final normalized = raw.trim().toLowerCase();
  if (normalized == 'true') return true;
  if (normalized == 'false') return false;
  throw FleetException.validation(
    'Query parameter "$paramName" must be "true" or "false".',
  );
}
