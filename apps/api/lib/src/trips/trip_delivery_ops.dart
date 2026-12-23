part of 'trip_service.dart';

/// Driver catering delivery operations on [TripService]: ready unassigned
/// delivery orders, pre-departure order adjustment, two-sided **Loaded**
/// **Handoff** + departure, and **Trip Stop** progression.
extension TripDeliveryOps on TripService {
  /// Lists all `packed` delivery **Catering Orders** that are not currently
  /// attached to an active (non-cancelled) **Trip**.
  Future<List<TripStopOrderSummary>> listReadyDeliveryOrders() async {
    final rows = await _pool.execute(
      Sql.named('''
        SELECT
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
        FROM catering_orders co
        WHERE co.fulfillment_type = 'delivery'
          AND co.status = 'packed'
          AND NOT EXISTS (
            SELECT 1
            FROM trip_stop_orders tso
            WHERE tso.catering_order_id = co.id
              AND tso.is_active_attachment = TRUE
          )
        ORDER BY co.handoff_at ASC, co.id ASC
      '''),
    );

    return rows.map((row) {
      final rawTags = row[9];
      final tags = rawTags is List
          ? rawTags.cast<String>().toList(growable: false)
          : const <String>[];
      return TripStopOrderSummary(
        cateringOrderId: row[0]! as String,
        clientName: row[1]! as String,
        orderStatus: CateringOrderStatus.fromWireValue(row[2]! as String),
        deliveryOrPickupAtUtc: (row[3]! as DateTime).toUtc(),
        deliveryAddress: row[4] as String?,
        packedContainerCount: row[5] as int?,
        hotContainerCount: row[6] as int?,
        coldContainerCount: row[7] as int?,
        dryContainerCount: row[8] as int?,
        dietaryFlags: tags,
      );
    }).toList(growable: false);
  }

  /// Allows the assigned **Driver** to drop unready orders or add `packed`
  /// unassigned delivery orders on their `assigned` **Trip** prior to
  /// departure.
  Future<Trip> adjustAssignedTripStops({
    required String driverStaffMemberId,
    required String tripId,
    required AdjustAssignedTripStopsRequest request,
  }) async {
    final stopValidation = validateAssignedTripStops(request.stops);
    if (stopValidation != null) {
      throw TripException.validation(
        stopValidation.message,
        code: stopValidation.code,
      );
    }

    final normalizedTripId = _requireUuid(tripId);
    final normalizedStops = _normalizeStopInputs(request.stops);
    final nowUtc = _clock().toUtc();

    final updated = await _pool.runTx<Trip>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT stage, purpose, driver_staff_id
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
      final purpose =
          TripPurpose.fromWireValue(existingRows.first[1]! as String);
      final assignedDriverId = existingRows.first[2]! as String;

      if (assignedDriverId != driverStaffMemberId) {
        throw TripException.forbidden(
          'Only the assigned Driver can adjust orders on this Trip.',
        );
      }
      if (currentStage != TripStage.assigned ||
          purpose != TripPurpose.cateringDelivery) {
        throw TripException.conflict(
          'Only assigned catering delivery Trips can be adjusted before '
          'departure.',
          code: ApiErrorCodes.tripNotEditable,
        );
      }

      // Record which orders were already attached to this trip so newly added
      // orders can be gated to `packed` status while retained orders keep
      // their assignable status.
      final priorOrderRows = await session.execute(
        Sql.named('''
          SELECT tso.catering_order_id
          FROM trip_stop_orders tso
          JOIN trip_stops ts ON ts.id = tso.trip_stop_id
          WHERE ts.trip_id = @tripId
            AND tso.is_active_attachment = TRUE
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      final priorOrderIds =
          priorOrderRows.map((row) => row[0]! as String).toSet();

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

      // Any newly added order by the Driver must already be `packed`.
      final addedOrderIds = normalizedStops.allOrderIds
          .where((id) => !priorOrderIds.contains(id))
          .toList(growable: false);
      if (addedOrderIds.isNotEmpty) {
        final addedRows = await session.execute(
          Sql.named('''
            SELECT id, status
            FROM catering_orders
            WHERE id = ANY(@orderIds)
          '''),
          parameters: <String, Object?>{
            'orderIds': TypedValue(Type.uuidArray, addedOrderIds),
          },
        );
        for (final row in addedRows) {
          final orderId = row[0]! as String;
          final status = CateringOrderStatus.fromWireValue(row[1]! as String);
          if (status != CateringOrderStatus.packed) {
            throw TripException.conflict(
              'Drivers may only add packed Catering Orders to a Trip '
              '(order "$orderId" is "${status.wireValue}").',
              code: ApiErrorCodes.orderNotPacked,
            );
          }
        }
      }

      await session.execute(
        Sql.named('''
          UPDATE trips
          SET updated_at = @now
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedTripId),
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

  /// Progresses a **Trip Stop** (`pending` → `en_route` → `arrived` →
  /// `completed`) on an active (`en_route`) delivery **Trip**.
  ///
  /// Allows out-of-order stop execution, validates monotonic `arrivalOdometer`,
  /// records optional GPS, recipient note, and delivery photo, marks all
  /// attached orders `delivered` on completion, and automatically transitions
  /// the **Trip** to `returning` once all stops are terminal.
  Future<Trip> updateTripStop({
    required String driverStaffMemberId,
    required String tripId,
    required String stopId,
    required UpdateTripStopRequest request,
  }) async {
    final validationError = validateUpdateTripStopRequest(request);
    if (validationError != null) {
      throw TripException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final normalizedTripId = _requireUuid(tripId);
    final normalizedStopId = _requireUuid(
      stopId,
      notFoundMessage: 'Trip Stop not found.',
    );
    final photoMediaId = _parseOptionalPhotoMediaId(
      request.deliveryPhotoMediaId,
    );
    final trimmedNote = request.deliveryNote?.trim().isEmpty ?? true
        ? null
        : request.deliveryNote!.trim();
    final nowUtc = _clock().toUtc();

    final outcome = await _pool.runTx<
        ({
          Trip trip,
          bool odometerUpdated,
          bool transitionedToReturning,
          List<
              ({
                String orderId,
                String orderNumber,
                String clientName
              })> deliveredOrders,
        })>((session) async {
      final tripRows = await session.execute(
        Sql.named('''
          SELECT
            t.vehicle_id,
            t.driver_staff_id,
            t.purpose,
            t.stage,
            t.last_recorded_odometer,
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
      final purpose = TripPurpose.fromWireValue(tripRows.first[2]! as String);
      final tripStage = TripStage.fromWireValue(tripRows.first[3]! as String);
      final lastRecordedOdometer = tripRows.first[4] as int?;
      final vehicleCurrentOdometer = tripRows.first[5]! as int;

      if (assignedDriverId != driverStaffMemberId) {
        throw TripException.forbidden(
          'Only the assigned Driver can update Trip Stops on this Trip.',
        );
      }
      if (purpose != TripPurpose.cateringDelivery ||
          tripStage != TripStage.enRoute) {
        throw TripException.conflict(
          'Trip Stops can only be updated while a delivery Trip is en_route.',
          code: ApiErrorCodes.invalidTripStageTransition,
        );
      }

      final stopRows = await session.execute(
        Sql.named('''
          SELECT stage, destination_label, gps_lat, gps_lng
          FROM trip_stops
          WHERE id = @stopId AND trip_id = @tripId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'stopId': TypedValue(Type.uuid, normalizedStopId),
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      if (stopRows.isEmpty) {
        throw TripException.notFound('Trip Stop not found.');
      }

      final currentStopStage =
          TripStopStage.fromWireValue(stopRows.first[0]! as String);
      final destinationLabel = stopRows.first[1]! as String;
      final existingGpsLat = (stopRows.first[2] as num?)?.toDouble();
      final existingGpsLng = (stopRows.first[3] as num?)?.toDouble();

      if (!isValidTripStopStageTransition(currentStopStage, request.stage)) {
        throw TripException.conflict(
          'Cannot transition Trip Stop from "${currentStopStage.wireValue}" '
          'to "${request.stage.wireValue}".',
          code: ApiErrorCodes.invalidTripStageTransition,
        );
      }

      var odometerUpdated = false;
      var transitionedToReturning = false;
      final deliveredOrders =
          <({String orderId, String orderNumber, String clientName})>[];

      final nextGpsLat = request.gpsLat ?? existingGpsLat;
      final nextGpsLng = request.gpsLng ?? existingGpsLng;

      if (request.stage == TripStopStage.enRoute) {
        await session.execute(
          Sql.named('''
            UPDATE trip_stops
            SET
              stage = 'en_route',
              gps_lat = @gpsLat,
              gps_lng = @gpsLng,
              updated_at = @now
            WHERE id = @stopId
          '''),
          parameters: <String, Object?>{
            'stopId': TypedValue(Type.uuid, normalizedStopId),
            'gpsLat': nextGpsLat,
            'gpsLng': nextGpsLng,
            'now': nowUtc,
          },
        );
      } else if (request.stage == TripStopStage.arrived) {
        final minimumOdometer = lastRecordedOdometer ?? vehicleCurrentOdometer;
        final odoError = validateMonotonicOdometer(
          nextOdometer: request.arrivalOdometer!,
          minimumOdometer: minimumOdometer,
          fieldLabel: 'Arrival odometer',
        );
        if (odoError != null) {
          throw TripException.validation(
            odoError.message,
            code: odoError.code,
          );
        }

        await session.execute(
          Sql.named('''
            UPDATE trip_stops
            SET
              stage = 'arrived',
              arrival_odometer = @arrivalOdometer,
              arrived_at = @now,
              gps_lat = @gpsLat,
              gps_lng = @gpsLng,
              updated_at = @now
            WHERE id = @stopId
          '''),
          parameters: <String, Object?>{
            'stopId': TypedValue(Type.uuid, normalizedStopId),
            'arrivalOdometer': request.arrivalOdometer,
            'gpsLat': nextGpsLat,
            'gpsLng': nextGpsLng,
            'now': nowUtc,
          },
        );

        await session.execute(
          Sql.named('''
            UPDATE trips
            SET
              last_recorded_odometer = @arrivalOdometer,
              updated_at = @now
            WHERE id = @tripId
          '''),
          parameters: <String, Object?>{
            'tripId': TypedValue(Type.uuid, normalizedTripId),
            'arrivalOdometer': request.arrivalOdometer,
            'now': nowUtc,
          },
        );

        await session.execute(
          Sql.named('''
            UPDATE vehicles
            SET
              current_odometer = @arrivalOdometer,
              updated_by_staff_id = @actorId,
              updated_at = @now
            WHERE id = @vehicleId
          '''),
          parameters: <String, Object?>{
            'vehicleId': TypedValue(Type.uuid, vehicleId),
            'arrivalOdometer': request.arrivalOdometer,
            'actorId': TypedValue(Type.uuid, driverStaffMemberId),
            'now': nowUtc,
          },
        );
        odometerUpdated = true;
      } else if (request.stage == TripStopStage.completed) {
        if (photoMediaId != null) {
          await _requireImageMedia(session, photoMediaId);
        }

        await session.execute(
          Sql.named('''
            UPDATE trip_stops
            SET
              stage = 'completed',
              completed_at = @now,
              gps_lat = @gpsLat,
              gps_lng = @gpsLng,
              delivery_note = @deliveryNote,
              delivery_photo_media_id = @photoMediaId,
              updated_at = @now
            WHERE id = @stopId
          '''),
          parameters: <String, Object?>{
            'stopId': TypedValue(Type.uuid, normalizedStopId),
            'gpsLat': nextGpsLat,
            'gpsLng': nextGpsLng,
            'deliveryNote': trimmedNote,
            'photoMediaId': TypedValue<String>(Type.uuid, photoMediaId),
            'now': nowUtc,
          },
        );

        final stopOrderRows = await session.execute(
          Sql.named('''
            SELECT co.id, co.order_number, co.client_name
            FROM trip_stop_orders tso
            JOIN catering_orders co ON co.id = tso.catering_order_id
            WHERE tso.trip_stop_id = @stopId
            FOR UPDATE OF co
          '''),
          parameters: <String, Object?>{
            'stopId': TypedValue(Type.uuid, normalizedStopId),
          },
        );

        for (final row in stopOrderRows) {
          final orderId = row[0]! as String;
          final orderNumber = row[1]! as String;
          final clientName = row[2]! as String;

          await session.execute(
            Sql.named('''
              UPDATE catering_orders
              SET
                status = 'delivered',
                updated_by_staff_id = @actorId,
                updated_at = @now
              WHERE id = @orderId
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, orderId),
              'actorId': TypedValue(Type.uuid, driverStaffMemberId),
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
              'actorId': TypedValue(Type.uuid, driverStaffMemberId),
              'summary': 'Delivered $orderNumber at "$destinationLabel".',
              'metadata': TypedValue(
                Type.jsonb,
                <String, Object?>{
                  'orderNumber': orderNumber,
                  'tripId': normalizedTripId,
                  'stopId': normalizedStopId,
                  'status': CateringOrderStatus.delivered.wireValue,
                  if (trimmedNote != null) 'deliveryNote': trimmedNote,
                  if (photoMediaId != null)
                    'deliveryPhotoMediaId': photoMediaId,
                },
              ),
              'now': nowUtc,
            },
          );

          deliveredOrders.add(
            (
              orderId: orderId,
              orderNumber: orderNumber,
              clientName: clientName,
            ),
          );
        }

        // Check whether all stops on this Trip are now terminal; if so,
        // automatically transition the Trip to `returning`.
        final remainingRows = await session.execute(
          Sql.named('''
            SELECT COUNT(*)::int
            FROM trip_stops
            WHERE trip_id = @tripId
              AND stage NOT IN ('completed', 'skipped')
          '''),
          parameters: <String, Object?>{
            'tripId': TypedValue(Type.uuid, normalizedTripId),
          },
        );
        final remainingCount = remainingRows.first[0]! as int;
        if (remainingCount == 0) {
          await session.execute(
            Sql.named('''
              UPDATE trips
              SET
                stage = 'returning',
                returned_at = @now,
                updated_at = @now
              WHERE id = @tripId
            '''),
            parameters: <String, Object?>{
              'tripId': TypedValue(Type.uuid, normalizedTripId),
              'now': nowUtc,
            },
          );
          transitionedToReturning = true;
        }
      }

      final updatedTrip = await _loadSingleTrip(session, normalizedTripId);
      return (
        trip: updatedTrip,
        odometerUpdated: odometerUpdated,
        transitionedToReturning: transitionedToReturning,
        deliveredOrders: deliveredOrders,
      );
    });

    final trip = outcome.trip;
    _eventBroadcaster.publish(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStopUpdated,
      payload: <String, Object?>{
        'tripId': trip.id,
        'stopId': normalizedStopId,
        'stage': request.stage.wireValue,
        'tripStage': trip.stage.wireValue,
      },
    );
    if (outcome.odometerUpdated) {
      _publishVehicleUpdated(
        vehicleId: trip.vehicleId,
        status: trip.vehicleStatus,
        currentOdometer: trip.vehicleCurrentOdometer,
      );
    }
    if (outcome.transitionedToReturning) {
      _publishTripEvent(RealtimeEventTypes.tripUpdated, trip);
    }
    for (final order in outcome.deliveredOrders) {
      final orderPayload = <String, Object?>{
        'orderId': order.orderId,
        'orderNumber': order.orderNumber,
        'clientName': order.clientName,
        'status': CateringOrderStatus.delivered.wireValue,
        'tripId': trip.id,
        'stopId': normalizedStopId,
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

  /// Self-starts a catering delivery **Trip** from `packed` unassigned
  /// delivery **Catering Orders** grouped into `1..N` stops, atomically
  /// recording **Loaded** **Handoffs** (and linked **Variances** on count
  /// mismatch), start odometer, and start condition check.
  Future<Trip> startDeliveryTrip({
    required String driverStaffMemberId,
    required StartDeliveryTripRequest request,
  }) async {
    final stopValidation = validateAssignedTripStops(request.stops);
    if (stopValidation != null) {
      throw TripException.validation(
        stopValidation.message,
        code: stopValidation.code,
      );
    }
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw TripException.validation(
        checkError.message,
        code: checkError.code,
      );
    }
    if (request.startOdometer < 0) {
      throw TripException.validation(
        'Start odometer reading must be greater than or equal to 0 km.',
        code: ApiErrorCodes.invalidOdometer,
      );
    }

    final vehicleId = _requireUuid(
      request.vehicleId,
      notFoundMessage: 'Vehicle not found.',
    );
    final normalizedStops = _normalizeStopInputs(request.stops);
    final loadsByOrderId = _indexOrderLoads(
      orderLoads: request.orderLoads,
      expectedOrderIds: normalizedStops.allOrderIds,
    );
    final photoMediaId = _parseOptionalPhotoMediaId(
      request.conditionCheck.photoMediaId,
    );
    final nowUtc = _clock().toUtc();

    final outcome =
        await _pool.runTx<_DeliveryDepartureOutcome>((session) async {
      final vehicleCheck = await _lockAndValidateVehicleForDeparture(
        session,
        vehicleId: vehicleId,
        driverStaffMemberId: driverStaffMemberId,
        startOdometer: request.startOdometer,
        photoMediaId: photoMediaId,
      );

      await _validateOrdersForAssignment(
        session,
        orderIds: normalizedStops.allOrderIds,
      );

      final lockedOrders = await _lockAndValidateOrdersForLoad(
        session,
        orderIds: normalizedStops.allOrderIds,
        loadsByOrderId: loadsByOrderId,
      );

      if (!request.conditionCheck.passed &&
          request.conditionCheck.severity ==
              ConditionReportSeverity.unsafeDoNotUse) {
        return _commitUnsafePreTripLockout(
          session,
          vehicleId: vehicleId,
          vehicleName: vehicleCheck.vehicleName,
          driverStaffMemberId: driverStaffMemberId,
          description: request.conditionCheck.description!.trim(),
          photoMediaId: photoMediaId,
          nowUtc: nowUtc,
        );
      }

      String tripId;
      try {
        final tripRows = await session.execute(
          Sql.named('''
            INSERT INTO trips (
              vehicle_id,
              driver_staff_id,
              purpose,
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
              'catering_delivery',
              'en_route',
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

      await _insertTripStops(
        session,
        tripId: tripId,
        stops: normalizedStops.stops,
        nowUtc: nowUtc,
      );

      return _completeDeliveryDepartureInTx(
        session,
        tripId: tripId,
        vehicleId: vehicleId,
        vehicleName: vehicleCheck.vehicleName,
        driverStaffMemberId: driverStaffMemberId,
        startOdometer: request.startOdometer,
        conditionCheck: request.conditionCheck,
        photoMediaId: photoMediaId,
        lockedOrders: lockedOrders,
        loadsByOrderId: loadsByOrderId,
        nowUtc: nowUtc,
      );
    });

    return _finalizeDeliveryDeparture(
      outcome: outcome,
      vehicleId: vehicleId,
      driverStaffMemberId: driverStaffMemberId,
      nowUtc: nowUtc,
    );
  }

  /// Confirms **Loaded** **Handoffs** for every attached order on an
  /// `assigned` delivery **Trip**, validates start odometer & condition check,
  /// and transitions the **Trip** to `en_route` and **Vehicle** to
  /// `in_transit`.
  Future<Trip> startAssignedTrip({
    required String driverStaffMemberId,
    required String tripId,
    required StartAssignedTripRequest request,
  }) async {
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw TripException.validation(
        checkError.message,
        code: checkError.code,
      );
    }
    if (request.startOdometer < 0) {
      throw TripException.validation(
        'Start odometer reading must be greater than or equal to 0 km.',
        code: ApiErrorCodes.invalidOdometer,
      );
    }

    final normalizedTripId = _requireUuid(tripId);
    final photoMediaId = _parseOptionalPhotoMediaId(
      request.conditionCheck.photoMediaId,
    );
    final nowUtc = _clock().toUtc();

    final outcome =
        await _pool.runTx<_DeliveryDepartureOutcome>((session) async {
      final tripRows = await session.execute(
        Sql.named('''
          SELECT vehicle_id, driver_staff_id, purpose, stage
          FROM trips
          WHERE id = @tripId
          FOR UPDATE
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
      final purpose = TripPurpose.fromWireValue(tripRows.first[2]! as String);
      final currentStage =
          TripStage.fromWireValue(tripRows.first[3]! as String);

      if (assignedDriverId != driverStaffMemberId) {
        throw TripException.forbidden(
          'Only the assigned Driver can start this Trip.',
        );
      }
      if (purpose != TripPurpose.cateringDelivery ||
          !isValidTripStageTransition(currentStage, TripStage.enRoute)) {
        throw TripException.conflict(
          'Only assigned catering delivery Trips can be started.',
          code: ApiErrorCodes.invalidTripStageTransition,
        );
      }

      final orderIdRows = await session.execute(
        Sql.named('''
          SELECT tso.catering_order_id
          FROM trip_stop_orders tso
          JOIN trip_stops ts ON ts.id = tso.trip_stop_id
          WHERE ts.trip_id = @tripId
            AND tso.is_active_attachment = TRUE
          ORDER BY ts.sequence ASC, tso.catering_order_id ASC
        '''),
        parameters: <String, Object?>{
          'tripId': TypedValue(Type.uuid, normalizedTripId),
        },
      );
      final attachedOrderIds =
          orderIdRows.map((row) => row[0]! as String).toList(growable: false);
      if (attachedOrderIds.isEmpty) {
        throw TripException.conflict(
          'Cannot depart a delivery Trip with no attached Catering Orders.',
        );
      }

      final loadsByOrderId = _indexOrderLoads(
        orderLoads: request.orderLoads,
        expectedOrderIds: attachedOrderIds,
      );

      final vehicleCheck = await _lockAndValidateVehicleForDeparture(
        session,
        vehicleId: vehicleId,
        driverStaffMemberId: driverStaffMemberId,
        startOdometer: request.startOdometer,
        photoMediaId: photoMediaId,
      );

      final lockedOrders = await _lockAndValidateOrdersForLoad(
        session,
        orderIds: attachedOrderIds,
        loadsByOrderId: loadsByOrderId,
      );

      if (!request.conditionCheck.passed &&
          request.conditionCheck.severity ==
              ConditionReportSeverity.unsafeDoNotUse) {
        return _commitUnsafePreTripLockout(
          session,
          vehicleId: vehicleId,
          vehicleName: vehicleCheck.vehicleName,
          driverStaffMemberId: driverStaffMemberId,
          description: request.conditionCheck.description!.trim(),
          photoMediaId: photoMediaId,
          nowUtc: nowUtc,
        );
      }

      try {
        await session.execute(
          Sql.named('''
            UPDATE trips
            SET
              stage = 'en_route',
              start_odometer = @startOdometer,
              last_recorded_odometer = @startOdometer,
              start_condition_passed = @startConditionPassed,
              started_at = @now,
              updated_at = @now
            WHERE id = @tripId
          '''),
          parameters: <String, Object?>{
            'tripId': TypedValue(Type.uuid, normalizedTripId),
            'startOdometer': request.startOdometer,
            'startConditionPassed': request.conditionCheck.passed,
            'now': nowUtc,
          },
        );
      } on ServerException catch (error) {
        _rethrowActiveTripUniqueViolation(error);
        rethrow;
      }

      return _completeDeliveryDepartureInTx(
        session,
        tripId: normalizedTripId,
        vehicleId: vehicleId,
        vehicleName: vehicleCheck.vehicleName,
        driverStaffMemberId: driverStaffMemberId,
        startOdometer: request.startOdometer,
        conditionCheck: request.conditionCheck,
        photoMediaId: photoMediaId,
        lockedOrders: lockedOrders,
        loadsByOrderId: loadsByOrderId,
        nowUtc: nowUtc,
      );
    });

    return _finalizeDeliveryDeparture(
      outcome: outcome,
      vehicleId: outcome.vehicleId,
      driverStaffMemberId: driverStaffMemberId,
      nowUtc: nowUtc,
    );
  }

  Map<String, DriverOrderLoadInput> _indexOrderLoads({
    required List<DriverOrderLoadInput> orderLoads,
    required List<String> expectedOrderIds,
  }) {
    final map = <String, DriverOrderLoadInput>{};
    for (final load in orderLoads) {
      final normalizedId = _requireUuid(
        load.cateringOrderId,
        notFoundMessage: 'Catering Order "${load.cateringOrderId}" not found.',
      );
      if (map.containsKey(normalizedId)) {
        throw TripException.validation(
          'Duplicate Loaded Handoff confirmation for Catering Order '
          '"$normalizedId".',
        );
      }
      map[normalizedId] = load;
    }

    final expectedSet = expectedOrderIds.toSet();
    for (final orderId in expectedSet) {
      if (!map.containsKey(orderId)) {
        throw TripException.validation(
          'Loaded Handoff confirmation is required for every attached '
          'Catering Order (missing "$orderId").',
        );
      }
    }
    for (final orderId in map.keys) {
      if (!expectedSet.contains(orderId)) {
        throw TripException.validation(
          'Loaded Handoff confirmation references Catering Order "$orderId", '
          'which is not attached to this Trip.',
        );
      }
    }
    return map;
  }

  Future<({String vehicleName, int currentOdometer})>
      _lockAndValidateVehicleForDeparture(
    Session session, {
    required String vehicleId,
    required String driverStaffMemberId,
    required int startOdometer,
    required String? photoMediaId,
  }) async {
    final vehicleRows = await session.execute(
      Sql.named('''
        SELECT id, name, status, is_active, current_odometer
        FROM vehicles
        WHERE id = @vehicleId
        FOR UPDATE
      '''),
      parameters: <String, Object?>{
        'vehicleId': TypedValue(Type.uuid, vehicleId),
      },
    );
    if (vehicleRows.isEmpty) {
      throw TripException.notFound('Vehicle not found.');
    }
    final vehicleName = vehicleRows.first[1]! as String;
    final vehicleStatus =
        VehicleStatus.fromWireValue(vehicleRows.first[2]! as String);
    final isActive = vehicleRows.first[3]! as bool;
    final currentOdometer = vehicleRows.first[4]! as int;

    if (!isActive) {
      throw TripException.conflict(
        'Cannot start a Trip with a deactivated Vehicle.',
        code: ApiErrorCodes.vehicleNotAvailable,
      );
    }
    if (vehicleStatus == VehicleStatus.outOfService) {
      throw TripException.conflict(
        'Cannot start a Trip on a Vehicle that is Out of Service.',
        code: ApiErrorCodes.vehicleNotAvailable,
      );
    }
    if (vehicleStatus == VehicleStatus.inTransit) {
      throw TripException.conflict(
        'This Vehicle is already in transit on an active Trip.',
        code: ApiErrorCodes.vehicleHasActiveTrip,
      );
    }

    final activeVehicleTripRows = await session.execute(
      Sql.named('''
        SELECT id
        FROM trips
        WHERE vehicle_id = @vehicleId
          AND stage IN ('en_route', 'on_non_delivery_trip', 'returning')
        LIMIT 1
      '''),
      parameters: <String, Object?>{
        'vehicleId': TypedValue(Type.uuid, vehicleId),
      },
    );
    if (activeVehicleTripRows.isNotEmpty) {
      throw TripException.conflict(
        'This Vehicle already has an active Trip.',
        code: ApiErrorCodes.vehicleHasActiveTrip,
      );
    }

    final activeDriverTripRows = await session.execute(
      Sql.named('''
        SELECT id
        FROM trips
        WHERE driver_staff_id = @driverStaffId
          AND stage IN ('en_route', 'on_non_delivery_trip', 'returning')
        LIMIT 1
      '''),
      parameters: <String, Object?>{
        'driverStaffId': TypedValue(Type.uuid, driverStaffMemberId),
      },
    );
    if (activeDriverTripRows.isNotEmpty) {
      throw TripException.conflict(
        'You already have an active Trip in progress.',
        code: ApiErrorCodes.driverHasActiveTrip,
      );
    }

    final odometerError = validateMonotonicOdometer(
      nextOdometer: startOdometer,
      minimumOdometer: currentOdometer,
      fieldLabel: 'Start odometer',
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

    return (vehicleName: vehicleName, currentOdometer: currentOdometer);
  }

  Future<List<_LockedOrderForLoad>> _lockAndValidateOrdersForLoad(
    Session session, {
    required List<String> orderIds,
    required Map<String, DriverOrderLoadInput> loadsByOrderId,
  }) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT
          id,
          order_number,
          client_name,
          fulfillment_type,
          status,
          packed_container_count
        FROM catering_orders
        WHERE id = ANY(@orderIds)
        FOR UPDATE
      '''),
      parameters: <String, Object?>{
        'orderIds': TypedValue(Type.uuidArray, orderIds),
      },
    );

    final byId = <String, _LockedOrderForLoad>{};
    for (final row in rows) {
      final id = row[0]! as String;
      final orderNumber = row[1]! as String;
      final clientName = row[2]! as String;
      final fulfillmentType = FulfillmentType.fromWireValue(row[3]! as String);
      final status = CateringOrderStatus.fromWireValue(row[4]! as String);
      final packedCount = (row[5] as int?) ?? 1;
      byId[id] = _LockedOrderForLoad(
        id: id,
        orderNumber: orderNumber,
        clientName: clientName,
        fulfillmentType: fulfillmentType,
        status: status,
        expectedContainerCount: packedCount >= 1 ? packedCount : 1,
      );
    }

    final ordered = <_LockedOrderForLoad>[];
    for (final orderId in orderIds) {
      final order = byId[orderId];
      if (order == null) {
        throw TripException.notFound('Catering Order "$orderId" not found.');
      }
      if (order.fulfillmentType != FulfillmentType.delivery) {
        throw TripException.validation(
          'Only delivery Catering Orders can be loaded onto a Trip.',
        );
      }
      if (order.status != CateringOrderStatus.packed) {
        throw TripException.conflict(
          'All attached Catering Orders must be packed before departure '
          '(order "${order.orderNumber}" is "${order.status.wireValue}").',
          code: ApiErrorCodes.orderNotPacked,
        );
      }
      final load = loadsByOrderId[orderId]!;
      final loadError = validateDriverOrderLoad(
        load: load,
        expectedContainerCount: order.expectedContainerCount,
      );
      if (loadError != null) {
        throw TripException.validation(
          loadError.message,
          code: loadError.code,
        );
      }
      ordered.add(order);
    }
    return ordered;
  }

  Future<_DeliveryDepartureOutcome> _commitUnsafePreTripLockout(
    Session session, {
    required String vehicleId,
    required String vehicleName,
    required String driverStaffMemberId,
    required String description,
    required String? photoMediaId,
    required DateTime nowUtc,
  }) async {
    final reportId = await _insertConditionReport(
      session,
      vehicleId: vehicleId,
      tripId: null,
      checkPhase: ConditionReportCheckPhase.preTrip,
      actorStaffMemberId: driverStaffMemberId,
      severity: ConditionReportSeverity.unsafeDoNotUse,
      description: description,
      photoMediaId: photoMediaId,
      nowUtc: nowUtc,
    );

    await session.execute(
      Sql.named('''
        UPDATE vehicles
        SET
          status = 'out_of_service',
          updated_by_staff_id = @actorId,
          updated_at = @now
        WHERE id = @vehicleId
      '''),
      parameters: <String, Object?>{
        'vehicleId': TypedValue(Type.uuid, vehicleId),
        'actorId': TypedValue(Type.uuid, driverStaffMemberId),
        'now': nowUtc,
      },
    );

    return _DeliveryDepartureOutcome(
      trip: null,
      vehicleId: vehicleId,
      vehicleName: vehicleName,
      lockedOutOfService: true,
      conditionReportId: reportId,
      reportSeverity: ConditionReportSeverity.unsafeDoNotUse,
      recordedHandoffs: const <_RecordedLoadHandoff>[],
    );
  }

  Future<_DeliveryDepartureOutcome> _completeDeliveryDepartureInTx(
    Session session, {
    required String tripId,
    required String vehicleId,
    required String vehicleName,
    required String driverStaffMemberId,
    required int startOdometer,
    required TripConditionCheckInput conditionCheck,
    required String? photoMediaId,
    required List<_LockedOrderForLoad> lockedOrders,
    required Map<String, DriverOrderLoadInput> loadsByOrderId,
    required DateTime nowUtc,
  }) async {
    String? conditionReportId;
    ConditionReportSeverity? reportSeverity;
    if (!conditionCheck.passed) {
      reportSeverity = conditionCheck.severity!;
      conditionReportId = await _insertConditionReport(
        session,
        vehicleId: vehicleId,
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.preTrip,
        actorStaffMemberId: driverStaffMemberId,
        severity: reportSeverity,
        description: conditionCheck.description!.trim(),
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
        'startOdometer': startOdometer,
        'actorId': TypedValue(Type.uuid, driverStaffMemberId),
        'now': nowUtc,
      },
    );

    final recordedHandoffs = <_RecordedLoadHandoff>[];
    for (final order in lockedOrders) {
      final load = loadsByOrderId[order.id]!;
      final trimmedNote =
          load.note?.trim().isEmpty ?? true ? null : load.note!.trim();
      final handoffRows = await session.execute(
        Sql.named('''
          INSERT INTO handoffs (
            catering_order_id,
            trip_id,
            handoff_type,
            expected_container_count,
            actual_container_count,
            recipient_name,
            note,
            staff_member_id,
            station_id,
            occurred_at
          )
          VALUES (
            @orderId,
            @tripId,
            @handoffType,
            @expectedCount,
            @actualCount,
            NULL,
            @note,
            @actorId,
            NULL,
            @nowUtc
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.id),
          'tripId': TypedValue(Type.uuid, tripId),
          'handoffType': HandoffType.driverLoad.wireValue,
          'expectedCount': order.expectedContainerCount,
          'actualCount': load.actualContainerCount,
          'note': trimmedNote,
          'actorId': TypedValue(Type.uuid, driverStaffMemberId),
          'nowUtc': nowUtc,
        },
      );
      final handoffId = handoffRows.single[0]! as String;

      String? varianceId;
      VarianceType? varianceType;
      String? varianceReason;
      if (load.actualContainerCount != order.expectedContainerCount) {
        varianceType = effectiveDriverLoadVarianceType(
          load: load,
          expectedContainerCount: order.expectedContainerCount,
        )!;
        varianceReason = load.varianceReason!.trim();
        final varianceRows = await session.execute(
          Sql.named('''
            INSERT INTO variances (
              catering_order_id,
              pack_item_id,
              handoff_id,
              variance_type,
              reason,
              substitution_note,
              staff_member_id,
              station_id,
              status,
              created_at,
              updated_at
            )
            VALUES (
              @orderId,
              NULL,
              @handoffId,
              @varianceType,
              @reason,
              NULL,
              @actorId,
              NULL,
              'open',
              @nowUtc,
              @nowUtc
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, order.id),
            'handoffId': TypedValue(Type.uuid, handoffId),
            'varianceType': varianceType.wireValue,
            'reason': varianceReason,
            'actorId': TypedValue(Type.uuid, driverStaffMemberId),
            'nowUtc': nowUtc,
          },
        );
        varianceId = varianceRows.single[0]! as String;
      }

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET
            status = 'loaded',
            updated_by_staff_id = @actorId,
            updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.id),
          'actorId': TypedValue(Type.uuid, driverStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      final summary = varianceId == null
          ? 'Driver loaded ${order.orderNumber} '
              '(${load.actualContainerCount}/${order.expectedContainerCount} '
              'containers).'
          : 'Driver loaded ${order.orderNumber} with '
              '${varianceType!.wireValue} Variance '
              '(${load.actualContainerCount}/${order.expectedContainerCount} '
              'containers): $varianceReason';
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
            @nowUtc
          )
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, order.id),
          'eventType': RealtimeEventTypes.handoffRecorded,
          'actorId': TypedValue(Type.uuid, driverStaffMemberId),
          'summary': summary,
          'metadata': TypedValue(
            Type.jsonb,
            <String, Object?>{
              'orderNumber': order.orderNumber,
              'tripId': tripId,
              'handoffId': handoffId,
              'handoffType': HandoffType.driverLoad.wireValue,
              'expectedContainerCount': order.expectedContainerCount,
              'actualContainerCount': load.actualContainerCount,
              if (varianceId != null) 'varianceId': varianceId,
              if (varianceType != null) 'varianceType': varianceType.wireValue,
              if (varianceReason != null) 'varianceReason': varianceReason,
              if (trimmedNote != null) 'note': trimmedNote,
            },
          ),
          'nowUtc': nowUtc,
        },
      );

      recordedHandoffs.add(
        _RecordedLoadHandoff(
          orderId: order.id,
          orderNumber: order.orderNumber,
          clientName: order.clientName,
          handoffId: handoffId,
          expectedContainerCount: order.expectedContainerCount,
          actualContainerCount: load.actualContainerCount,
          varianceId: varianceId,
          varianceType: varianceType,
          varianceReason: varianceReason,
        ),
      );
    }

    final trip = await _loadSingleTrip(session, tripId);
    return _DeliveryDepartureOutcome(
      trip: trip,
      vehicleId: vehicleId,
      vehicleName: vehicleName,
      lockedOutOfService: false,
      conditionReportId: conditionReportId,
      reportSeverity: reportSeverity,
      recordedHandoffs: recordedHandoffs,
    );
  }

  Trip _finalizeDeliveryDeparture({
    required _DeliveryDepartureOutcome outcome,
    required String vehicleId,
    required String driverStaffMemberId,
    required DateTime nowUtc,
  }) {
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
    for (final handoff in outcome.recordedHandoffs) {
      final handoffPayload = <String, Object?>{
        'handoffId': handoff.handoffId,
        'tripId': trip.id,
        'orderId': handoff.orderId,
        'orderNumber': handoff.orderNumber,
        'clientName': handoff.clientName,
        'status': CateringOrderStatus.loaded.wireValue,
        'handoffType': HandoffType.driverLoad.wireValue,
        'expectedContainerCount': handoff.expectedContainerCount,
        'actualContainerCount': handoff.actualContainerCount,
        'staffMemberId': driverStaffMemberId,
        'occurredAtUtc': nowUtc.toIso8601String(),
      };
      _eventBroadcaster
        ..publish(
          topic: EventTopic.orders,
          eventType: RealtimeEventTypes.handoffRecorded,
          payload: handoffPayload,
        )
        ..publish(
          topic: EventTopic.packaging,
          eventType: RealtimeEventTypes.handoffRecorded,
          payload: handoffPayload,
        )
        ..publish(
          topic: EventTopic.trips,
          eventType: RealtimeEventTypes.handoffRecorded,
          payload: handoffPayload,
        );

      if (handoff.varianceId != null) {
        final variancePayload = <String, Object?>{
          'varianceId': handoff.varianceId,
          'handoffId': handoff.handoffId,
          'tripId': trip.id,
          'orderId': handoff.orderId,
          'orderNumber': handoff.orderNumber,
          'clientName': handoff.clientName,
          'varianceType': handoff.varianceType!.wireValue,
          'reason': handoff.varianceReason,
          'actorStaffMemberId': driverStaffMemberId,
          'createdAtUtc': nowUtc.toIso8601String(),
        };
        _eventBroadcaster
          ..publish(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.varianceCreated,
            payload: variancePayload,
          )
          ..publish(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.varianceCreated,
            payload: variancePayload,
          )
          ..publish(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVarianceCreated,
            payload: variancePayload,
          );
      }
    }

    _publishTripEvent(RealtimeEventTypes.tripStarted, trip);
    _publishVehicleUpdated(
      vehicleId: trip.vehicleId,
      status: trip.vehicleStatus,
      currentOdometer: trip.vehicleCurrentOdometer,
    );
    return trip;
  }

  void _rethrowActiveTripUniqueViolation(ServerException error) {
    if (error.code == '23505') {
      if (error.constraintName == 'idx_trips_one_active_per_driver') {
        throw TripException.conflict(
          'You already have an active Trip in progress.',
          code: ApiErrorCodes.driverHasActiveTrip,
        );
      }
      if (error.constraintName == 'idx_trips_one_active_per_vehicle') {
        throw TripException.conflict(
          'This Vehicle already has an active Trip.',
          code: ApiErrorCodes.vehicleHasActiveTrip,
        );
      }
    }
  }
}

class _LockedOrderForLoad {
  const _LockedOrderForLoad({
    required this.id,
    required this.orderNumber,
    required this.clientName,
    required this.fulfillmentType,
    required this.status,
    required this.expectedContainerCount,
  });

  final String id;
  final String orderNumber;
  final String clientName;
  final FulfillmentType fulfillmentType;
  final CateringOrderStatus status;
  final int expectedContainerCount;
}

class _RecordedLoadHandoff {
  const _RecordedLoadHandoff({
    required this.orderId,
    required this.orderNumber,
    required this.clientName,
    required this.handoffId,
    required this.expectedContainerCount,
    required this.actualContainerCount,
    required this.varianceId,
    required this.varianceType,
    required this.varianceReason,
  });

  final String orderId;
  final String orderNumber;
  final String clientName;
  final String handoffId;
  final int expectedContainerCount;
  final int actualContainerCount;
  final String? varianceId;
  final VarianceType? varianceType;
  final String? varianceReason;
}

class _DeliveryDepartureOutcome {
  const _DeliveryDepartureOutcome({
    required this.trip,
    required this.vehicleId,
    required this.vehicleName,
    required this.lockedOutOfService,
    required this.conditionReportId,
    required this.reportSeverity,
    required this.recordedHandoffs,
  });

  final Trip? trip;
  final String vehicleId;
  final String vehicleName;
  final bool lockedOutOfService;
  final String? conditionReportId;
  final ConditionReportSeverity? reportSeverity;
  final List<_RecordedLoadHandoff> recordedHandoffs;
}
