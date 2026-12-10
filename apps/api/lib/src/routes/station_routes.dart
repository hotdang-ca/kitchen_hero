import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleAdminStations(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListStations(context),
    HttpMethod.post => _handleCreateStation(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> _handleListStations(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final stations = await dependencies.stationService.listStations();
      return Response.json(
        body: StationListResponse(stations: stations).toJson(),
      );
    },
  );
}

Future<Response> _handleCreateStation(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawName = body.json!['name'];
      final rawDefaultView = body.json!['defaultView'];
      final rawIdleTimeout = body.json!['idleTimeoutSeconds'];
      if (rawName is! String || rawDefaultView is! String) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Fields "name" and "defaultView" must be strings.',
        );
      }
      if (rawIdleTimeout != null && rawIdleTimeout is! int) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "idleTimeoutSeconds" must be an integer.',
        );
      }

      final parsedView = StationDefaultView.tryFromWireValue(rawDefaultView);
      if (parsedView == null) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "defaultView" must be "kitchen" or "packaging".',
        );
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.stationService.createStation(
        CreateStationRequest(
          name: rawName,
          defaultView: parsedView,
          idleTimeoutSeconds:
              (rawIdleTimeout as int?) ?? defaultStationIdleTimeoutSeconds,
        ),
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: created.toJson(),
      );
    },
  );
}

Future<Response> handleAdminStationById(
  RequestContext context,
  String stationId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.patch);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawName = body.json!['name'];
      final rawDefaultView = body.json!['defaultView'];
      final rawIdleTimeout = body.json!['idleTimeoutSeconds'];
      if (rawName is! String || rawDefaultView is! String) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Fields "name" and "defaultView" must be strings.',
        );
      }
      if (rawIdleTimeout is! int) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "idleTimeoutSeconds" must be an integer.',
        );
      }

      final parsedView = StationDefaultView.tryFromWireValue(rawDefaultView);
      if (parsedView == null) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "defaultView" must be "kitchen" or "packaging".',
        );
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.stationService.updateStation(
        stationId,
        UpdateStationRequest(
          name: rawName,
          defaultView: parsedView,
          idleTimeoutSeconds: rawIdleTimeout,
        ),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleGenerateStationPairingCode(
  RequestContext context,
  String stationId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final code =
          await dependencies.stationService.generatePairingCode(stationId);
      return Response.json(body: code.toJson());
    },
  );
}

Future<Response> handleRevokeStation(
  RequestContext context,
  String stationId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final revoked =
          await dependencies.stationService.revokeStation(stationId);
      return Response.json(body: revoked.toJson());
    },
  );
}

Future<Response> handlePairStation(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  final body = await readJsonObjectBody(context);
  if (body.error != null) return body.error!;

  final rawPairingCode = body.json!['pairingCode'];
  if (rawPairingCode is! String) {
    return apiErrorResponse(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: 'Field "pairingCode" must be a string.',
    );
  }

  final dependencies = context.read<ApiDependencies>();
  final session = await dependencies.stationService.pairStation(
    PairStationRequest(pairingCode: rawPairingCode),
  );
  return Response.json(body: session.toJson());
}

Future<Response> handleCurrentStation(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withStationPrincipal(context, (_, principal) async {
    final station = principal.station;
    if (station == null) {
      return apiErrorResponse(
        statusCode: HttpStatus.notFound,
        code: ApiErrorCodes.notFound,
        message: 'Station not found.',
      );
    }
    return Response.json(body: station.toJson());
  });
}

Future<Response> handleStationRoster(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withStationPrincipal(context, (authenticatedContext, _) async {
    final dependencies = authenticatedContext.read<ApiDependencies>();
    final staffMembers = await dependencies.stationService.listEligibleRoster();
    return Response.json(
      body: StationRosterResponse(staffMembers: staffMembers).toJson(),
    );
  });
}

Future<Response> handleVerifyStationPin(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withStationPrincipal(context, (authenticatedContext, principal) async {
    final body = await readJsonObjectBody(authenticatedContext);
    if (body.error != null) return body.error!;

    final rawStaffMemberId = body.json!['staffMemberId'];
    final rawPin = body.json!['pin'];
    if (rawStaffMemberId is! String || rawPin is! String) {
      return apiErrorResponse(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.validationError,
        message: 'Fields "staffMemberId" and "pin" must be strings.',
      );
    }

    final dependencies = authenticatedContext.read<ApiDependencies>();
    final actingSession = await dependencies.stationService.verifyPin(
      stationId: principal.stationId,
      request: VerifyStationPinRequest(
        staffMemberId: rawStaffMemberId,
        pin: rawPin,
      ),
    );
    return Response.json(body: actingSession.toJson());
  });
}
