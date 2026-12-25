import 'package:meta/meta.dart';

abstract final class ApiErrorCodes {
  static const String badRequest = 'bad_request';
  static const String validationError = 'validation_error';
  static const String invalidCredentials = 'invalid_credentials';
  static const String unauthenticated = 'unauthenticated';
  static const String tokenExpired = 'token_expired';
  static const String tokenRevoked = 'token_revoked';
  static const String tokenReuseDetected = 'token_reuse_detected';
  static const String staffDeactivated = 'staff_deactivated';
  static const String forbidden = 'forbidden';
  static const String individualSessionRequired = 'individual_session_required';
  static const String stationSessionRequired = 'station_session_required';
  static const String invalidPairingCode = 'invalid_pairing_code';
  static const String pairingCodeExpired = 'pairing_code_expired';
  static const String invalidPin = 'invalid_pin';
  static const String pinRateLimited = 'pin_rate_limited';
  static const String actingStaffRequired = 'acting_staff_required';
  static const String actingStaffStationMismatch =
      'acting_staff_station_mismatch';
  static const String unsupportedMediaType = 'unsupported_media_type';
  static const String payloadTooLarge = 'payload_too_large';
  static const String emailAlreadyInUse = 'email_already_in_use';
  static const String cannotDeactivateSelf = 'cannot_deactivate_self';
  static const String lastAdminRequired = 'last_admin_required';
  static const String templateInactive = 'template_inactive';
  static const String checklistRunLocked = 'checklist_run_locked';
  static const String photoRequired = 'photo_required';
  static const String photoLimitExceeded = 'photo_limit_exceeded';
  static const String menuItemInactive = 'menu_item_inactive';
  static const String invalidPackRule = 'invalid_pack_rule';
  static const String invalidMediaType = 'invalid_media_type';
  static const String deliveryAddressRequired = 'delivery_address_required';
  static const String orderNotEditable = 'order_not_editable';
  static const String orderReopenConfirmationRequired =
      'order_reopen_confirmation_required';
  static const String orderAlreadyCancelled = 'order_already_cancelled';
  static const String packItemsUnresolved = 'pack_items_unresolved';
  static const String removedItemsUnacknowledged =
      'removed_items_unacknowledged';
  static const String varianceReasonRequired = 'variance_reason_required';
  static const String invalidContainerCount = 'invalid_container_count';
  static const String vehicleUnsafeReportsOpen = 'vehicle_unsafe_reports_open';
  static const String vehicleInTransit = 'vehicle_in_transit';
  static const String resolutionNoteRequired = 'resolution_note_required';
  static const String invalidOdometer = 'invalid_odometer';
  static const String vehicleNotAvailable = 'vehicle_not_available';
  static const String vehicleUnsafeLockout = 'vehicle_unsafe_lockout';
  static const String driverHasActiveTrip = 'driver_has_active_trip';
  static const String vehicleHasActiveTrip = 'vehicle_has_active_trip';
  static const String orderAlreadyAssignedToTrip =
      'order_already_assigned_to_trip';
  static const String orderNotPacked = 'order_not_packed';
  static const String tripNotEditable = 'trip_not_editable';
  static const String invalidTripStageTransition =
      'invalid_trip_stage_transition';
  static const String purposeNoteRequired = 'purpose_note_required';
  static const String forceCloseNoteRequired = 'force_close_note_required';
  static const String stopDispositionRequired = 'stop_disposition_required';
  static const String exportRowLimitExceeded = 'export_row_limit_exceeded';
  static const String idempotencyKeyConflict = 'idempotency_key_conflict';
  static const String conflict = 'conflict';
  static const String serviceUnavailable = 'service_unavailable';
  static const String notFound = 'not_found';
  static const String methodNotAllowed = 'method_not_allowed';
  static const String internalError = 'internal_error';
  static const String networkError = 'network_error';
  static const String invalidResponse = 'invalid_response';
}

@immutable
class ApiError {
  const ApiError({
    required this.code,
    required this.message,
    this.details,
  });

  factory ApiError.fromJson(Map<String, Object?> json) {
    final rawDetails = json['details'];
    return ApiError(
      code: json['code']! as String,
      message: json['message']! as String,
      details: rawDetails == null
          ? null
          : Map<String, Object?>.from(rawDetails as Map<Object?, Object?>),
    );
  }

  final String code;
  final String message;
  final Map<String, Object?>? details;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'code': code,
      'message': message,
      if (details != null) 'details': details,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ApiError &&
        other.code == code &&
        other.message == message &&
        _deepEquals(other.details, details);
  }

  @override
  int get hashCode => Object.hash(code, message, _deepHash(details));

  @override
  String toString() =>
      'ApiError(code: $code, message: $message, details: $details)';
}

@immutable
class ApiErrorEnvelope {
  const ApiErrorEnvelope({required this.error});

  factory ApiErrorEnvelope.fromJson(Map<String, Object?> json) {
    return ApiErrorEnvelope(
      error: ApiError.fromJson(
        Map<String, Object?>.from(json['error']! as Map<Object?, Object?>),
      ),
    );
  }

  final ApiError error;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'error': error.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ApiErrorEnvelope && other.error == error;
  }

  @override
  int get hashCode => error.hashCode;

  @override
  String toString() => 'ApiErrorEnvelope(error: $error)';
}

class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.error,
  });

  final int statusCode;
  final ApiError error;

  @override
  String toString() =>
      'ApiException(statusCode: $statusCode, code: ${error.code}, '
      'message: ${error.message})';
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_deepEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map((e) => Object.hash(e.key, _deepHash(e.value))),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(_deepHash));
  }
  return value.hashCode;
}
