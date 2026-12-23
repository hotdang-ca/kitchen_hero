import 'package:kitchen_hero_shared/src/contracts/api_error.dart';
import 'package:kitchen_hero_shared/src/contracts/catering_order_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/trip_contracts.dart';

/// Canonical **Catering Order** statuses eligible for attachment to a delivery
/// **Trip**.
const Set<CateringOrderStatus> tripAssignableOrderStatuses =
    <CateringOrderStatus>{
  CateringOrderStatus.scheduled,
  CateringOrderStatus.inPrep,
  CateringOrderStatus.packed,
};

/// Validates that [nextOdometer] is a non-negative integer `km` reading that is
/// monotonically greater than or equal to [minimumOdometer].
({String code, String message})? validateMonotonicOdometer({
  required int nextOdometer,
  required int minimumOdometer,
  String fieldLabel = 'Odometer',
}) {
  if (nextOdometer < 0) {
    return (
      code: ApiErrorCodes.invalidOdometer,
      message: '$fieldLabel reading must be greater than or equal to 0 km.',
    );
  }
  if (nextOdometer < minimumOdometer) {
    return (
      code: ApiErrorCodes.invalidOdometer,
      message: '$fieldLabel reading ($nextOdometer km) cannot be less than '
          'the previous recorded odometer ($minimumOdometer km).',
    );
  }
  return null;
}

/// Returns whether transitioning a **Trip** from [from] to [to] is allowed by
/// the canonical Sprint 3 **Trip** state machine.
bool isValidTripStageTransition(TripStage from, TripStage to) {
  return switch (from) {
    TripStage.assigned => to == TripStage.enRoute || to == TripStage.cancelled,
    TripStage.enRoute =>
      to == TripStage.returning || to == TripStage.forceClosed,
    TripStage.onNonDeliveryTrip =>
      to == TripStage.parked || to == TripStage.forceClosed,
    TripStage.returning =>
      to == TripStage.parked || to == TripStage.forceClosed,
    TripStage.parked || TripStage.forceClosed || TripStage.cancelled => false,
  };
}

/// Returns whether transitioning a **Trip Stop** from [from] to [to] is allowed
/// during normal **Driver** progression (or Manager Force-Close when
/// [isForceClose] is true).
bool isValidTripStopStageTransition(
  TripStopStage from,
  TripStopStage to, {
  bool isForceClose = false,
}) {
  if (from.isTerminal) {
    return false;
  }
  if (isForceClose) {
    return to == TripStopStage.completed || to == TripStopStage.skipped;
  }
  return switch (from) {
    TripStopStage.pending =>
      to == TripStopStage.enRoute || to == TripStopStage.arrived,
    TripStopStage.enRoute => to == TripStopStage.arrived,
    TripStopStage.arrived => to == TripStopStage.completed,
    TripStopStage.completed || TripStopStage.skipped => false,
  };
}

/// Validates an inline pre-trip or post-trip **Vehicle** condition check.
({String code, String message})? validateTripConditionCheck(
  TripConditionCheckInput check,
) {
  if (check.passed) {
    return null;
  }
  if (check.severity == null) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Condition Report severity is required when the Vehicle '
          'condition check fails.',
    );
  }
  if (check.description == null || check.description!.trim().isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Condition Report description is required when the Vehicle '
          'condition check fails.',
    );
  }
  return null;
}

/// Validates a [StartNonDeliveryTripRequest] identically on API and Flutter.
({String code, String message})? validateStartNonDeliveryTripRequest(
  StartNonDeliveryTripRequest request,
) {
  if (!request.purpose.isNonDelivery) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Non-delivery Trip purpose must be "supply_run", '
          '"vehicle_maintenance", or "other_authorized".',
    );
  }
  if (request.purposeNote.trim().isEmpty) {
    return (
      code: ApiErrorCodes.purposeNoteRequired,
      message: 'A purpose note is required for non-delivery Trips.',
    );
  }
  if (request.startOdometer < 0) {
    return (
      code: ApiErrorCodes.invalidOdometer,
      message: 'Start odometer reading must be greater than or equal to 0 km.',
    );
  }
  return validateTripConditionCheck(request.conditionCheck);
}

/// Validates the ordered **Trip Stops** submitted for a delivery **Trip**.
({String code, String message})? validateAssignedTripStops(
  List<TripStopInput> stops,
) {
  if (stops.isEmpty) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'At least one Trip Stop is required for a delivery Trip.',
    );
  }
  final seenOrderIds = <String>{};
  for (var i = 0; i < stops.length; i++) {
    final stop = stops[i];
    if (stop.destinationLabel.trim().isEmpty) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Trip Stop ${i + 1} requires a destination label.',
      );
    }
    if (stop.address.trim().isEmpty) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Trip Stop ${i + 1} requires a delivery address.',
      );
    }
    if (stop.cateringOrderIds.isEmpty) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Trip Stop ${i + 1} must include at least one Catering Order.',
      );
    }
    for (final rawId in stop.cateringOrderIds) {
      final orderId = rawId.trim();
      if (orderId.isEmpty) {
        return (
          code: ApiErrorCodes.validationError,
          message: 'Trip Stop ${i + 1} contains an empty Catering Order ID.',
        );
      }
      if (!seenOrderIds.add(orderId)) {
        return (
          code: ApiErrorCodes.validationError,
          message: 'Catering Order "$orderId" cannot appear more than once on '
              'the same Trip.',
        );
      }
    }
  }
  return null;
}

/// Returns the effective [VarianceType] for a **Driver** **Loaded** **Handoff**
/// when [DriverOrderLoadInput.actualContainerCount] differs from
/// [expectedContainerCount], defaulting to [VarianceType.shorted] when
/// `actual < expected`. Returns `null` when counts match or when
/// `actual > expected` and no [VarianceType] was specified.
VarianceType? effectiveDriverLoadVarianceType({
  required DriverOrderLoadInput load,
  required int expectedContainerCount,
}) {
  if (load.actualContainerCount == expectedContainerCount) {
    return null;
  }
  if (load.varianceType != null) {
    return load.varianceType;
  }
  if (load.actualContainerCount < expectedContainerCount) {
    return VarianceType.shorted;
  }
  return null;
}

/// Validates a **Driver** **Loaded** **Handoff** container-count confirmation
/// against Packaging's recorded [expectedContainerCount].
({String code, String message})? validateDriverOrderLoad({
  required DriverOrderLoadInput load,
  required int expectedContainerCount,
}) {
  if (load.actualContainerCount < 1) {
    return (
      code: ApiErrorCodes.invalidContainerCount,
      message: 'Actual container count must be at least 1. Drop the Catering '
          'Order from the Trip instead of loading 0 containers.',
    );
  }
  if (load.actualContainerCount != expectedContainerCount) {
    final effectiveType = effectiveDriverLoadVarianceType(
      load: load,
      expectedContainerCount: expectedContainerCount,
    );
    if (effectiveType == null) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'A Variance type (shorted, substituted, or waived) is '
            'required when actual container count differs from packed '
            'container count.',
      );
    }
    if (load.varianceReason == null || load.varianceReason!.trim().isEmpty) {
      return (
        code: ApiErrorCodes.varianceReasonRequired,
        message: 'A Variance reason is required when actual container count '
            '(${load.actualContainerCount}) differs from packed container '
            'count ($expectedContainerCount).',
      );
    }
  }
  return null;
}

/// Validates a **Driver** **Trip Stop** progression request (`en_route`,
/// `arrived`, or `completed`).
({String code, String message})? validateUpdateTripStopRequest(
  UpdateTripStopRequest request,
) {
  if (request.stage != TripStopStage.enRoute &&
      request.stage != TripStopStage.arrived &&
      request.stage != TripStopStage.completed) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Trip Stop target stage must be "en_route", "arrived", or '
          '"completed".',
    );
  }
  if (request.stage == TripStopStage.arrived) {
    if (request.arrivalOdometer == null || request.arrivalOdometer! < 0) {
      return (
        code: ApiErrorCodes.invalidOdometer,
        message: 'A non-negative integer arrival odometer reading (km) is '
            'required when arriving at a Trip Stop.',
      );
    }
  }
  final hasLat = request.gpsLat != null;
  final hasLng = request.gpsLng != null;
  if (hasLat != hasLng) {
    return (
      code: ApiErrorCodes.validationError,
      message: 'Both gpsLat and gpsLng must be provided together.',
    );
  }
  if (hasLat && hasLng) {
    if (request.gpsLat! < -90 || request.gpsLat! > 90) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'gpsLat must be between -90 and 90.',
      );
    }
    if (request.gpsLng! < -180 || request.gpsLng! > 180) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'gpsLng must be between -180 and 180.',
      );
    }
  }
  return null;
}

/// Validates a **Manager** or **Admin** [ForceCloseTripRequest] identically on
/// API and Flutter.
({String code, String message})? validateForceCloseTripRequest(
  ForceCloseTripRequest request,
) {
  if (request.forceCloseNote.trim().isEmpty) {
    return (
      code: ApiErrorCodes.forceCloseNoteRequired,
      message: 'An audit note is required to force-close a Trip.',
    );
  }
  if (request.endOdometer != null && request.endOdometer! < 0) {
    return (
      code: ApiErrorCodes.invalidOdometer,
      message: 'Closing odometer reading must be greater than or equal to '
          '0 km.',
    );
  }
  final seenStopIds = <String>{};
  for (final entry in request.stopDispositions) {
    final normalizedStopId = entry.stopId.trim();
    if (normalizedStopId.isEmpty) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Every stop disposition must include a non-empty stopId.',
      );
    }
    if (!seenStopIds.add(normalizedStopId)) {
      return (
        code: ApiErrorCodes.validationError,
        message: 'Duplicate disposition for Trip Stop "$normalizedStopId".',
      );
    }
  }
  return null;
}
