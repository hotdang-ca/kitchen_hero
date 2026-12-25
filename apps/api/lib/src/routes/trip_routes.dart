import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/http/idempotency_service.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_api/src/trips/trip_exceptions.dart';
import 'package:kitchen_hero_api/src/trips/trip_service.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

const Set<StaffRole> _tripViewerRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
  StaffRole.driver,
};

const Set<StaffRole> _tripManagerRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
};

Future<Response> handleTripsCollection(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListTrips(context),
    HttpMethod.post => _handleCreateAssignedTrip(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleTripById(
  RequestContext context,
  String tripId,
) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleGetTrip(context, tripId),
    HttpMethod.put => _handleUpdateAssignedTrip(context, tripId),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> handleCancelTrip(
  RequestContext context,
  String tripId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _tripManagerRoles,
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final cancelled = await dependencies.tripService.cancelAssignedTrip(
        tripId: tripId,
      );
      return Response.json(body: cancelled.toJson());
    },
  );
}

Future<Response> handleReadyDeliveryOrders(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _tripViewerRoles,
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final orders = await dependencies.tripService.listReadyDeliveryOrders();
      return Response.json(
        body: ReadyDeliveryOrdersResponse(orders: orders).toJson(),
      );
    },
  );
}

Future<Response> handleAdjustAssignedTripStops(
  RequestContext context,
  String tripId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.put);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.driver},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final stops = _parseTripStopInputs(body.json!['stops']);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.tripService.adjustAssignedTripStops(
        driverStaffMemberId: principal.staffMember.id,
        tripId: tripId,
        request: AdjustAssignedTripStopsRequest(stops: stops),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleStartDeliveryTrip(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.driver},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForIndividual(principal),
        payload: body.json,
        action: () async {
          final request = _parseStartDeliveryTripRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final started = await dependencies.tripService.startDeliveryTrip(
            driverStaffMemberId: principal.staffMember.id,
            request: request,
          );
          return Response.json(
            statusCode: HttpStatus.created,
            body: started.toJson(),
          );
        },
      );
    },
  );
}

Future<Response> handleStartAssignedTrip(
  RequestContext context,
  String tripId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.driver},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForIndividual(principal),
        payload: body.json,
        action: () async {
          final request = _parseStartAssignedTripRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final started = await dependencies.tripService.startAssignedTrip(
            driverStaffMemberId: principal.staffMember.id,
            tripId: tripId,
            request: request,
          );
          return Response.json(body: started.toJson());
        },
      );
    },
  );
}

Future<Response> handleUpdateTripStop(
  RequestContext context,
  String tripId,
  String stopId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.patch);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.driver},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForIndividual(principal),
        payload: body.json,
        action: () async {
          final request = _parseUpdateTripStopRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final updated = await dependencies.tripService.updateTripStop(
            driverStaffMemberId: principal.staffMember.id,
            tripId: tripId,
            stopId: stopId,
            request: request,
          );
          return Response.json(body: updated.toJson());
        },
      );
    },
  );
}

Future<Response> handleStartNonDeliveryTrip(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.driver},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForIndividual(principal),
        payload: body.json,
        action: () async {
          final request = _parseStartNonDeliveryTripRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final started = await dependencies.tripService.startNonDeliveryTrip(
            driverStaffMemberId: principal.staffMember.id,
            request: request,
          );
          return Response.json(
            statusCode: HttpStatus.created,
            body: started.toJson(),
          );
        },
      );
    },
  );
}

Future<Response> handleParkTrip(
  RequestContext context,
  String tripId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.driver},
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      return withIdempotency(
        authenticatedContext,
        principalScope: IdempotencyService.scopeForIndividual(principal),
        payload: body.json,
        action: () async {
          final request = _parseParkTripRequest(body.json!);
          final dependencies = authenticatedContext.read<ApiDependencies>();
          final parked = await dependencies.tripService.parkTrip(
            driverStaffMemberId: principal.staffMember.id,
            tripId: tripId,
            request: request,
          );
          return Response.json(body: parked.toJson());
        },
      );
    },
  );
}

Future<Response> handleForceCloseTrip(
  RequestContext context,
  String tripId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _tripManagerRoles,
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseForceCloseTripRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final closed = await dependencies.tripService.forceCloseTrip(
        actorStaffMemberId: principal.staffMember.id,
        tripId: tripId,
        request: request,
      );
      return Response.json(body: closed.toJson());
    },
  );
}

Future<Response> _handleListTrips(RequestContext context) async {
  return withIndividualRole(
    context,
    _tripViewerRoles,
    (authenticatedContext, principal) async {
      final params = authenticatedContext.request.uri.queryParameters;
      final rawStage = params['stage'];
      final stage = rawStage == null || rawStage.trim().isEmpty
          ? null
          : TripStage.tryFromWireValue(rawStage);
      if (rawStage != null && rawStage.trim().isNotEmpty && stage == null) {
        throw TripException.validation(
          'Query parameter "stage" is not a valid TripStage.',
        );
      }

      final isManagerOrAdmin =
          principal.staffMember.hasAnyRole(_tripManagerRoles);
      final rawDriverStaffId = params['driverStaffId']?.trim();
      final effectiveDriverStaffId = isManagerOrAdmin
          ? (rawDriverStaffId == null || rawDriverStaffId.isEmpty
              ? null
              : rawDriverStaffId)
          : principal.staffMember.id;

      final rawVehicleId = params['vehicleId']?.trim();
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final trips = await dependencies.tripService.listTrips(
        stage: stage,
        driverStaffId: effectiveDriverStaffId,
        vehicleId: (rawVehicleId == null || rawVehicleId.isEmpty)
            ? null
            : rawVehicleId,
      );
      return Response.json(
        body: TripListResponse(trips: trips).toJson(),
      );
    },
  );
}

Future<Response> _handleGetTrip(
  RequestContext context,
  String tripId,
) async {
  return withIndividualRole(
    context,
    _tripViewerRoles,
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final trip = await dependencies.tripService.getTrip(tripId: tripId);
      final isManagerOrAdmin =
          principal.staffMember.hasAnyRole(_tripManagerRoles);
      if (!isManagerOrAdmin && trip.driverStaffId != principal.staffMember.id) {
        throw TripException.forbidden();
      }
      return Response.json(body: trip.toJson());
    },
  );
}

Future<Response> _handleCreateAssignedTrip(RequestContext context) async {
  return withIndividualRole(
    context,
    _tripManagerRoles,
    (authenticatedContext, principal) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final request = _parseCreateAssignedTripRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.tripService.createAssignedTrip(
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

Future<Response> _handleUpdateAssignedTrip(
  RequestContext context,
  String tripId,
) async {
  return withIndividualRole(
    context,
    _tripManagerRoles,
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final parsed = _parseCreateAssignedTripRequest(body.json!);
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.tripService.updateAssignedTrip(
        tripId: tripId,
        request: UpdateAssignedTripRequest(
          vehicleId: parsed.vehicleId,
          driverStaffId: parsed.driverStaffId,
          stops: parsed.stops,
        ),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

CreateAssignedTripRequest _parseCreateAssignedTripRequest(
  Map<String, Object?> json,
) {
  final rawVehicleId = json['vehicleId'];
  if (rawVehicleId is! String || rawVehicleId.trim().isEmpty) {
    throw TripException.validation(
      'Field "vehicleId" must be a non-empty string.',
    );
  }
  final rawDriverStaffId = json['driverStaffId'];
  if (rawDriverStaffId is! String || rawDriverStaffId.trim().isEmpty) {
    throw TripException.validation(
      'Field "driverStaffId" must be a non-empty string.',
    );
  }
  final stops = _parseTripStopInputs(json['stops']);

  return CreateAssignedTripRequest(
    vehicleId: rawVehicleId,
    driverStaffId: rawDriverStaffId,
    stops: stops,
  );
}

List<TripStopInput> _parseTripStopInputs(Object? rawStops) {
  if (rawStops is! List) {
    throw TripException.validation('Field "stops" must be a JSON array.');
  }

  final stops = <TripStopInput>[];
  for (final item in rawStops) {
    if (item is! Map) {
      throw TripException.validation('Each stop entry must be a JSON object.');
    }
    final map = Map<String, Object?>.from(item);
    final label = map['destinationLabel'];
    final address = map['address'];
    final orderIds = map['cateringOrderIds'];
    if (label is! String || address is! String || orderIds is! List) {
      throw TripException.validation(
        'Each stop must include string "destinationLabel", string "address", '
        'and array "cateringOrderIds".',
      );
    }
    final parsedOrderIds = <String>[];
    for (final rawOrderId in orderIds) {
      if (rawOrderId is! String) {
        throw TripException.validation(
          'Every entry in "cateringOrderIds" must be a string.',
        );
      }
      parsedOrderIds.add(rawOrderId);
    }
    stops.add(
      TripStopInput(
        destinationLabel: label,
        address: address,
        cateringOrderIds: parsedOrderIds,
      ),
    );
  }
  return stops;
}

StartNonDeliveryTripRequest _parseStartNonDeliveryTripRequest(
  Map<String, Object?> json,
) {
  final rawVehicleId = json['vehicleId'];
  if (rawVehicleId is! String || rawVehicleId.trim().isEmpty) {
    throw TripException.validation(
      'Field "vehicleId" must be a non-empty string.',
    );
  }
  final rawPurpose = json['purpose'];
  if (rawPurpose is! String) {
    throw TripException.validation('Field "purpose" must be a string.');
  }
  final purpose = TripPurpose.tryFromWireValue(rawPurpose);
  if (purpose == null) {
    throw TripException.validation(
      'Field "purpose" must be "supply_run", "vehicle_maintenance", or '
      '"other_authorized".',
    );
  }
  final rawPurposeNote = json['purposeNote'];
  if (rawPurposeNote is! String) {
    throw TripException.validation(
      'Field "purposeNote" must be a string.',
      code: ApiErrorCodes.purposeNoteRequired,
    );
  }
  final rawStartOdometer = json['startOdometer'];
  if (rawStartOdometer is! int) {
    throw TripException.validation(
      'Field "startOdometer" must be a non-negative integer.',
      code: ApiErrorCodes.invalidOdometer,
    );
  }
  final conditionCheck = _parseConditionCheck(json['conditionCheck']);

  return StartNonDeliveryTripRequest(
    vehicleId: rawVehicleId,
    purpose: purpose,
    purposeNote: rawPurposeNote,
    startOdometer: rawStartOdometer,
    conditionCheck: conditionCheck,
  );
}

ParkTripRequest _parseParkTripRequest(Map<String, Object?> json) {
  final rawEndOdometer = json['endOdometer'];
  if (rawEndOdometer is! int) {
    throw TripException.validation(
      'Field "endOdometer" must be a non-negative integer.',
      code: ApiErrorCodes.invalidOdometer,
    );
  }
  final conditionCheck = _parseConditionCheck(json['conditionCheck']);
  return ParkTripRequest(
    endOdometer: rawEndOdometer,
    conditionCheck: conditionCheck,
  );
}

TripConditionCheckInput _parseConditionCheck(Object? raw) {
  if (raw is! Map) {
    throw TripException.validation(
      'Field "conditionCheck" must be a JSON object.',
    );
  }
  final map = Map<String, Object?>.from(raw);
  final passed = map['passed'];
  if (passed is! bool) {
    throw TripException.validation(
      'Field "conditionCheck.passed" must be a boolean.',
    );
  }
  ConditionReportSeverity? severity;
  final rawSeverity = map['severity'];
  if (rawSeverity != null) {
    if (rawSeverity is! String) {
      throw TripException.validation(
        'Field "conditionCheck.severity" must be a string.',
      );
    }
    severity = ConditionReportSeverity.tryFromWireValue(rawSeverity);
    if (severity == null) {
      throw TripException.validation(
        'Field "conditionCheck.severity" must be "minor", "needs_attention", '
        'or "unsafe_do_not_use".',
      );
    }
  }
  final rawDescription = map['description'];
  if (rawDescription != null && rawDescription is! String) {
    throw TripException.validation(
      'Field "conditionCheck.description" must be a string.',
    );
  }
  final rawPhotoMediaId = map['photoMediaId'];
  if (rawPhotoMediaId != null && rawPhotoMediaId is! String) {
    throw TripException.validation(
      'Field "conditionCheck.photoMediaId" must be a string.',
    );
  }

  return TripConditionCheckInput(
    passed: passed,
    severity: severity,
    description: rawDescription as String?,
    photoMediaId: rawPhotoMediaId as String?,
  );
}

List<DriverOrderLoadInput> _parseDriverOrderLoads(Object? rawLoads) {
  if (rawLoads is! List) {
    throw TripException.validation('Field "orderLoads" must be a JSON array.');
  }
  final loads = <DriverOrderLoadInput>[];
  for (final item in rawLoads) {
    if (item is! Map) {
      throw TripException.validation(
        'Each orderLoads entry must be a JSON object.',
      );
    }
    final map = Map<String, Object?>.from(item);
    final rawOrderId = map['cateringOrderId'];
    if (rawOrderId is! String || rawOrderId.trim().isEmpty) {
      throw TripException.validation(
        'Each orderLoads entry must include string "cateringOrderId".',
      );
    }
    final rawActual = map['actualContainerCount'];
    if (rawActual is! int) {
      throw TripException.validation(
        'Field "actualContainerCount" must be an integer.',
        code: ApiErrorCodes.invalidContainerCount,
      );
    }
    VarianceType? varianceType;
    final rawVarianceType = map['varianceType'];
    if (rawVarianceType != null) {
      if (rawVarianceType is! String) {
        throw TripException.validation(
          'Field "varianceType" must be a string.',
        );
      }
      varianceType = VarianceType.tryFromWireValue(rawVarianceType);
      if (varianceType == null) {
        throw TripException.validation(
          'Field "varianceType" must be "shorted", "substituted", or "waived".',
        );
      }
    }
    final rawVarianceReason = map['varianceReason'];
    if (rawVarianceReason != null && rawVarianceReason is! String) {
      throw TripException.validation(
        'Field "varianceReason" must be a string.',
      );
    }
    final rawNote = map['note'];
    if (rawNote != null && rawNote is! String) {
      throw TripException.validation('Field "note" must be a string.');
    }
    loads.add(
      DriverOrderLoadInput(
        cateringOrderId: rawOrderId,
        actualContainerCount: rawActual,
        varianceType: varianceType,
        varianceReason: rawVarianceReason as String?,
        note: rawNote as String?,
      ),
    );
  }
  return loads;
}

StartDeliveryTripRequest _parseStartDeliveryTripRequest(
  Map<String, Object?> json,
) {
  final rawVehicleId = json['vehicleId'];
  if (rawVehicleId is! String || rawVehicleId.trim().isEmpty) {
    throw TripException.validation(
      'Field "vehicleId" must be a non-empty string.',
    );
  }
  final stops = _parseTripStopInputs(json['stops']);
  final orderLoads = _parseDriverOrderLoads(json['orderLoads']);
  final rawStartOdometer = json['startOdometer'];
  if (rawStartOdometer is! int) {
    throw TripException.validation(
      'Field "startOdometer" must be a non-negative integer.',
      code: ApiErrorCodes.invalidOdometer,
    );
  }
  final conditionCheck = _parseConditionCheck(json['conditionCheck']);
  return StartDeliveryTripRequest(
    vehicleId: rawVehicleId,
    stops: stops,
    orderLoads: orderLoads,
    startOdometer: rawStartOdometer,
    conditionCheck: conditionCheck,
  );
}

StartAssignedTripRequest _parseStartAssignedTripRequest(
  Map<String, Object?> json,
) {
  final orderLoads = _parseDriverOrderLoads(json['orderLoads']);
  final rawStartOdometer = json['startOdometer'];
  if (rawStartOdometer is! int) {
    throw TripException.validation(
      'Field "startOdometer" must be a non-negative integer.',
      code: ApiErrorCodes.invalidOdometer,
    );
  }
  final conditionCheck = _parseConditionCheck(json['conditionCheck']);
  return StartAssignedTripRequest(
    orderLoads: orderLoads,
    startOdometer: rawStartOdometer,
    conditionCheck: conditionCheck,
  );
}

UpdateTripStopRequest _parseUpdateTripStopRequest(Map<String, Object?> json) {
  final rawStage = json['stage'];
  if (rawStage is! String) {
    throw TripException.validation('Field "stage" must be a string.');
  }
  final stage = TripStopStage.tryFromWireValue(rawStage);
  if (stage == null) {
    throw TripException.validation(
      'Field "stage" must be "en_route", "arrived", or "completed".',
    );
  }
  final rawArrivalOdometer = json['arrivalOdometer'];
  if (rawArrivalOdometer != null && rawArrivalOdometer is! int) {
    throw TripException.validation(
      'Field "arrivalOdometer" must be a non-negative integer.',
      code: ApiErrorCodes.invalidOdometer,
    );
  }
  final rawGpsLat = json['gpsLat'];
  if (rawGpsLat != null && rawGpsLat is! num) {
    throw TripException.validation('Field "gpsLat" must be a number.');
  }
  final rawGpsLng = json['gpsLng'];
  if (rawGpsLng != null && rawGpsLng is! num) {
    throw TripException.validation('Field "gpsLng" must be a number.');
  }
  final rawDeliveryNote = json['deliveryNote'];
  if (rawDeliveryNote != null && rawDeliveryNote is! String) {
    throw TripException.validation('Field "deliveryNote" must be a string.');
  }
  final rawPhotoMediaId = json['deliveryPhotoMediaId'];
  if (rawPhotoMediaId != null && rawPhotoMediaId is! String) {
    throw TripException.validation(
      'Field "deliveryPhotoMediaId" must be a string.',
    );
  }
  return UpdateTripStopRequest(
    stage: stage,
    arrivalOdometer: rawArrivalOdometer as int?,
    gpsLat: (rawGpsLat as num?)?.toDouble(),
    gpsLng: (rawGpsLng as num?)?.toDouble(),
    deliveryNote: rawDeliveryNote as String?,
    deliveryPhotoMediaId: rawPhotoMediaId as String?,
  );
}

ForceCloseTripRequest _parseForceCloseTripRequest(Map<String, Object?> json) {
  final rawNote = json['forceCloseNote'];
  if (rawNote is! String) {
    throw TripException.validation(
      'Field "forceCloseNote" must be a non-empty string.',
      code: ApiErrorCodes.forceCloseNoteRequired,
    );
  }
  final rawEndOdometer = json['endOdometer'];
  if (rawEndOdometer != null && rawEndOdometer is! int) {
    throw TripException.validation(
      'Field "endOdometer" must be a non-negative integer.',
      code: ApiErrorCodes.invalidOdometer,
    );
  }
  final rawDispositions = json['stopDispositions'];
  final dispositions = <ForceCloseStopDispositionInput>[];
  if (rawDispositions != null) {
    if (rawDispositions is! List) {
      throw TripException.validation(
        'Field "stopDispositions" must be a JSON array.',
      );
    }
    for (final item in rawDispositions) {
      if (item is! Map) {
        throw TripException.validation(
          'Each stopDispositions entry must be a JSON object.',
        );
      }
      final map = Map<String, Object?>.from(item);
      final rawStopId = map['stopId'];
      if (rawStopId is! String || rawStopId.trim().isEmpty) {
        throw TripException.validation(
          'Each stopDispositions entry must include string "stopId".',
        );
      }
      final rawDisposition = map['disposition'];
      if (rawDisposition is! String) {
        throw TripException.validation(
          'Each stopDispositions entry must include string "disposition".',
        );
      }
      final disposition =
          ForceCloseStopDisposition.tryFromWireValue(rawDisposition);
      if (disposition == null) {
        throw TripException.validation(
          'Field "disposition" must be "mark_delivered" or "return_to_packed".',
        );
      }
      dispositions.add(
        ForceCloseStopDispositionInput(
          stopId: rawStopId,
          disposition: disposition,
        ),
      );
    }
  }

  return ForceCloseTripRequest(
    forceCloseNote: rawNote,
    endOdometer: rawEndOdometer as int?,
    stopDispositions: dispositions,
  );
}
