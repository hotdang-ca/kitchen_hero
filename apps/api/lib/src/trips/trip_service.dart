import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_api/src/trips/trip_exceptions.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

part 'trip_delivery_ops.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages **Trip** and **Trip Stop** persistence, Manager assignment CRUD,
/// Driver non-delivery **Trip** start/park lifecycles, monotonic odometer
/// enforcement, inline pre/post-trip **Condition Reports**, and real-time
/// broadcasts against PostgreSQL.
class TripService {
  TripService({
    required Pool<void> pool,
    required EventBroadcaster eventBroadcaster,
    Clock? clock,
  })  : _pool = pool,
        _eventBroadcaster = eventBroadcaster,
        _clock = clock ?? systemClock;

  static const String _tripSelectSql = '''
    SELECT
      t.id,
      t.vehicle_id,
      v.name AS vehicle_name,
      v.license_plate AS vehicle_license_plate,
      v.status AS vehicle_status,
      v.current_odometer AS vehicle_current_odometer,
      t.driver_staff_id,
      driver.display_name AS driver_name,
      t.purpose,
      t.purpose_note,
      t.stage,
      t.start_odometer,
      t.end_odometer,
      t.last_recorded_odometer,
      t.start_condition_passed,
      t.end_condition_passed,
      t.started_at,
      t.returned_at,
      t.parked_at,
      t.force_closed_at,
      t.force_closed_by_staff_id,
      fc.display_name AS force_closed_by_staff_name,
      t.force_close_note,
      t.created_by_staff_id,
      t.created_at,
      t.updated_at
    FROM trips t
    JOIN vehicles v ON v.id = t.vehicle_id
    JOIN staff_members driver ON driver.id = t.driver_staff_id
    LEFT JOIN staff_members fc ON fc.id = t.force_closed_by_staff_id
  ''';

  final Pool<void> _pool;
  final EventBroadcaster _eventBroadcaster;
  final Clock _clock;

  Future<List<Trip>> listTrips({
    TripStage? stage,
    String? driverStaffId,
    String? vehicleId,
  }) async {
    final normalizedDriverId =
        driverStaffId == null ? null : _requireUuid(driverStaffId);
    final normalizedVehicleId =
        vehicleId == null ? null : _requireUuid(vehicleId);

    final whereClauses = <String>[];
    final parameters = <String, Object?>{};
    if (stage != null) {
      whereClauses.add('t.stage = @stage');
      parameters['stage'] = stage.wireValue;
    }
    if (normalizedDriverId != null) {
      whereClauses.add('t.driver_staff_id = @driverStaffId');
      parameters['driverStaffId'] = TypedValue(Type.uuid, normalizedDriverId);
    }
    if (normalizedVehicleId != null) {
      whereClauses.add('t.vehicle_id = @vehicleId');
      parameters['vehicleId'] = TypedValue(Type.uuid, normalizedVehicleId);
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    final rows = await _pool.execute(
      Sql.named('''
        $_tripSelectSql
        $whereSql
        ORDER BY t.created_at DESC, t.id DESC
      '''),
      parameters: parameters,
    );
    if (rows.isEmpty) {
      return const <Trip>[];
    }

    final tripIds =
        rows.map((row) => row[0]! as String).toList(growable: false);
    final stopsByTripId = await _loadStopsForTrips(_pool, tripIds);
    return rows
        .map(
          (row) => _mapTrip(
            row,
            stopsByTripId[row[0]! as String] ?? const <TripStop>[],
          ),
        )
        .toList(growable: false);
  }

  Future<Trip> getTrip({required String tripId}) async {
    final normalizedId = _requireUuid(tripId);
    return _loadSingleTrip(_pool, normalizedId);
  }

  Future<Trip> createAssignedTrip({
    required String actorStaffMemberId,
    required CreateAssignedTripRequest request,
  }) async {
    final stopValidation = validateAssignedTripStops(request.stops);
    if (stopValidation != null) {
      throw TripException.validation(
        stopValidation.message,
        code: stopValidation.code,
      );
    }

    final vehicleId = _requireUuid(
      request.vehicleId,
      notFoundMessage: 'Vehicle not found.',
    );
    final driverStaffId = _requireUuid(
      request.driverStaffId,
      notFoundMessage: 'Driver Staff Member not found.',
    );
    final normalizedStops = _normalizeStopInputs(request.stops);
    final nowUtc = _clock().toUtc();

    final created = await _pool.runTx<Trip>((session) async {
      await _requireActiveVehicle(session, vehicleId);
      await _requireActiveDriver(session, driverStaffId);
      await _validateOrdersForAssignment(
        session,
        orderIds: normalizedStops.allOrderIds,
      );

      final tripRows = await session.execute(
        Sql.named('''
          INSERT INTO trips (
            vehicle_id,
            driver_staff_id,
            purpose,
            stage,
            created_by_staff_id,
            created_at,
            updated_at
          )
          VALUES (
            @vehicleId,
            @driverStaffId,
            'catering_delivery',
            'assigned',
            @actorId,
            @now,
            @now
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, vehicleId),
          'driverStaffId': TypedValue(Type.uuid, driverStaffId),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'now': nowUtc,
        },
      );
      final tripId = tripRows.first[0]! as String;

      await _insertTripStops(
        session,
        tripId: tripId,
        stops: normalizedStops.stops,
        nowUtc: nowUtc,
      );

      return _loadSingleTrip(session, tripId);
    });

    _publishTripEvent(RealtimeEventTypes.tripCreated, created);
    return created;
  }

  Future<Trip> updateAssignedTrip({
    required String tripId,
    required UpdateAssignedTripRequest request,
  }) async {
    final stopValidation = validateAssignedTripStops(request.stops);
    if (stopValidation != null) {
      throw TripException.validation(
        stopValidation.message,
        code: stopValidation.code,
      );
    }

    final normalizedTripId = _requireUuid(tripId);
    final vehicleId = _requireUuid(
      request.vehicleId,
      notFoundMessage: 'Vehicle not found.',
    );
    final driverStaffId = _requireUuid(
      request.driverStaffId,
      notFoundMessage: 'Driver Staff Member not found.',
    );
    final normalizedStops = _normalizeStopInputs(request.stops);
    final nowUtc = _clock().toUtc();

    final updated = await _pool.runTx<Trip>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT stage, purpose
          FROM trips
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      if (existingRows.isEmpty) {
        throw TripException.notFound();
      }
      final currentStage =
          TripStage.fromWireValue(existingRows.first[0]! as String);
      if (currentStage != TripStage.assigned) {
        throw TripException.conflict(
          'Only assigned Trips can be edited before departure.',
          code: ApiErrorCodes.tripNotEditable,
        );
      }

      await _requireActiveVehicle(session, vehicleId);
      await _requireActiveDriver(session, driverStaffId);

      // Clear previous stops & active order links for this assigned trip
      // before validating and inserting the replacement stops so orders
      // retained on the same trip don't collide with themselves.
      await session.execute(
        Sql.named('DELETE FROM trip_stops WHERE trip_id = @tripId'),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );

      await _validateOrdersForAssignment(
        session,
        orderIds: normalizedStops.allOrderIds,
      );

      await session.execute(
        Sql.named('''
          UPDATE trips
          SET
            vehicle_id = @vehicleId,
            driver_staff_id = @driverStaffId,
            updated_at = @now
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedTripId),
          'vehicleId': TypedValue(Type.uuid, vehicleId),
          'driverStaffId': TypedValue(Type.uuid, driverStaffId),
          'now': nowUtc,
        },
      );

      await _insertTripStops(
        session,
        tripId: normalizedTripId,
        stops: normalizedStops.stops,
        nowUtc: nowUtc,
      );

      return _loadSingleTrip(session, normalizedTripId);
    });

    _publishTripEvent(RealtimeEventTypes.tripUpdated, updated);
    return updated;
  }

  Future<Trip> cancelAssignedTrip({
    required String tripId,
  }) async {
    final normalizedTripId = _requireUuid(tripId);
    final nowUtc = _clock().toUtc();

    final cancelled = await _pool.runTx<Trip>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT stage
          FROM trips
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      if (existingRows.isEmpty) {
        throw TripException.notFound();
      }
      final currentStage =
          TripStage.fromWireValue(existingRows.first[0]! as String);
      if (!isValidTripStageTransition(currentStage, TripStage.cancelled)) {
        throw TripException.conflict(
          'Only assigned Trips can be cancelled before departure.',
          code: ApiErrorCodes.invalidTripStageTransition,
        );
      }

      await session.execute(
        Sql.named('''
          UPDATE trips
          SET
            stage = 'cancelled',
            updated_at = @now
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedTripId),
          'now': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE trip_stop_orders
          SET is_active_attachment = FALSE
          WHERE trip_stop_id IN (
            SELECT id FROM trip_stops WHERE trip_id = @tripId
          )
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );

      return _loadSingleTrip(session, normalizedTripId);
    });

    _publishTripEvent(RealtimeEventTypes.tripCancelled, cancelled);
    return cancelled;
  }

  Future<Trip> startNonDeliveryTrip({
    required String driverStaffMemberId,
    required StartNonDeliveryTripRequest request,
  }) async {
    final validationError = validateStartNonDeliveryTripRequest(request);
    if (validationError != null) {
      throw TripException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final vehicleId = _requireUuid(
      request.vehicleId,
      notFoundMessage: 'Vehicle not found.',
    );
    final photoMediaId = _parseOptionalPhotoMediaId(
      request.conditionCheck.photoMediaId,
    );
    final nowUtc = _clock().toUtc();

    final outcome = await _pool.runTx<
        ({
          Trip? trip,
          bool lockedOutOfService,
          String? conditionReportId,
          ConditionReportSeverity? reportSeverity,
          String vehicleName,
        })>((session) async {
      final vehicleCheck = await _lockAndValidateVehicleForDeparture(
        session,
        vehicleId: vehicleId,
        driverStaffMemberId: driverStaffMemberId,
        startOdometer: request.startOdometer,
        photoMediaId: photoMediaId,
      );
      final vehicleName = vehicleCheck.vehicleName;

      // If pre-trip condition check failed with unsafe_do_not_use, commit the
      // Condition Report and Vehicle lockout, then reject departure with 409
      // after the transaction commits.
      if (!request.conditionCheck.passed &&
          request.conditionCheck.severity ==
              ConditionReportSeverity.unsafeDoNotUse) {
        final lockout = await _commitUnsafePreTripLockout(
          session,
          vehicleId: vehicleId,
          vehicleName: vehicleName,
          driverStaffMemberId: driverStaffMemberId,
          description: request.conditionCheck.description!.trim(),
          photoMediaId: photoMediaId,
          nowUtc: nowUtc,
        );
        return (
          trip: null,
          lockedOutOfService: true,
          conditionReportId: lockout.conditionReportId,
          reportSeverity: ConditionReportSeverity.unsafeDoNotUse,
          vehicleName: vehicleName,
        );
      }

      // Otherwise, create the active non-delivery Trip and mark Vehicle
      // in_transit.
      String tripId;
      try {
        final tripRows = await session.execute(
          Sql.named('''
            INSERT INTO trips (
              vehicle_id,
              driver_staff_id,
              purpose,
              purpose_note,
              stage,
              start_odometer,
              last_recorded_odometer,
              start_condition_passed,
              started_at,
              created_by_staff_id,
              created_at,
              updated_at
            )
            VALUES (
              @vehicleId,
              @driverStaffId,
              @purpose,
              @purposeNote,
              'on_non_delivery_trip',
              @startOdometer,
              @startOdometer,
              @startConditionPassed,
              @now,
              @driverStaffId,
              @now,
              @now
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'vehicleId': TypedValue(Type.uuid, vehicleId),
            'driverStaffId': TypedValue(Type.uuid, driverStaffMemberId),
            'purpose': request.purpose.wireValue,
            'purposeNote': request.purposeNote.trim(),
            'startOdometer': request.startOdometer,
            'startConditionPassed': request.conditionCheck.passed,
            'now': nowUtc,
          },
        );
        tripId = tripRows.first[0]! as String;
      } on ServerException catch (error) {
        _rethrowActiveTripUniqueViolation(error);
        rethrow;
      }

      String? conditionReportId;
      ConditionReportSeverity? reportSeverity;
      if (!request.conditionCheck.passed) {
        reportSeverity = request.conditionCheck.severity!;
        conditionReportId = await _insertConditionReport(
          session,
          vehicleId: vehicleId,
          tripId: tripId,
          checkPhase: ConditionReportCheckPhase.preTrip,
          actorStaffMemberId: driverStaffMemberId,
          severity: reportSeverity,
          description: request.conditionCheck.description!.trim(),
          photoMediaId: photoMediaId,
          nowUtc: nowUtc,
        );
      }

      await session.execute(
        Sql.named('''
          UPDATE vehicles
          SET
            status = 'in_transit',
            current_odometer = @startOdometer,
            updated_by_staff_id = @actorId,
            updated_at = @now
          WHERE id = @vehicleId
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, vehicleId),
          'startOdometer': request.startOdometer,
          'actorId': TypedValue(Type.uuid, driverStaffMemberId),
          'now': nowUtc,
        },
      );

      final trip = await _loadSingleTrip(session, tripId);
      return (
        trip: trip,
        lockedOutOfService: false,
        conditionReportId: conditionReportId,
        reportSeverity: reportSeverity,
        vehicleName: vehicleName,
      );
    });

    if (outcome.conditionReportId != null) {
      _publishConditionReportCreated(
        conditionReportId: outcome.conditionReportId!,
        vehicleId: vehicleId,
        vehicleName: outcome.vehicleName,
        severity: outcome.reportSeverity!,
      );
    }

    if (outcome.lockedOutOfService) {
      _publishVehicleLockout(
        vehicleId: vehicleId,
        vehicleName: outcome.vehicleName,
        conditionReportId: outcome.conditionReportId!,
      );
      throw TripException.conflict(
        'Trip departure blocked: Vehicle "${outcome.vehicleName}" has been '
        'locked Out of Service due to an unsafe_do_not_use Condition Report.',
        code: ApiErrorCodes.vehicleUnsafeLockout,
        details: <String, Object?>{
          'vehicleId': vehicleId,
          'conditionReportId': outcome.conditionReportId,
        },
      );
    }

    final trip = outcome.trip!;
    _publishTripEvent(RealtimeEventTypes.tripStarted, trip);
    _publishVehicleUpdated(
      vehicleId: trip.vehicleId,
      status: trip.vehicleStatus,
      currentOdometer: trip.vehicleCurrentOdometer,
    );
    return trip;
  }

  Future<Trip> parkTrip({
    required String driverStaffMemberId,
    required String tripId,
    required ParkTripRequest request,
  }) async {
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw TripException.validation(
        checkError.message,
        code: checkError.code,
      );
    }

    final normalizedTripId = _requireUuid(tripId);
    final photoMediaId = _parseOptionalPhotoMediaId(
      request.conditionCheck.photoMediaId,
    );
    final nowUtc = _clock().toUtc();

    final outcome = await _pool.runTx<
        ({
          Trip trip,
          bool lockedOutOfService,
          String? conditionReportId,
          ConditionReportSeverity? reportSeverity,
          String vehicleName,
        })>((session) async {
      final tripRows = await session.execute(
        Sql.named('''
          SELECT
            t.vehicle_id,
            t.driver_staff_id,
            t.stage,
            t.last_recorded_odometer,
            v.name,
            v.current_odometer
          FROM trips t
          JOIN vehicles v ON v.id = t.vehicle_id
          WHERE t.id = @tripId
          FOR UPDATE OF t, v
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      if (tripRows.isEmpty) {
        throw TripException.notFound();
      }
      final vehicleId = tripRows.first[0]! as String;
      final assignedDriverId = tripRows.first[1]! as String;
      final currentStage =
          TripStage.fromWireValue(tripRows.first[2]! as String);
      final lastRecordedOdometer = tripRows.first[3] as int?;
      final vehicleName = tripRows.first[4]! as String;
      final vehicleCurrentOdometer = tripRows.first[5]! as int;

      if (assignedDriverId != driverStaffMemberId) {
        throw TripException.forbidden(
          'Only the assigned Driver can park this Trip.',
        );
      }

      if (!isValidTripStageTransition(currentStage, TripStage.parked)) {
        throw TripException.conflict(
          'Trip in stage "${currentStage.wireValue}" cannot be parked.',
          code: ApiErrorCodes.invalidTripStageTransition,
        );
      }

      final minimumOdometer = lastRecordedOdometer ?? vehicleCurrentOdometer;
      final odometerError = validateMonotonicOdometer(
        nextOdometer: request.endOdometer,
        minimumOdometer: minimumOdometer,
        fieldLabel: 'End odometer',
      );
      if (odometerError != null) {
        throw TripException.validation(
          odometerError.message,
          code: odometerError.code,
        );
      }

      if (photoMediaId != null) {
        await _requireImageMedia(session, photoMediaId);
      }

      String? conditionReportId;
      ConditionReportSeverity? reportSeverity;
      var lockedOutOfService = false;
      if (!request.conditionCheck.passed) {
        reportSeverity = request.conditionCheck.severity!;
        conditionReportId = await _insertConditionReport(
          session,
          vehicleId: vehicleId,
          tripId: normalizedTripId,
          checkPhase: ConditionReportCheckPhase.postTrip,
          actorStaffMemberId: driverStaffMemberId,
          severity: reportSeverity,
          description: request.conditionCheck.description!.trim(),
          photoMediaId: photoMediaId,
          nowUtc: nowUtc,
        );
        if (reportSeverity == ConditionReportSeverity.unsafeDoNotUse) {
          lockedOutOfService = true;
        }
      }

      // Check whether any open unsafe_do_not_use reports exist (including one
      // just logged) so we never accidentally clear an out_of_service lockout.
      final openUnsafeRows = await session.execute(
        Sql.named('''
          SELECT COUNT(*)::int
          FROM condition_reports
          WHERE asset_type = 'vehicle'
            AND asset_id = @vehicleId
            AND severity = 'unsafe_do_not_use'
            AND status <> 'resolved'
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, vehicleId),
        },
      );
      final hasOpenUnsafe = (openUnsafeRows.first[0]! as int) > 0;
      final nextVehicleStatus = (lockedOutOfService || hasOpenUnsafe)
          ? VehicleStatus.outOfService
          : VehicleStatus.parked;

      await session.execute(
        Sql.named('''
          UPDATE trips
          SET
            stage = 'parked',
            end_odometer = @endOdometer,
            last_recorded_odometer = @endOdometer,
            end_condition_passed = @endConditionPassed,
            parked_at = @now,
            updated_at = @now
          WHERE id = @tripId
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
          'endOdometer': request.endOdometer,
          'endConditionPassed': request.conditionCheck.passed,
          'now': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE vehicles
          SET
            status = @vehicleStatus,
            current_odometer = @endOdometer,
            updated_by_staff_id = @actorId,
            updated_at = @now
          WHERE id = @vehicleId
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, vehicleId),
          'vehicleStatus': nextVehicleStatus.wireValue,
          'endOdometer': request.endOdometer,
          'actorId': TypedValue(Type.uuid, driverStaffMemberId),
          'now': nowUtc,
        },
      );

      final parkedTrip = await _loadSingleTrip(session, normalizedTripId);
      return (
        trip: parkedTrip,
        lockedOutOfService: lockedOutOfService,
        conditionReportId: conditionReportId,
        reportSeverity: reportSeverity,
        vehicleName: vehicleName,
      );
    });

    if (outcome.conditionReportId != null) {
      _publishConditionReportCreated(
        conditionReportId: outcome.conditionReportId!,
        vehicleId: outcome.trip.vehicleId,
        vehicleName: outcome.vehicleName,
        severity: outcome.reportSeverity!,
      );
    }

    if (outcome.lockedOutOfService) {
      _publishVehicleLockout(
        vehicleId: outcome.trip.vehicleId,
        vehicleName: outcome.vehicleName,
        conditionReportId: outcome.conditionReportId!,
      );
    } else {
      _publishVehicleUpdated(
        vehicleId: outcome.trip.vehicleId,
        status: outcome.trip.vehicleStatus,
        currentOdometer: outcome.trip.vehicleCurrentOdometer,
      );
    }

    _publishTripEvent(RealtimeEventTypes.tripParked, outcome.trip);
    return outcome.trip;
  }

  /// Force-closes an active (`en_route`, `on_non_delivery_trip`, or
  /// `returning`) **Trip** for a **Manager** or **Admin**, applying explicit
  /// per-stop dispositions (`mark_delivered` vs. `return_to_packed`), optional
  /// monotonic closing odometer, and preserving `out_of_service` Vehicle locks.
  Future<Trip> forceCloseTrip({
    required String actorStaffMemberId,
    required String tripId,
    required ForceCloseTripRequest request,
  }) async {
    final validationError = validateForceCloseTripRequest(request);
    if (validationError != null) {
      throw TripException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final normalizedTripId = _requireUuid(tripId);
    final trimmedNote = request.forceCloseNote.trim();
    final dispositionsByStopId = <String, ForceCloseStopDisposition>{};
    for (final entry in request.stopDispositions) {
      final normalizedStopId = _requireUuid(
        entry.stopId,
        notFoundMessage: 'Trip Stop not found.',
      );
      dispositionsByStopId[normalizedStopId] = entry.disposition;
    }
    final nowUtc = _clock().toUtc();

    final outcome = await _pool.runTx<
        ({
          Trip trip,
          List<
              ({
                String orderId,
                String orderNumber,
                String clientName,
                CateringOrderStatus status,
                String stopId,
              })> transitionedOrders,
        })>((session) async {
      final tripRows = await session.execute(
        Sql.named('''
          SELECT
            t.vehicle_id,
            t.stage,
            t.last_recorded_odometer,
            v.status,
            v.current_odometer
          FROM trips t
          JOIN vehicles v ON v.id = t.vehicle_id
          WHERE t.id = @tripId
          FOR UPDATE OF t, v
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      if (tripRows.isEmpty) {
        throw TripException.notFound();
      }

      final vehicleId = tripRows.first[0]! as String;
      final currentStage =
          TripStage.fromWireValue(tripRows.first[1]! as String);
      final lastRecordedOdometer = tripRows.first[2] as int?;
      final currentVehicleStatus =
          VehicleStatus.fromWireValue(tripRows.first[3]! as String);
      final vehicleCurrentOdometer = tripRows.first[4]! as int;

      if (!isValidTripStageTransition(currentStage, TripStage.forceClosed)) {
        throw TripException.conflict(
          'Only active Trips can be force-closed '
          '(current stage: "${currentStage.wireValue}").',
          code: ApiErrorCodes.invalidTripStageTransition,
        );
      }

      if (request.endOdometer != null) {
        final minimumOdometer = lastRecordedOdometer ?? vehicleCurrentOdometer;
        final odoError = validateMonotonicOdometer(
          nextOdometer: request.endOdometer!,
          minimumOdometer: minimumOdometer,
          fieldLabel: 'Closing odometer',
        );
        if (odoError != null) {
          throw TripException.validation(
            odoError.message,
            code: odoError.code,
          );
        }
      }

      final stopRows = await session.execute(
        Sql.named('''
          SELECT id, stage, destination_label
          FROM trip_stops
          WHERE trip_id = @tripId
          ORDER BY sequence ASC
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );

      final stopsById =
          <String, ({TripStopStage stage, String destinationLabel})>{};
      final incompleteStopIds = <String>[];
      for (final row in stopRows) {
        final stopId = row[0]! as String;
        final stage = TripStopStage.fromWireValue(row[1]! as String);
        final destinationLabel = row[2]! as String;
        stopsById[stopId] = (stage: stage, destinationLabel: destinationLabel);
        if (!stage.isTerminal) {
          incompleteStopIds.add(stopId);
        }
      }

      for (final submittedStopId in dispositionsByStopId.keys) {
        final info = stopsById[submittedStopId];
        if (info == null) {
          throw TripException.notFound('Trip Stop not found.');
        }
        if (info.stage.isTerminal) {
          throw TripException.conflict(
            'Trip Stop "$submittedStopId" is already '
            '"${info.stage.wireValue}" and cannot receive a Force-Close '
            'disposition.',
            code: ApiErrorCodes.invalidTripStageTransition,
          );
        }
      }

      for (final incompleteStopId in incompleteStopIds) {
        if (!dispositionsByStopId.containsKey(incompleteStopId)) {
          throw TripException.validation(
            'An explicit disposition (mark_delivered or return_to_packed) is '
            'required for every non-completed Trip Stop.',
            code: ApiErrorCodes.stopDispositionRequired,
          );
        }
      }

      final transitionedOrders = <({
        String orderId,
        String orderNumber,
        String clientName,
        CateringOrderStatus status,
        String stopId,
      })>[];

      for (final stopId in incompleteStopIds) {
        final disposition = dispositionsByStopId[stopId]!;
        final destinationLabel = stopsById[stopId]!.destinationLabel;

        final stopOrderRows = await session.execute(
          Sql.named('''
            SELECT co.id, co.order_number, co.client_name, co.status
            FROM trip_stop_orders tso
            JOIN catering_orders co ON co.id = tso.catering_order_id
            WHERE tso.trip_stop_id = @stopId
            FOR UPDATE OF co
          '''),
          parameters: <String, Object?>{
            'stopId': TypedValue(Type.uuid, stopId),
          },
        );

        final isMarkDelivered =
            disposition == ForceCloseStopDisposition.markDelivered;
        if (isMarkDelivered) {
          await session.execute(
            Sql.named('''
              UPDATE trip_stops
              SET
                stage = 'completed',
                completed_at = @now,
                updated_at = @now
              WHERE id = @stopId
            '''),
            parameters: <String, Object?>{
              'stopId': TypedValue(Type.uuid, stopId),
              'now': nowUtc,
            },
          );
        } else {
          await session.execute(
            Sql.named('''
              UPDATE trip_stops
              SET
                stage = 'skipped',
                updated_at = @now
              WHERE id = @stopId
            '''),
            parameters: <String, Object?>{
              'stopId': TypedValue(Type.uuid, stopId),
              'now': nowUtc,
            },
          );

          await session.execute(
            Sql.named('''
              UPDATE trip_stop_orders
              SET is_active_attachment = FALSE
              WHERE trip_stop_id = @stopId
            '''),
            parameters: <String, Object?>{
              'stopId': TypedValue(Type.uuid, stopId),
            },
          );
        }

        final targetOrderStatus = isMarkDelivered
            ? CateringOrderStatus.delivered
            : CateringOrderStatus.packed;
        final eventSummary = isMarkDelivered
            ? 'Marked delivered via Trip Force-Close at "$destinationLabel".'
            : 'Returned to Packed via Trip Force-Close from '
                '"$destinationLabel".';

        for (final row in stopOrderRows) {
          final orderId = row[0]! as String;
          final orderNumber = row[1]! as String;
          final clientName = row[2]! as String;
          final orderStatus =
              CateringOrderStatus.fromWireValue(row[3]! as String);
          if (orderStatus != CateringOrderStatus.loaded) {
            continue;
          }

          await session.execute(
            Sql.named('''
              UPDATE catering_orders
              SET
                status = @status,
                updated_by_staff_id = @actorId,
                updated_at = @now
              WHERE id = @orderId
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, orderId),
              'status': targetOrderStatus.wireValue,
              'actorId': TypedValue(Type.uuid, actorStaffMemberId),
              'now': nowUtc,
            },
          );

          await session.execute(
            Sql.named('''
              INSERT INTO catering_order_events (
                catering_order_id,
                event_type,
                actor_staff_member_id,
                station_id,
                summary,
                metadata,
                created_at
              )
              VALUES (
                @orderId,
                @eventType,
                @actorId,
                NULL,
                @summary,
                @metadata,
                @now
              )
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, orderId),
              'eventType': RealtimeEventTypes.orderUpdated,
              'actorId': TypedValue(Type.uuid, actorStaffMemberId),
              'summary': eventSummary,
              'metadata': TypedValue(
                Type.jsonb,
                <String, Object?>{
                  'orderNumber': orderNumber,
                  'tripId': normalizedTripId,
                  'stopId': stopId,
                  'status': targetOrderStatus.wireValue,
                  'forceClosed': true,
                  'disposition': disposition.wireValue,
                  'forceCloseNote': trimmedNote,
                },
              ),
              'now': nowUtc,
            },
          );

          transitionedOrders.add(
            (
              orderId: orderId,
              orderNumber: orderNumber,
              clientName: clientName,
              status: targetOrderStatus,
              stopId: stopId,
            ),
          );
        }
      }

      // Preserve out_of_service if the Vehicle is already locked or has any
      // open unsafe_do_not_use Condition Report.
      final openUnsafeRows = await session.execute(
        Sql.named('''
          SELECT COUNT(*)::int
          FROM condition_reports
          WHERE asset_type = 'vehicle'
            AND asset_id = @vehicleId
            AND severity = 'unsafe_do_not_use'
            AND status <> 'resolved'
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, vehicleId),
        },
      );
      final hasOpenUnsafe = (openUnsafeRows.first[0]! as int) > 0;
      final nextVehicleStatus =
          (currentVehicleStatus == VehicleStatus.outOfService || hasOpenUnsafe)
              ? VehicleStatus.outOfService
              : VehicleStatus.parked;

      await session.execute(
        Sql.named('''
          UPDATE trips
          SET
            stage = 'force_closed',
            end_odometer = COALESCE(@endOdometer, end_odometer),
            last_recorded_odometer =
                COALESCE(@endOdometer, last_recorded_odometer),
            force_closed_at = @now,
            force_closed_by_staff_id = @actorId,
            force_close_note = @forceCloseNote,
            updated_at = @now
          WHERE id = @tripId
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
          'endOdometer': TypedValue<int>(Type.integer, request.endOdometer),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'forceCloseNote': trimmedNote,
          'now': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE vehicles
          SET
            status = @vehicleStatus,
            current_odometer = COALESCE(@endOdometer, current_odometer),
            updated_by_staff_id = @actorId,
            updated_at = @now
          WHERE id = @vehicleId
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, vehicleId),
          'vehicleStatus': nextVehicleStatus.wireValue,
          'endOdometer': TypedValue<int>(Type.integer, request.endOdometer),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'now': nowUtc,
        },
      );

      final closedTrip = await _loadSingleTrip(session, normalizedTripId);
      return (trip: closedTrip, transitionedOrders: transitionedOrders);
    });

    final trip = outcome.trip;
    _publishTripEvent(RealtimeEventTypes.tripForceClosed, trip);
    _publishVehicleUpdated(
      vehicleId: trip.vehicleId,
      status: trip.vehicleStatus,
      currentOdometer: trip.vehicleCurrentOdometer,
    );
    for (final order in outcome.transitionedOrders) {
      final orderPayload = <String, Object?>{
        'orderId': order.orderId,
        'orderNumber': order.orderNumber,
        'clientName': order.clientName,
        'status': order.status.wireValue,
        'tripId': trip.id,
        'stopId': order.stopId,
        'forceClosed': true,
        'updatedAtUtc': nowUtc.toIso8601String(),
      };
      _eventBroadcaster
        ..publish(
          topic: EventTopic.orders,
          eventType: RealtimeEventTypes.orderUpdated,
          payload: orderPayload,
        )
        ..publish(
          topic: EventTopic.packaging,
          eventType: RealtimeEventTypes.orderUpdated,
          payload: orderPayload,
        );
    }

    return trip;
  }

  Future<void> _requireActiveVehicle(Session session, String vehicleId) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT is_active
        FROM vehicles
        WHERE id = @id
      '''),
      parameters: <String, Object?>{
        'id': TypedValue(Type.uuid, vehicleId),
      },
    );
    if (rows.isEmpty) {
      throw TripException.notFound('Vehicle not found.');
    }
    if (!(rows.first[0]! as bool)) {
      throw TripException.conflict(
        'Cannot assign a deactivated Vehicle to a Trip.',
        code: ApiErrorCodes.vehicleNotAvailable,
      );
    }
  }

  Future<void> _requireActiveDriver(
    Session session,
    String driverStaffId,
  ) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT
          sm.is_active,
          EXISTS (
            SELECT 1
            FROM staff_member_roles sr
            WHERE sr.staff_member_id = sm.id
              AND sr.role_name = 'driver'
          ) AS has_driver_role
        FROM staff_members sm
        WHERE sm.id = @id
      '''),
      parameters: <String, Object?>{
        'id': TypedValue(Type.uuid, driverStaffId),
      },
    );
    if (rows.isEmpty) {
      throw TripException.notFound('Driver Staff Member not found.');
    }
    final isActive = rows.first[0]! as bool;
    final hasDriverRole = rows.first[1]! as bool;
    if (!isActive) {
      throw TripException.conflict(
        'Cannot assign a deactivated Staff Member to a Trip.',
        code: ApiErrorCodes.staffDeactivated,
      );
    }
    if (!hasDriverRole) {
      throw TripException.validation(
        'Assigned Staff Member must hold the Driver role.',
      );
    }
  }

  Future<void> _validateOrdersForAssignment(
    Session session, {
    required List<String> orderIds,
  }) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT id, fulfillment_type, status
        FROM catering_orders
        WHERE id = ANY(@orderIds)
        FOR UPDATE
      '''),
      parameters: <String, Object?>{
        'orderIds': TypedValue(Type.uuidArray, orderIds),
      },
    );

    final byId = <String,
        ({FulfillmentType fulfillmentType, CateringOrderStatus status})>{
      for (final row in rows)
        row[0]! as String: (
          fulfillmentType: FulfillmentType.fromWireValue(row[1]! as String),
          status: CateringOrderStatus.fromWireValue(row[2]! as String),
        ),
    };

    for (final orderId in orderIds) {
      final order = byId[orderId];
      if (order == null) {
        throw TripException.notFound('Catering Order "$orderId" not found.');
      }
      if (order.fulfillmentType != FulfillmentType.delivery) {
        throw TripException.validation(
          'Only delivery Catering Orders can be assigned to a Trip.',
        );
      }
      if (!tripAssignableOrderStatuses.contains(order.status)) {
        throw TripException.conflict(
          'Catering Order "$orderId" in status "${order.status.wireValue}" '
          'cannot be assigned to a Trip.',
          code: ApiErrorCodes.orderNotEditable,
        );
      }
    }

    final existingLinks = await session.execute(
      Sql.named('''
        SELECT catering_order_id
        FROM trip_stop_orders
        WHERE catering_order_id = ANY(@orderIds)
          AND is_active_attachment = TRUE
        LIMIT 1
      '''),
      parameters: <String, Object?>{
        'orderIds': TypedValue(Type.uuidArray, orderIds),
      },
    );
    if (existingLinks.isNotEmpty) {
      final conflictOrderId = existingLinks.first[0]! as String;
      throw TripException.conflict(
        'Catering Order "$conflictOrderId" is already assigned to another '
        'active Trip.',
        code: ApiErrorCodes.orderAlreadyAssignedToTrip,
      );
    }
  }

  Future<void> _insertTripStops(
    Session session, {
    required String tripId,
    required List<TripStopInput> stops,
    required DateTime nowUtc,
  }) async {
    for (var i = 0; i < stops.length; i++) {
      final stop = stops[i];
      final stopRows = await session.execute(
        Sql.named('''
          INSERT INTO trip_stops (
            trip_id,
            sequence,
            destination_label,
            address,
            stage,
            created_at,
            updated_at
          )
          VALUES (
            @tripId,
            @sequence,
            @destinationLabel,
            @address,
            'pending',
            @now,
            @now
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, tripId),
          'sequence': i + 1,
          'destinationLabel': stop.destinationLabel.trim(),
          'address': stop.address.trim(),
          'now': nowUtc,
        },
      );
      final stopId = stopRows.first[0]! as String;

      for (final orderId in stop.cateringOrderIds) {
        try {
          await session.execute(
            Sql.named('''
              INSERT INTO trip_stop_orders (
                trip_stop_id,
                catering_order_id,
                is_active_attachment,
                created_at
              )
              VALUES (@stopId, @orderId, TRUE, @now)
            '''),
            parameters: <String, Object?>{
              'stopId': TypedValue(Type.uuid, stopId),
              'orderId': TypedValue(Type.uuid, orderId),
              'now': nowUtc,
            },
          );
        } on ServerException catch (error) {
          if (error.code == '23505' &&
              error.constraintName ==
                  'idx_trip_stop_orders_one_active_per_order') {
            throw TripException.conflict(
              'Catering Order "$orderId" is already assigned to another '
              'active Trip.',
              code: ApiErrorCodes.orderAlreadyAssignedToTrip,
            );
          }
          rethrow;
        }
      }
    }
  }

  Future<void> _requireImageMedia(Session session, String mediaId) async {
    final mediaRows = await session.execute(
      Sql.named('''
        SELECT id, content_type
        FROM media_objects
        WHERE id = @mediaId
      '''),
      parameters: <String, Object?>{
        'mediaId': TypedValue(Type.uuid, mediaId),
      },
    );
    if (mediaRows.isEmpty) {
      throw TripException.notFound('Photo media object not found.');
    }
    final contentType =
        MediaContentType.tryFromWireValue(mediaRows.first[1]! as String);
    if (contentType == null || !contentType.isImage) {
      throw TripException.validation(
        'Only image media objects (JPEG, PNG, or WebP) can be attached to a '
        'Condition Report.',
        code: ApiErrorCodes.invalidMediaType,
      );
    }
  }

  Future<String> _insertConditionReport(
    Session session, {
    required String vehicleId,
    required String? tripId,
    required ConditionReportCheckPhase checkPhase,
    required String actorStaffMemberId,
    required ConditionReportSeverity severity,
    required String description,
    required String? photoMediaId,
    required DateTime nowUtc,
  }) async {
    final rows = await session.execute(
      Sql.named('''
        INSERT INTO condition_reports (
          asset_type,
          asset_id,
          trip_id,
          check_phase,
          reported_by_staff_id,
          severity,
          description,
          photo_media_id,
          status,
          created_at,
          updated_at
        )
        VALUES (
          'vehicle',
          @vehicleId,
          @tripId,
          @checkPhase,
          @actorId,
          @severity,
          @description,
          @photoMediaId,
          'open',
          @now,
          @now
        )
        RETURNING id
      '''),
      parameters: <String, Object?>{
        'vehicleId': TypedValue(Type.uuid, vehicleId),
        'tripId': TypedValue<String>(Type.uuid, tripId),
        'checkPhase': checkPhase.wireValue,
        'actorId': TypedValue(Type.uuid, actorStaffMemberId),
        'severity': severity.wireValue,
        'description': description,
        'photoMediaId': TypedValue<String>(Type.uuid, photoMediaId),
        'now': nowUtc,
      },
    );
    return rows.first[0]! as String;
  }

  Future<Trip> _loadSingleTrip(Session session, String tripId) async {
    final rows = await session.execute(
      Sql.named('''
        $_tripSelectSql
        WHERE t.id = @id
      '''),
      parameters: <String, Object?>{
        'id': TypedValue(Type.uuid, tripId),
      },
    );
    if (rows.isEmpty) {
      throw TripException.notFound();
    }
    final stopsByTripId = await _loadStopsForTrips(session, <String>[tripId]);
    return _mapTrip(rows.first, stopsByTripId[tripId] ?? const <TripStop>[]);
  }

  Future<Map<String, List<TripStop>>> _loadStopsForTrips(
    Session session,
    List<String> tripIds,
  ) async {
    final stopRows = await session.execute(
      Sql.named('''
        SELECT
          ts.id,
          ts.trip_id,
          ts.sequence,
          ts.destination_label,
          ts.address,
          ts.stage,
          ts.arrival_odometer,
          ts.arrived_at,
          ts.completed_at,
          ts.gps_lat,
          ts.gps_lng,
          ts.delivery_note,
          ts.delivery_photo_media_id,
          ts.created_at,
          ts.updated_at
        FROM trip_stops ts
        WHERE ts.trip_id = ANY(@tripIds)
        ORDER BY ts.trip_id ASC, ts.sequence ASC
      '''),
      parameters: <String, Object?>{
        'tripIds': TypedValue(Type.uuidArray, tripIds),
      },
    );

    if (stopRows.isEmpty) {
      return const <String, List<TripStop>>{};
    }

    final stopIds =
        stopRows.map((row) => row[0]! as String).toList(growable: false);
    final orderRows = await session.execute(
      Sql.named('''
        SELECT
          tso.trip_stop_id,
          co.id,
          co.client_name,
          co.status,
          co.handoff_at,
          co.delivery_address,
          co.packed_container_count,
          co.packed_hot_containers,
          co.packed_cold_containers,
          co.packed_dry_containers,
          co.dietary_tags
        FROM trip_stop_orders tso
        JOIN catering_orders co ON co.id = tso.catering_order_id
        WHERE tso.trip_stop_id = ANY(@stopIds)
        ORDER BY co.handoff_at ASC, co.id ASC
      '''),
      parameters: <String, Object?>{
        'stopIds': TypedValue(Type.uuidArray, stopIds),
      },
    );

    final ordersByStopId = <String, List<TripStopOrderSummary>>{};
    for (final row in orderRows) {
      final stopId = row[0]! as String;
      final rawTags = row[10];
      final tags = rawTags is List
          ? rawTags.cast<String>().toList(growable: false)
          : const <String>[];
      ordersByStopId.putIfAbsent(stopId, () => <TripStopOrderSummary>[]).add(
            TripStopOrderSummary(
              cateringOrderId: row[1]! as String,
              clientName: row[2]! as String,
              orderStatus: CateringOrderStatus.fromWireValue(row[3]! as String),
              deliveryOrPickupAtUtc: (row[4]! as DateTime).toUtc(),
              deliveryAddress: row[5] as String?,
              packedContainerCount: row[6] as int?,
              hotContainerCount: row[7] as int?,
              coldContainerCount: row[8] as int?,
              dryContainerCount: row[9] as int?,
              dietaryFlags: tags,
            ),
          );
    }

    final stopsByTripId = <String, List<TripStop>>{};
    for (final row in stopRows) {
      final stopId = row[0]! as String;
      final tripId = row[1]! as String;
      final photoMediaId = row[12] as String?;
      stopsByTripId.putIfAbsent(tripId, () => <TripStop>[]).add(
            TripStop(
              id: stopId,
              tripId: tripId,
              sequence: row[2]! as int,
              destinationLabel: row[3]! as String,
              address: row[4]! as String,
              stage: TripStopStage.fromWireValue(row[5]! as String),
              arrivalOdometer: row[6] as int?,
              arrivedAtUtc: (row[7] as DateTime?)?.toUtc(),
              completedAtUtc: (row[8] as DateTime?)?.toUtc(),
              gpsLat: (row[9] as num?)?.toDouble(),
              gpsLng: (row[10] as num?)?.toDouble(),
              deliveryNote: row[11] as String?,
              deliveryPhotoMediaId: photoMediaId,
              deliveryPhotoDownloadUrl:
                  photoMediaId == null ? null : mediaContentPath(photoMediaId),
              orders: List<TripStopOrderSummary>.unmodifiable(
                ordersByStopId[stopId] ?? const <TripStopOrderSummary>[],
              ),
              createdAtUtc: (row[13]! as DateTime).toUtc(),
              updatedAtUtc: (row[14]! as DateTime).toUtc(),
            ),
          );
    }
    return stopsByTripId;
  }

  Trip _mapTrip(ResultRow row, List<TripStop> stops) {
    return Trip(
      id: row[0]! as String,
      vehicleId: row[1]! as String,
      vehicleName: row[2]! as String,
      vehicleLicensePlate: row[3]! as String,
      vehicleStatus: VehicleStatus.fromWireValue(row[4]! as String),
      vehicleCurrentOdometer: row[5]! as int,
      driverStaffId: row[6]! as String,
      driverName: row[7]! as String,
      purpose: TripPurpose.fromWireValue(row[8]! as String),
      purposeNote: row[9] as String?,
      stage: TripStage.fromWireValue(row[10]! as String),
      startOdometer: row[11] as int?,
      endOdometer: row[12] as int?,
      lastRecordedOdometer: row[13] as int?,
      startConditionPassed: row[14] as bool?,
      endConditionPassed: row[15] as bool?,
      startedAtUtc: (row[16] as DateTime?)?.toUtc(),
      returnedAtUtc: (row[17] as DateTime?)?.toUtc(),
      parkedAtUtc: (row[18] as DateTime?)?.toUtc(),
      forceClosedAtUtc: (row[19] as DateTime?)?.toUtc(),
      forceClosedByStaffId: row[20] as String?,
      forceClosedByStaffName: row[21] as String?,
      forceCloseNote: row[22] as String?,
      createdByStaffId: row[23] as String?,
      stops: List<TripStop>.unmodifiable(stops),
      createdAtUtc: (row[24]! as DateTime).toUtc(),
      updatedAtUtc: (row[25]! as DateTime).toUtc(),
    );
  }

  ({List<TripStopInput> stops, List<String> allOrderIds}) _normalizeStopInputs(
    List<TripStopInput> stops,
  ) {
    final normalizedStops = <TripStopInput>[];
    final allOrderIds = <String>[];
    for (final stop in stops) {
      final normalizedOrderIds = stop.cateringOrderIds
          .map(
            (id) => _requireUuid(
              id,
              notFoundMessage: 'Catering Order "$id" not found.',
            ),
          )
          .toList(growable: false);
      allOrderIds.addAll(normalizedOrderIds);
      normalizedStops.add(
        TripStopInput(
          destinationLabel: stop.destinationLabel.trim(),
          address: stop.address.trim(),
          cateringOrderIds: normalizedOrderIds,
        ),
      );
    }
    return (stops: normalizedStops, allOrderIds: allOrderIds);
  }

  String? _parseOptionalPhotoMediaId(String? rawPhotoId) {
    final trimmed = rawPhotoId?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return _requireUuid(
      trimmed,
      notFoundMessage: 'Photo media object not found.',
    );
  }

  String _requireUuid(
    String rawId, {
    String notFoundMessage = 'Trip not found.',
  }) {
    final trimmed = rawId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw TripException.notFound(notFoundMessage);
    }
    return trimmed;
  }

  void _publishTripEvent(String eventType, Trip trip) {
    _eventBroadcaster.publish(
      topic: EventTopic.trips,
      eventType: eventType,
      payload: <String, Object?>{
        'tripId': trip.id,
        'vehicleId': trip.vehicleId,
        'driverStaffId': trip.driverStaffId,
        'purpose': trip.purpose.wireValue,
        'stage': trip.stage.wireValue,
      },
    );
  }

  void _publishVehicleUpdated({
    required String vehicleId,
    required VehicleStatus status,
    required int currentOdometer,
  }) {
    _eventBroadcaster.publish(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': vehicleId,
        'status': status.wireValue,
        'currentOdometer': currentOdometer,
      },
    );
  }

  void _publishConditionReportCreated({
    required String conditionReportId,
    required String vehicleId,
    required String vehicleName,
    required ConditionReportSeverity severity,
  }) {
    _eventBroadcaster
      ..publish(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.conditionReportCreated,
        payload: <String, Object?>{
          'conditionReportId': conditionReportId,
          'assetType': ConditionReportAssetType.vehicle.wireValue,
          'assetId': vehicleId,
          'severity': severity.wireValue,
          'status': ConditionReportStatus.open.wireValue,
        },
      )
      ..publish(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertConditionReportCreated,
        payload: <String, Object?>{
          'conditionReportId': conditionReportId,
          'assetType': ConditionReportAssetType.vehicle.wireValue,
          'assetId': vehicleId,
          'assetName': vehicleName,
          'severity': severity.wireValue,
        },
      );
  }

  void _publishVehicleLockout({
    required String vehicleId,
    required String vehicleName,
    required String conditionReportId,
  }) {
    _eventBroadcaster
      ..publish(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.vehicleUpdated,
        payload: <String, Object?>{
          'vehicleId': vehicleId,
          'status': VehicleStatus.outOfService.wireValue,
        },
      )
      ..publish(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertVehicleOutOfService,
        payload: <String, Object?>{
          'vehicleId': vehicleId,
          'vehicleName': vehicleName,
          'conditionReportId': conditionReportId,
        },
      );
  }
}
